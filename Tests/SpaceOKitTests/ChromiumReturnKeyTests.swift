import Foundation
import XCTest
@testable import SpaceOKit

/// Return pressed through the real `ChromiumBridge` in a real Chromium page.
///
/// The other bridge tests check which events are sent. Only a browser can show that a form then
/// submits and a textarea gains a line. Chrome runs headless with its home, profile and temporary
/// files in one throwaway folder: no window, display, desktop input, pasteboard or user profile.
/// It starts only when `CI` is set, so a plain `swift test` launches no browser on a personal Mac.
final class ChromiumReturnKeyTests: XCTestCase {
    private static let chrome = URL(
        fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")

    func testReturnSubmitsAFormAndAddsALineInChrome() async throws {
        guard ProcessInfo.processInfo.environment["CI"] != nil else {
            throw XCTSkip("set CI=1 to run this check in headless Chrome")
        }
        guard FileManager.default.isExecutableFile(atPath: Self.chrome.path) else {
            throw XCTSkip("Google Chrome is not installed")
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("spaceo-return-\(UUID().uuidString)", isDirectory: true)
        let profile = root.appendingPathComponent("profile", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        for folder in [profile, home] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let page = root.appendingPathComponent("return.html")
        try """
        <!doctype html><meta charset=utf-8><title>return</title>
        <form id=f><input id=q></form><textarea id=a></textarea>
        <script>
          let submits=0,keydown=0,keypress=0;
          f.onsubmit=e=>{e.preventDefault();submits++};
          document.addEventListener('keydown',()=>keydown++);
          document.addEventListener('keypress',()=>keypress++);
          function start(field){submits=keydown=keypress=0;q.value=a.value='';field.focus();return 'ok'}
          function result(){return `submits=${submits} lines=${a.value.split('\\n').length-1} `
            +`keydown=${keydown} keypress=${keypress}`}
        </script>
        """.write(to: page, atomically: false, encoding: .utf8)

        let browser = Process()
        browser.executableURL = Self.chrome
        browser.arguments = [
            "--headless=new", "--remote-debugging-port=0", "--remote-debugging-address=127.0.0.1",
            "--user-data-dir=\(profile.path)", "--no-first-run", "--no-default-browser-check",
            "--use-mock-keychain", "--disable-background-networking", "--disable-component-update",
            page.absoluteString,
        ]
        browser.environment = ProcessInfo.processInfo.environment
            .merging(["CFFIXED_USER_HOME": home.path]) { _, new in new }
        browser.standardOutput = FileHandle.nullDevice
        browser.standardError = FileHandle.nullDevice
        try browser.run()
        defer { Self.stop(browser) }

        let bridge = ChromiumBridge(port: try await Self.port(of: browser, profile: profile))
        let ready = await bridge.waitUntilReady(timeout: 30)
        XCTAssertTrue(ready, "Chrome opened its DevTools port but listed no page")
        try await bridge.attachToLaunchedTarget()
        try await Self.waitForPage(bridge)
        let version = try await bridge.evaluate("navigator.userAgent.match(/Chrome\\/\\S+/)[0]")

        for combo in ["return", "shift+return"] {
            for (field, expected) in [("q", "submits=1 lines=0 keydown=1 keypress=1"),
                                      ("a", "submits=0 lines=1 keydown=1 keypress=1")] {
                _ = try await bridge.evaluate("start(\(field))")
                try await bridge.type("query")
                try await bridge.key(combo)
                let seen = try await Self.settledResult(bridge, expected: expected)
                // Kept in the test log as the measured result, on a pass as well as a failure.
                print("Return check (real ChromiumBridge, headless \(version)): "
                      + "\(combo) in \(field == "q" ? "form" : "textarea"): \(seen)")
                XCTAssertEqual(seen, expected, "\(combo) in \(field == "q" ? "a form" : "a textarea")")
            }
        }
        await bridge.detach()
    }

    /// Chrome writes the port it bound to its profile. A sandbox can stop Chrome from starting,
    /// which says nothing about Return, so that skips with the exit status.
    private static func port(of browser: Process, profile: URL) async throws -> Int {
        let file = profile.appendingPathComponent("DevToolsActivePort")
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if let line = try? String(contentsOf: file, encoding: .utf8).split(separator: "\n").first,
               let port = Int(line) { return port }
            guard browser.isRunning else {
                throw XCTSkip("Chrome could not start here (exit \(browser.terminationStatus))")
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw XCTSkip("Chrome did not open its DevTools port within 60 seconds")
    }

    private static func waitForPage(_ bridge: ChromiumBridge) async throws {
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            let state = try? await bridge.evaluate("document.title + document.readyState")
            if state == "returncomplete" { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("the test page did not load")
    }

    /// Waits for the expected state, then once more so that a second submit or line is seen too.
    private static func settledResult(_ bridge: ChromiumBridge, expected: String) async throws -> String {
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, try await bridge.evaluate("result()") != expected {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        return try await bridge.evaluate("result()")
    }

    private static func stop(_ browser: Process) {
        browser.terminate()
        let deadline = Date().addingTimeInterval(5)
        while browser.isRunning, Date() < deadline { usleep(50_000) }
        if browser.isRunning { kill(browser.processIdentifier, SIGKILL) }
        browser.waitUntilExit()
    }
}
