import XCTest
import CoreGraphics
@testable import SpaceOKit

/// Real Unix socket, admission, session manager and on-disk ledger. The only displays
/// available to this harness are inert backings. No app or input commands are used.
final class MultiControllerSocketTests: XCTestCase {
    private final class Screen: StageDisplayBacking, @unchecked Sendable {
        let displayID: UInt32
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        private let lock = NSLock()
        private var attached = true
        var valid: Bool { lock.withLock { attached } }
        func invalidate() { lock.withLock { attached = false } }
        init(_ id: UInt32) { displayID = id }
    }

    private final class Fence: @unchecked Sendable {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)

        func started() -> Bool { entered.wait(timeout: .now() + 3) == .success }

        func hold() {
            entered.signal()
            if release.wait(timeout: .now() + 6) != .success { XCTFail("unreleased display worker") }
        }
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date()
        func now() -> Date { lock.withLock { date } }
        func advance() { lock.withLock { date.addTimeInterval(5) } }
    }

    // The daemon needs Swift's cooperative executor to answer these same clients.
    // Blocking all of its workers on socket, process or fence waits starves the daemon.
    private static func runBlocking<T: Sendable>(
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    // Only inventory calls leave the test process. Mutations are sent directly to the
    // fixture socket, so a client attempting daemon auto-start cannot create a display.
    private static func inventory(_ command: [String], socket: String, home: URL, stdin: String = "") throws -> Data {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("spaceo")
        process.arguments = command + ["--socket", socket]
        process.environment = ["HOME": home.path, "CFFIXED_USER_HOME": home.path,
                               "SPACEO_JOURNAL": "off", "SPACEO_LOG_FILE": home.appendingPathComponent("log").path]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: watchdog)
        defer { watchdog.cancel() }
        try input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return data
    }

    func testDisconnectDuringAttachmentLeavesOnlyAReusableScreen() async throws {
        var pair = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return XCTFail("socketpair") }
        defer { close(pair[0]); close(pair[1]) }
        let admission = Transport.CommandAdmission(pair[0], timeout: 5)
        let screen = Screen(93_311)
        let peer = pair[1]
        let pool = DisplayPool(stageFactory: { _, _, _, _ in
            _ = shutdown(peer, SHUT_RDWR)
            return Stage(testingBacking: screen, onlineDisplayIDs: { screen.valid ? [screen.displayID] : [] })
        })
        let manager = SessionManager(pool: pool, runJanitor: false,
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        let response = await Transport.CommandAdmission.$current.withValue(admission) {
            await manager.handle(TestController.createRequest(session: "abandoned"))
        }
        XCTAssertEqual(response.errorCode, "command_queue_expired")
        XCTAssertTrue(response.controllerLeaseID == nil)
        XCTAssertEqual(pool.sessionCount, 0)
        XCTAssertEqual(pool.displayCount, 1)
        let next = await manager.handle(TestController.createRequest(session: "abandoned"))
        XCTAssertTrue(next.ok)
        XCTAssertEqual(next.session?.displayID, screen.displayID)
        let report = try await manager.destroyAll(quitApps: true)
        XCTAssertTrue(report.isComplete)
        XCTAssertFalse(screen.valid)
    }

    func testIndependentControllersDuringAttachAndTrim() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let socket = "/tmp/spaceo-\(UUID()).sock"
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(atPath: socket + ".lock")
        }
        let store = try SessionStore(rootDirectory: root, namespace: "multi")
        let attach = Fence(), trim = Fence()
        defer { attach.release.signal(); trim.release.signal() }
        var next: UInt32 = 93_300
        let pool = DisplayPool(sessionsPerDisplay: 2, displaySize: CGSize(width: 1280, height: 800),
            budget: .default, stageFactory: { _, _, _, _ in
                next += 1
                if next == 93_302 { attach.hold() }
                let screen = Screen(next)
                return Stage(testingBacking: screen, onlineDisplayIDs: { screen.valid ? [screen.displayID] : [] })
            }, stageRetirer: { stage in
                if stage.displayID == 93_302 { trim.hold() }
                return stage.invalidate(waitingForRemoval: 0)
            })
        let clock = Clock()
        let manager = try SessionManager(pool: pool, runJanitor: false,
            reclamationPolicy: .init(now: { clock.now() }), livePersistence: .init(store: store),
            sessionFactory: { AgentSession(id: $0, slot: $1) })
        let server = Transport.Server(path: socket) { await manager.handle($0) }
        try server.start()
        defer { server.stop() }
        let keys = (0..<4).map { _ in UUID() }
        @Sendable func request(_ cmd: String, _ i: Int) -> Request {
            let id = "s-\(i)"
            return cmd == "session.create"
                ? TestController.createRequest(session: id, ownerID: id, leaseID: keys[i])
                : TestController.request(cmd, session: id, leaseID: keys[i])
        }
        @Sendable func send(_ request: Request, timeout: Double = 4) async throws -> Response {
            try await Self.runBlocking { try Transport.send(request, to: socket, timeout: timeout) }
        }
        for i in 0..<2 {
            let created = try await send(request("session.create", i))
            XCTAssertTrue(created.ok, created.error ?? "")
        }
        let first = try XCTUnwrap(try store.load()?.sessions.first)
        let third = Task { try await send(request("session.create", 2), timeout: 9) }
        let attaching = try await Self.runBlocking { attach.started() }
        XCTAssertTrue(attaching)
        clock.advance()
        var wrong = request("session.heartbeat", 0)
        wrong.controllerLeaseID = keys[1]
        let refused = try await send(wrong, timeout: 2)
        XCTAssertFalse(refused.ok)
        XCTAssertTrue(refused.controllerLeaseID == nil)
        let renewal = try await send(request("session.heartbeat", 0), timeout: 2)
        XCTAssertTrue(renewal.ok, renewal.error ?? "")
        XCTAssertTrue(renewal.controllerLeaseID == keys[0])
        let updated = try XCTUnwrap(try store.load()?.sessions.first)
        XCTAssertEqual(first.lastKnownPlacement, updated.lastKnownPlacement)
        XCTAssertGreaterThan(updated.revision, first.revision)
        XCTAssertGreaterThan(try XCTUnwrap(updated.lease?.expiresAt), try XCTUnwrap(first.lease?.expiresAt))
        XCTAssertNil(renewal.displayTarget)
        XCTAssertFalse(renewal.warnings?.isEmpty ?? true)
        attach.release.signal()
        let attached = try await third.value
        XCTAssertTrue(attached.ok, attached.error ?? "")
        let fourth = try await send(request("session.create", 3))
        XCTAssertTrue(fourth.ok)
        let listed = try await send(request("session.list", 1))
        let rows = try XCTUnwrap(listed.sessions)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(Set(rows.map(\.displayID)).count, 2)
        XCTAssertEqual(rows.filter { $0.redacted != true }.map(\.id), ["s-1"])
        let cli = try await Self.runBlocking {
            try Self.inventory(["session", "list", "--json"], socket: socket, home: root)
        }
        let cliRows = try XCTUnwrap(Wire.decoder.decode(Response.self, from: cli).sessions)
        XCTAssertEqual(cliRows.count, 4)
        XCTAssertTrue(cliRows.allSatisfy { $0.redacted == true })
        let messages = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}
        {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"spaceo_session_list","arguments":{}}}

        """
        let mcp = try await Self.runBlocking {
            try Self.inventory(["mcp"], socket: socket, home: root, stdin: messages)
        }
        let result = try XCTUnwrap(mcp.split(separator: 10).last)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result)) as? [String: Any])
        XCTAssertEqual(body["id"] as? Int, 2)
        let payload = try XCTUnwrap(body["result"] as? [String: Any])
        let content = try XCTUnwrap(payload["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        for i in 0..<4 { XCTAssertTrue(text.contains("session 's-\(i)'")) }
        XCTAssertFalse(text.contains("[yours]"))
        for i in 2..<4 {
            let destroyed = try await send(request("session.destroy", i))
            XCTAssertTrue(destroyed.ok)
        }
        var cleanup = Request(cmd: "pool.trim")
        cleanup.operatorScope = true
        let trimming = Task { try await send(cleanup, timeout: 9) }
        let retiring = try await Self.runBlocking { trim.started() }
        XCTAssertTrue(retiring)
        let heartbeat = try await send(request("session.heartbeat", 1), timeout: 2)
        XCTAssertTrue(heartbeat.ok, heartbeat.error ?? "")
        trim.release.signal()
        let trimmed = try await trimming.value
        XCTAssertTrue(trimmed.ok)
        XCTAssertEqual(trimmed.displays?.count, 1)
        for i in 0..<2 {
            let destroyed = try await send(request("session.destroy", i))
            XCTAssertTrue(destroyed.ok)
        }
        // Repeat simultaneous bursts with new owners reusing the same names. Keep
        // all four sessions alive until each wave has verified its coverage.
        for wave in 0..<12 {
            let credentials = (0..<4).map { _ in UUID() }
            for cmd in ["session.create", "session.heartbeat", "session.list", "session.destroy"] {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for i in 0..<4 {
                        group.addTask {
                            var message = request(cmd, i)
                            message.controllerLeaseID = credentials[i]
                            if cmd == "session.create" {
                                message.controllerOwner = TestController.owner(id: "wave-\(wave)-\(i)")
                                message.title = "private-\(wave)-\(i)"
                            }
                            let reply = try await send(message)
                            XCTAssertTrue(reply.ok, reply.error ?? "")
                            if cmd == "session.list" {
                                let rows = try XCTUnwrap(reply.sessions)
                                XCTAssertEqual(rows.count, 4)
                                XCTAssertEqual(rows.compactMap(\.title), ["private-\(wave)-\(i)"])
                                XCTAssertEqual(Set(rows.map(\.displayID)).count, 2)
                            }
                        }
                    }
                    try await group.waitForAll()
                }
            }
            XCTAssertEqual(pool.sessionCount, 0)
            XCTAssertEqual(try store.load()?.sessions.count, 0)
        }
        XCTAssertEqual(next, 93_303, "repeat bursts must reuse the two warm displays")
        let cleaned = try await send(cleanup)
        XCTAssertTrue(cleaned.ok)
        XCTAssertEqual(pool.displayCount, 0)
        XCTAssertEqual(try store.load()?.sessions.count, 0)
    }
}
