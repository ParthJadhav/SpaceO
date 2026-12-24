import CoreGraphics
import Foundation
import JavaScriptCore
import ObjectiveC
import XCTest
@testable import SpaceOKit

/// Opening a URL in a new tab waits for the page, the same way navigating the bound tab does.
///
/// These send `open.url` to `SessionManager.handle` the way a socket client does and check the
/// receipt an agent acts on, so they also build against the code from before the fix. The
/// readiness script runs in JavaScriptCore against a scripted document, which checks what SpaceO
/// concludes about a page rather than the text of the script. No browser or display is involved.
final class ChromiumNewTabTests: XCTestCase {

    private final class DisplayBacking: StageDisplayBacking, @unchecked Sendable {
        let displayID: CGDirectDisplayID = 92_481
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        private let lock = NSLock()
        private var attached = true
        var valid: Bool { lock.withLock { attached } }
        func invalidate() { lock.withLock { attached = false } }
    }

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

    private struct Browser {
        let manager: SessionManager
        let session: AgentSession
        let bridge: ChromiumBridge

        func openInNewTab(_ url: String, timeout: Double) async -> Response {
            var request = Request(cmd: "open.url")
            request.session = session.id
            request.url = url
            request.newTab = true
            request.timeout = timeout
            return await manager.handle(request)
        }
    }

    /// A session whose browser is already on the page `OTHER`.
    private func makeBrowser(
        _ tab: Tab, beforeScript: @escaping () async throws -> Void = {}
    ) async throws -> Browser {
        let server = try XCTUnwrap(ChromiumBridgeTests.FakeDevTools(
            behavior: .body { (try? tab.reply(port: $0)) ?? "" },
            requestObserver: { tab.observe($0) }))
        addTeardownBlock { server.stop() }
        let bridge = ChromiumBridge(port: server.port, commandExecutor: { method, params in
            XCTAssertEqual(method, "Runtime.evaluate")
            try await beforeScript()
            return ["result": ["value": try tab.run(try XCTUnwrap(params["expression"] as? String))]]
        })
        try await bridge.attach(toTargetID: "OTHER")

        let display = DisplayBacking()
        let stage = Stage(testingBacking: display,
                          onlineDisplayIDs: { display.valid ? [display.displayID] : [] })
        let pool = DisplayPool(sessionsPerDisplay: 1, displaySize: display.bounds.size,
            stageFactory: { _, _, _, _ in stage },
            stageRetirer: { $0.invalidate(waitingForRemoval: 0) })
        let manager = SessionManager(pool: pool, runJanitor: false,
                                     sessionFactory: { AgentSession(id: $0, slot: $1) })
        let session = try await manager.create(name: "new-tab")
        addTeardownBlock { _ = try await manager.destroyAll(quitApps: false) }
        try install(bridge, in: session)
        return Browser(manager: manager, session: session, bridge: bridge)
    }

    /// Only a real launch fills in a session's bridges. The type is checked first, so a renamed or
    /// retyped property fails the test instead of the process.
    private func install(_ bridge: ChromiumBridge, in session: AgentSession) throws {
        typealias Bridges = [pid_t: ChromiumBridge]
        let current = Mirror(reflecting: session).children.first { $0.label == "bridges" }?.value
        _ = try XCTUnwrap(current as? Bridges, "AgentSession.bridges is not a \(Bridges.self)")
        let variable = try XCTUnwrap(class_getInstanceVariable(AgentSession.self, "bridges"))
        withExtendedLifetime(session) {
            Unmanaged.passUnretained(session).toOpaque().advanced(by: ivar_getOffset(variable))
                .assumingMemoryBound(to: Bridges.self).pointee[getpid()] = bridge
        }
        XCTAssertTrue(session.webBridge() === bridge)
    }

    func testNewTabWaitsForTheLoadAndReportsTheFinalPage() async throws {
        let tab = Tab([
            Document(url: "https://example.test/start", readyState: "loading"),
            Document(url: "https://example.test/final", readyState: "interactive"),
            Document(url: "https://example.test/final", readyState: "complete", title: "Final"),
        ])
        let browser = try await makeBrowser(tab)
        let response = await browser.openInNewTab("https://example.test/start", timeout: 10)
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(response.navigation, NavigationReceipt(
            title: "Final", finalURL: "https://example.test/final", targetID: "NEW",
            load: "complete", reusedBrowser: true))
        XCTAssertEqual(response.action?.outcome, "confirmed")
        let bound = await browser.bridge.boundTargetID
        XCTAssertEqual(bound, "NEW")
        XCTAssertEqual(tab.openRequests.count, 1)
        XCTAssertTrue(tab.openRequests.first?.hasPrefix("PUT /json/new?https://example.test/start ") == true,
                      "\(tab.openRequests)")
    }

    func testNewTabReportsATimeoutWhenThePageNeverFinishes() async throws {
        let browser = try await makeBrowser(Tab([
            Document(url: "https://example.test/slow", readyState: "loading", title: "Slow"),
        ]))
        let started = ContinuousClock.now
        let response = await browser.openInNewTab("https://example.test/slow", timeout: 0.5)
        XCTAssertLessThan(started.duration(to: .now), .seconds(10), "the caller's timeout must bound the wait")
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(response.navigation, NavigationReceipt(
            title: "Slow", finalURL: "https://example.test/slow", targetID: "NEW",
            load: "timeout", reusedBrowser: true))
        XCTAssertEqual(response.action?.outcome, "unconfirmed")
        XCTAssertTrue(response.message?.contains("had not finished loading") == true, response.message ?? "")
    }

    /// A tab starts on an empty document that already reports `complete` before the page arrives.
    func testNewTabDoesNotMistakeTheInitialBlankDocumentForThePage() async throws {
        let blank = Document(url: "about:blank", readyState: "complete")
        let arriving = try await makeBrowser(Tab([
            blank, blank,
            Document(url: "https://example.test/", readyState: "loading"),
            Document(url: "https://example.test/", readyState: "complete", title: "Arrived"),
        ]))
        let arrived = await arriving.openInNewTab("https://example.test/", timeout: 10)
        XCTAssertEqual(arrived.navigation?.load, "complete", arrived.error ?? "")
        XCTAssertEqual(arrived.navigation?.title, "Arrived")
        XCTAssertEqual(arrived.navigation?.finalURL, "https://example.test/")

        let stuck = try await makeBrowser(Tab([blank]))
        let missing = await stuck.openInNewTab("https://example.test/", timeout: 0.5)
        XCTAssertEqual(missing.navigation?.load, "timeout", "a page that never arrived has not loaded")
        XCTAssertEqual(missing.action?.outcome, "unconfirmed")
    }

    func testNewTabCompletesWhenABlankPageWasRequested() async throws {
        for requested in ["about:blank", "ABOUT:BLANK"] {
            let browser = try await makeBrowser(Tab([Document(url: "about:blank", readyState: "complete")]))
            let response = await browser.openInNewTab(requested, timeout: 0.5)
            XCTAssertEqual(response.navigation?.load, "complete", "\(requested): \(response.error ?? "")")
            XCTAssertEqual(response.navigation?.finalURL, "about:blank")
        }
    }

    func testNewTabDoesNotReportAPageItWasReboundTo() async throws {
        let polling = expectation(description: "readiness check started")
        let pause = SessionOperationGate()
        let holder = try await pause.enter()
        defer { holder.finish() }
        let browser = try await makeBrowser(
            Tab([Document(url: "https://example.test/", readyState: "complete", title: "New")]),
            beforeScript: {
                polling.fulfill()
                let lease = try await pause.enter()
                lease.finish()
            })
        let opening = Task { await browser.openInNewTab("https://example.test/", timeout: 10) }
        await fulfillment(of: [polling], timeout: 5)
        try await browser.bridge.attach(toTargetID: "OTHER")
        holder.finish()
        let response = await opening.value
        XCTAssertFalse(response.ok, "the wait must not outlive its tab")
        XCTAssertNil(response.navigation)
        XCTAssertTrue(response.error?.contains("target changed") == true, response.error ?? "")
        let bound = await browser.bridge.boundTargetID
        XCTAssertEqual(bound, "OTHER")
    }
}
