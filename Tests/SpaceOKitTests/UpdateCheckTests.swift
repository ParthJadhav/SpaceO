import XCTest
@testable import SpaceOKit

/// The release lookup behind `spaceo doctor`. Requests go to a loopback server, never GitHub.
final class UpdateCheckTests: XCTestCase {
    private static let tag = "https://github.com/ParthJadhav/SpaceO/releases/tag/"

    private func check(_ location: String?, cli: String = "1.1.2") -> UpdateCheck? {
        UpdateCheck(location: location, cliVersion: cli)
    }

    private func redirect(to location: String) -> ChromiumBridgeTests.FakeDevTools.Behavior {
        .raw("HTTP/1.1 302 Found\r\nLocation: \(location)\r\nSet-Cookie: id=1\r\n"
            + "Content-Length: 0\r\nConnection: close\r\n\r\n")
    }

    // MARK: - Versions

    func testVersionsCompareNumerically() {
        for (latest, cli, newer) in [
            ("1.1.3", "1.1.2", true), ("1.1.10", "1.1.9", true), ("1.10.0", "1.9.9", true),
            ("2.0.0", "1.99.99", true), ("1.1.2", "1.1.2", false), ("1.1.9", "1.1.10", false),
            ("1.9.9", "2.0.0", false),
        ] {
            let update = check(Self.tag + "v" + latest, cli: cli)
            XCTAssertEqual(update?.latestVersion, latest)
            XCTAssertEqual(update?.isNewer, newer, "\(latest) against \(cli)")
        }
    }

    func testOnlyThisRepositorysExactReleaseAddressIsAccepted() {
        for location in [
            nil, "", "https://github.com/ParthJadhav/SpaceO/releases",
            "http://github.com/ParthJadhav/SpaceO/releases/tag/v9.0.0",
            "https://example.com/ParthJadhav/SpaceO/releases/tag/v9.0.0",
            "https://github.com.example.com/ParthJadhav/SpaceO/releases/tag/v9.0.0",
            "https://github.com@example.com/ParthJadhav/SpaceO/releases/tag/v9.0.0",
            "https://github.com/someone/SpaceO/releases/tag/v9.0.0",
            "/ParthJadhav/SpaceO/releases/tag/v9.0.0",
            Self.tag + "9.0.0", Self.tag + "v9", Self.tag + "v9.0", Self.tag + "v9.0.0.0",
            Self.tag + "v9..0", Self.tag + "v9.0.0-beta", Self.tag + "v9.0.0?x=1", Self.tag + "v9.0.0/",
            Self.tag + "v+9.0.0", Self.tag + "v-9.0.0", Self.tag + "v09.0.0", Self.tag + "v９.0.0",
            Self.tag + "v9.0.0\u{1B}[31m", Self.tag + "v99999999999999999999999.0.0",
        ] {
            XCTAssertNil(check(location), location ?? "nil")
        }
        XCTAssertNil(check(Self.tag + "v9.0.0", cli: "unknown"))
    }

    // MARK: - JSON

    func testPayloadSeparatesNewerCurrentAndUnknown() throws {
        let newer = UpdateCheck.payload(check(Self.tag + "v1.2.0"))
        XCTAssertEqual(newer["available"] as? Bool, true)
        XCTAssertEqual(newer["latestVersion"] as? String, "1.2.0")
        XCTAssertEqual(newer["upgradeCommand"] as? String, UpdateCheck.upgradeCommand)
        XCTAssertEqual(newer["releaseNotesURL"] as? String, Self.tag + "v1.2.0")

        let current = UpdateCheck.payload(check(Self.tag + "v1.1.2"))
        XCTAssertEqual(current["available"] as? Bool, false)
        XCTAssertEqual(current["latestVersion"] as? String, "1.1.2")
        XCTAssertTrue(current["upgradeCommand"] is NSNull)
        XCTAssertTrue(current["releaseNotesURL"] is NSNull)

        let unknown = UpdateCheck.payload(nil)
        XCTAssertEqual(Set(unknown.keys), Set(newer.keys))
        XCTAssertTrue(unknown.values.allSatisfy { $0 is NSNull })
        for payload in [newer, current, unknown] {
            XCTAssertTrue(JSONSerialization.isValidJSONObject(payload))
        }
    }

    /// The printed command and the address asked must stay the ones the installer uses.
    func testCommandAndAddressMatchTheInstaller() throws {
        let installer = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("install.sh"), encoding: .utf8)
        XCTAssertTrue(installer.contains("#   \(UpdateCheck.upgradeCommand)\n"))
        XCTAssertTrue(installer.contains("local repository=\"ParthJadhav/SpaceO\""))
        XCTAssertTrue(installer.contains("\"https://github.com/$1/releases/latest\""))
        XCTAssertEqual(UpdateCheck.latestReleaseURL.absoluteString,
                       "https://github.com/ParthJadhav/SpaceO/releases/latest")
        XCTAssertEqual(UpdateCheck.deadline, 3)
    }

    // MARK: - Request

    private func lookUp(_ behavior: ChromiumBridgeTests.FakeDevTools.Behavior,
                        within deadline: TimeInterval = 3) throws -> (location: String?, requests: [String]) {
        let requests = RequestLog()
        let server = try XCTUnwrap(ChromiumBridgeTests.FakeDevTools(
            behavior: behavior, requestObserver: { requests.append($0) }))
        defer { server.stop() }
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/latest"))
        return (UpdateCheck.redirectLocation(of: url, within: deadline), requests.all)
    }

    private final class RequestLog: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        func append(_ request: String) { lock.withLock { stored.append(request) } }
        var all: [String] { lock.withLock { stored } }
    }

    func testOneAnonymousHeadRequestReadsTheRedirect() throws {
        let (location, requests) = try lookUp(redirect(to: Self.tag + "v9.9.9"))
        XCTAssertEqual(location, Self.tag + "v9.9.9")
        XCTAssertEqual(requests.count, 1)

        let lines = try XCTUnwrap(requests.first).components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines.first, "HEAD /latest HTTP/1.1")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.components(separatedBy: ": ")
            headers[parts[0].lowercased()] = parts.dropFirst().joined(separator: ": ")
        }
        XCTAssertEqual(headers["user-agent"], "SpaceO", "no version, OS build or CFNetwork default")
        XCTAssertEqual(headers["accept-language"], "en", "not the user's languages")
        XCTAssertEqual(Set(headers.keys).subtracting([
            "host", "user-agent", "accept", "accept-language", "accept-encoding", "connection", "priority",
        ]), [], "no cookie, credential or identifier is sent")
    }

    func testTheRedirectIsNotFollowed() throws {
        let (location, requests) = try lookUp(redirect(to: "/next"))
        XCTAssertEqual(location, "/next")
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(check(location))
    }

    func testAnAnswerWithoutARedirectIsNoAnswer() throws {
        XCTAssertNil(try lookUp(.body { _ in "{}" }).location)
    }

    func testAnUnreachableHostIsNoAnswer() throws {
        let server = try XCTUnwrap(ChromiumBridgeTests.FakeDevTools(behavior: .body { _ in "" }))
        server.stop()
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(server.port)/latest"))
        XCTAssertNil(UpdateCheck.redirectLocation(of: url, within: 3))
    }

    func testASilentServerCannotHoldTheCallerPastTheDeadline() throws {
        let started = ContinuousClock.now
        XCTAssertNil(try lookUp(.stalled(sendHeaders: false), within: 0.3).location)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(1.5))
    }
}
