import Foundation
import XCTest
@testable import SpaceOKit

/// Return pressed through the real `ChromiumBridge` in a real Chromium page.
///
/// The other bridge tests check which events are sent. Only a browser can show that a form then
/// submits and a textarea gains a line. Chrome runs headless with a throwaway home and profile, and
/// opens only the page below: no window, display, desktop input, pasteboard or user profile.
/// It starts only when `CI` is set, so a plain `swift test` launches no browser on a personal Mac.
///
/// Each run records both halves: "before" replays the key events SpaceO used to send for Return,
/// "after" presses it through the bridge. On GitHub Actions an unusable browser fails, never skips.
final class ChromiumReturnKeyTests: XCTestCase {
    private static let chrome = URL(
        fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")

    func testReturnSubmitsAFormAndAddsALineInChrome() async throws {
        guard ProcessInfo.processInfo.environment["CI"] != nil else {
            throw XCTSkip("set CI=1 to run this check in headless Chrome")
        }
        guard FileManager.default.isExecutableFile(atPath: Self.chrome.path) else {
            throw Self.unavailable("Google Chrome is not installed")
        }
        // `temporaryDirectory` ignores TMPDIR, which can be the only temporary folder a sandbox allows.
        let temporary = ProcessInfo.processInfo.environment["TMPDIR"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? FileManager.default.temporaryDirectory
        let root = temporary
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
            // macOS can refuse a sandbox inside another one, which would stop Chrome's page process
            // when the tests themselves run in a sandbox. Any outer sandbox still applies, and the
            // only page opened is the one written above.
            "--no-sandbox", page.absoluteString,
        ]
        browser.environment = ProcessInfo.processInfo.environment
            .merging(["CFFIXED_USER_HOME": home.path]) { _, new in new }
        let log = root.appendingPathComponent("chrome.log")
        try Data().write(to: log)
        browser.standardOutput = FileHandle.nullDevice
        browser.standardError = try FileHandle(forWritingTo: log)
        try browser.run()
        defer { Self.stop(browser) }

        let bridge = ChromiumBridge(port: try await Self.port(of: browser, profile: profile, log: log))
        let target = try await Self.loadedPage(bridge, log: log)
        let version = try await bridge.evaluate("navigator.userAgent.match(/Chrome\\/\\S+/)[0]")

        let old = URLSession.shared.webSocketTask(with: target.webSocketURL)
        old.resume()
        defer { old.cancel(with: .goingAway, reason: nil) }

        for (combo, modifiers) in [("return", 0), ("shift+return", 8)] {
            for (field, id, done) in [("form", "q", "submits=1 lines=0"),
                                      ("textarea", "a", "submits=0 lines=1")] {
                _ = try await bridge.evaluate("start(\(id))")
                try await bridge.type("query")
                try await Self.sendOldReturn(over: old, modifiers: modifiers)
                try await Self.check("before (old key events replayed)", "\(combo) in \(field)", version,
                                     bridge, expected: "submits=0 lines=0 keydown=1 keypress=0")

                _ = try await bridge.evaluate("start(\(id))")
                try await bridge.type("query")
                try await bridge.key(combo)
                try await Self.check("after (real ChromiumBridge)", "\(combo) in \(field)", version,
                                     bridge, expected: "\(done) keydown=1 keypress=1")
            }
        }
        await bridge.detach()
    }

    /// What SpaceO sent for Return before the fix: a `rawKeyDown` with no text, then `keyUp`.
    private static func sendOldReturn(over socket: URLSessionWebSocketTask, modifiers: Int) async throws {
        for (id, type) in ["rawKeyDown", "keyUp"].enumerated() {
            try await socket.send(.string("""
            {"id":\(id + 1),"method":"Input.dispatchKeyEvent","params":{"type":"\(type)","key":"Enter",\
            "code":"Enter","windowsVirtualKeyCode":13,"nativeVirtualKeyCode":36,"modifiers":\(modifiers)}}
            """))
        }
    }

    /// Prints the measured result, on a pass as well as a failure, so the test log keeps it.
    private static func check(_ route: String, _ step: String, _ version: String,
                              _ bridge: ChromiumBridge, expected: String) async throws {
        let seen = try await settledResult(bridge, expected: expected)
        print("Return check, \(route), headless \(version): \(step): \(seen)")
        XCTAssertEqual(seen, expected, "\(route): \(step)")
    }

    /// A local sandbox can stop Chrome from starting, which says nothing about Return, so that
    /// skips. The hosted runner has Chrome, so there a skip would hide that nothing was checked.
    private static func unavailable(_ reason: String) -> Error {
        ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"
            ? SpaceOError.unsupportedTarget(reason) : XCTSkip(reason)
    }

    /// Chrome writes the port it bound to its profile.
    private static func port(of browser: Process, profile: URL, log: URL) async throws -> Int {
        let file = profile.appendingPathComponent("DevToolsActivePort")
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if let line = try? String(contentsOf: file, encoding: .utf8).split(separator: "\n").first,
               let port = Int(line) { return port }
            guard browser.isRunning else {
                throw unavailable("Chrome could not start here (exit \(browser.terminationStatus)): "
                                  + output(log))
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw unavailable("Chrome did not open its DevTools port within 60 seconds: " + output(log))
    }

    private static func output(_ log: URL) -> String {
        String(decoding: ((try? Data(contentsOf: log)) ?? Data()).suffix(1_500), as: UTF8.self)
    }

    /// A command that times out unbinds the page, so each attempt attaches again. That does nothing
    /// while the page is still bound.
    private static func loadedPage(_ bridge: ChromiumBridge,
                                   log: URL) async throws -> ChromiumBridge.Target {
        var last = "no attempt finished"
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            do {
                let target = try await bridge.attachToLaunchedTarget()
                last = try await bridge.evaluate("document.title + ' ' + document.readyState")
                if last == "return complete" { return target }
            } catch { last = "\(error)" }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw unavailable("Chrome's page was not usable within 60 seconds. Last result: \(last). "
                          + "Chrome's log: " + output(log))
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
