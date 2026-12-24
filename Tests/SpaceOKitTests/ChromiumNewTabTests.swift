import Foundation
import JavaScriptCore
import XCTest
@testable import SpaceOKit

/// Opening a URL in a new tab waits for the page, the same way navigating the bound tab does.
///
/// The readiness script runs in JavaScriptCore against a scripted document, so these check what
/// the bridge concludes about a page rather than the text of the script. No browser is involved.
final class ChromiumNewTabTests: XCTestCase {

    private struct Document {
        var url: String
        var readyState: String
        var title = ""
    }

    /// A new tab that moves to its next document after each script it runs, then stays on the last.
    private final class Tab: @unchecked Sendable {
        private let lock = NSLock()
        private var documents: [Document]
        private var latestRequest = ""
        private var newTabRequests: [String] = []

        init(_ documents: [Document]) { self.documents = documents }

        var openRequests: [String] { lock.withLock { newTabRequests } }

        func observe(_ request: String) {
            lock.withLock {
                latestRequest = request
                if request.contains(" /json/new?") { newTabRequests.append(request) }
            }
        }

        /// The created target for `/json/new`, otherwise the target list with a second page in it.
        func reply(port: Int) throws -> String {
            let (page, isNewTab) = lock.withLock { (documents[0], latestRequest.contains(" /json/new?")) }
            let created = target("NEW", title: page.title, url: page.url, port: port)
            let other = target("OTHER", title: "other", url: "https://other.test/", port: port)
            let object: Any = isNewTab ? created : [other, created]
            return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        }

        private func target(_ id: String, title: String, url: String, port: Int) -> [String: Any] {
            ["type": "page", "id": id, "title": title, "url": url,
             "webSocketDebuggerUrl": "ws://127.0.0.1:\(port)/devtools/page/\(id)"]
        }

        func run(_ expression: String) throws -> String {
            let page = lock.withLock { () -> Document in
                documents.count > 1 ? documents.removeFirst() : documents[0]
            }
            let context = try XCTUnwrap(JSContext())
            context.setObject(["URL": page.url, "documentURI": page.url, "readyState": page.readyState,
                               "location": ["href": page.url]],
                              forKeyedSubscript: "document" as NSString)
            context.evaluateScript("var location = document.location; var window = this;")
            let value = context.evaluateScript(expression)
            XCTAssertNil(context.exception, context.exception?.toString() ?? "")
            return try XCTUnwrap(value?.toString())
        }
    }

    private func withBridge(
        _ tab: Tab, beforeScript: @escaping () async throws -> Void = {},
        body: (ChromiumBridge) async throws -> Void
    ) async throws {
        let server = try XCTUnwrap(ChromiumBridgeTests.FakeDevTools(
            behavior: .body { (try? tab.reply(port: $0)) ?? "" },
            requestObserver: { tab.observe($0) }))
        defer { server.stop() }
        let bridge = ChromiumBridge(port: server.port, commandExecutor: { method, params in
            XCTAssertEqual(method, "Runtime.evaluate")
            try await beforeScript()
            return ["result": ["value": try tab.run(try XCTUnwrap(params["expression"] as? String))]]
        })
        do { try await body(bridge) }
        catch { await bridge.detach(); throw error }
        await bridge.detach()
    }

    func testNewTabWaitsForTheLoadAndReportsTheFinalPage() async throws {
        let tab = Tab([
            Document(url: "https://example.test/start", readyState: "loading"),
            Document(url: "https://example.test/final", readyState: "interactive"),
            Document(url: "https://example.test/final", readyState: "complete", title: "Final"),
        ])
        try await withBridge(tab) { bridge in
            let opened = try await bridge.openInNewTab(URL(string: "https://example.test/start")!, timeout: 10)
            XCTAssertEqual(opened.load, "complete")
            XCTAssertEqual(opened.target.id, "NEW")
            XCTAssertEqual(opened.target.title, "Final")
            XCTAssertEqual(opened.target.url, "https://example.test/final")
            let bound = await bridge.boundTargetID
            XCTAssertEqual(bound, "NEW")
        }
        XCTAssertEqual(tab.openRequests.count, 1)
        XCTAssertTrue(tab.openRequests.first?.hasPrefix("PUT /json/new?https://example.test/start ") == true,
                      "\(tab.openRequests)")
    }

    func testNewTabReportsATimeoutWhenThePageNeverFinishes() async throws {
        let tab = Tab([Document(url: "https://example.test/slow", readyState: "loading", title: "Slow")])
        try await withBridge(tab) { bridge in
            let started = ContinuousClock.now
            let opened = try await bridge.openInNewTab(URL(string: "https://example.test/slow")!, timeout: 0.5)
            XCTAssertEqual(opened.load, "timeout")
            XCTAssertEqual(opened.target.title, "Slow")
            XCTAssertEqual(opened.target.url, "https://example.test/slow")
            XCTAssertLessThan(started.duration(to: .now), .seconds(10), "the caller's timeout must bound the wait")
        }
    }

    /// A tab starts on an empty document that already reports `complete` before the page arrives.
    func testNewTabDoesNotMistakeTheInitialBlankDocumentForThePage() async throws {
        let blank = Document(url: "about:blank", readyState: "complete")
        let tab = Tab([
            blank, blank,
            Document(url: "https://example.test/", readyState: "loading"),
            Document(url: "https://example.test/", readyState: "complete", title: "Arrived"),
        ])
        try await withBridge(tab) { bridge in
            let opened = try await bridge.openInNewTab(URL(string: "https://example.test/")!, timeout: 10)
            XCTAssertEqual(opened.load, "complete")
            XCTAssertEqual(opened.target.title, "Arrived")
            XCTAssertEqual(opened.target.url, "https://example.test/")
        }
        try await withBridge(Tab([blank])) { bridge in
            let opened = try await bridge.openInNewTab(URL(string: "https://example.test/")!, timeout: 0.5)
            XCTAssertEqual(opened.load, "timeout", "a page that never arrived has not loaded")
        }
    }

    func testNewTabCompletesWhenABlankPageWasRequested() async throws {
        for requested in ["about:blank", "ABOUT:BLANK"] {
            try await withBridge(Tab([Document(url: "about:blank", readyState: "complete")])) { bridge in
                let opened = try await bridge.openInNewTab(URL(string: requested)!, timeout: 0.5)
                XCTAssertEqual(opened.load, "complete", requested)
                XCTAssertEqual(opened.target.url, "about:blank")
            }
        }
    }

    func testNewTabDoesNotReportAPageItWasReboundTo() async throws {
        let tab = Tab([Document(url: "https://example.test/", readyState: "complete", title: "New")])
        let polling = expectation(description: "readiness check started")
        let pause = SessionOperationGate()
        let holder = try await pause.enter()
        defer { holder.finish() }
        try await withBridge(tab, beforeScript: {
            polling.fulfill()
            let lease = try await pause.enter()
            lease.finish()
        }) { bridge in
            let opening = Task {
                do {
                    let opened = try await bridge.openInNewTab(URL(string: "https://example.test/")!, timeout: 10)
                    XCTFail("the wait must not outlive its tab: \(opened)")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains("target changed"), "\(error)")
                }
            }
            await fulfillment(of: [polling], timeout: 5)
            try await bridge.attach(toTargetID: "OTHER")
            holder.finish()
            await opening.value
            let bound = await bridge.boundTargetID
            XCTAssertEqual(bound, "OTHER")
        }
    }
}
