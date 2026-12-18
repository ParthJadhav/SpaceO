import Darwin
import Foundation
import SpaceOKit

/// A refused operator action that stays on screen, and the recovery the Viewer offers when the
/// daemon itself is the reason.
extension ViewerModel {

    // MARK: - Condition

    var daemonCondition: ViewerDaemonCondition {
        ViewerDaemonCondition.evaluate(
            daemon: infrastructure.daemon,
            liveSessions: attachedSessions.count,
            virtualDisplays: infrastructure.displays.count)
    }

    // MARK: - Refused actions

    func dismissActionFailure() {
        actionFailure = nil
    }

    /// Drop a refusal that is no longer true: the display went away, or the session did.
    func resolveActionFailureIfNeeded() {
        guard let failure = actionFailure else { return }
        let resolved = failure.isResolved(
            displayIDs: Set(infrastructure.displays.map(\.displayID)),
            sessionIDs: Set(sessions.map(\.id)))
        if resolved { actionFailure = nil }
    }

    /// Ask again for what was refused. Only display removal is retried: it is the one refusal
    /// that waiting can change, and it still asks first.
    func retryActionFailure() {
        guard let failure = actionFailure, case let .removeDisplay(id) = failure.subject else {
            return
        }
        actionFailure = nil
        request(.removeDisplay(id))
    }

    // MARK: - Recovery sheet

    func presentRecovery() {
        guard connectivity == .connected else { return }
        if !recovery.isRunning { recovery = ViewerRecoveryState() }
        recoveryPresented = true
        sampleRecoveryHostHealth()
    }

    /// Closing the sheet never cancels a run: stopping half-way would leave no daemon at all.
    func dismissRecovery() {
        recoveryPresented = false
    }

    /// One read-only interval, about five seconds. It decides nothing by itself; the run
    /// samples again before it ends a process.
    func sampleRecoveryHostHealth() {
        guard recovery.hostHealth != .sampling, !recovery.isRunning else { return }
        guard !isPreview else {
            recovery.hostHealth = .settled
            return
        }
        recovery.hostHealth = .sampling
        let environment = recoveryEnvironment
        Task.detached(priority: .userInitiated) { [weak self] in
            let report = environment.sampleHostHealth()
            await MainActor.run { [weak self] in
                self?.recovery.hostHealth = ViewerDaemonRecovery.hostHealth(report)
            }
        }
    }

    var endProcessBlockers: [String] {
        ViewerEndProcessPolicy.blockers(
            condition: daemonCondition,
            hostHealth: recovery.hostHealth,
            refusedToStop: recovery.canEndProcess(daemon: daemonCondition.instanceID))
    }

    /// Restart the daemon the ordinary way. Never ends a process.
    func runRecovery() {
        startRecovery { recovery, condition in recovery.restart(condition) }
    }

    /// The operator confirmed ending the daemon's process. Refused unless every blocker has
    /// cleared; the run checks the process and this Mac's health once more before signalling.
    func endDaemonProcess() {
        guard endProcessBlockers.isEmpty else { return }
        startRecovery { recovery, condition in recovery.endProcess(condition) }
    }

    private func startRecovery(
        _ work: @escaping @Sendable (ViewerDaemonRecovery, ViewerDaemonCondition) -> ViewerRecoveryOutcome
    ) {
        guard !recovery.isRunning, !isPreview else { return }
        let condition = daemonCondition
        // The person's hands come off the session before its daemon goes away.
        releaseHumanControl(resumeAgents: true)
        recovery.phase = .running
        recovery.progress = []
        expectedDaemonRestartUntil = .distantFuture
        let environment = recoveryEnvironment
        let report: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor [weak self] in self?.recovery.append(line) }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let run = ViewerDaemonRecovery(environment: environment, progress: report)
            let outcome = work(run, condition)
            await MainActor.run { [weak self] in
                self?.finishRecovery(outcome, daemon: condition.instanceID)
            }
        }
    }

    /// `daemon` is the instance the run was started against, which is the one a refusal
    /// belongs to; the daemon answering now may already be another.
    func finishRecovery(_ outcome: ViewerRecoveryOutcome, daemon: UUID?) {
        recovery.finish(outcome, daemon: daemon)
        // The poll that notices the new process may land a moment after this. A refusal
        // restarted nothing, so a restart seen later is someone else's and is announced.
        if case .refused = outcome {
            expectedDaemonRestartUntil = nil
        } else {
            expectedDaemonRestartUntil = Date().addingTimeInterval(30)
        }
        appendEvent(
            severity: outcome.isSuccess ? .info : .warning,
            title: outcome.isSuccess ? "SpaceO recovered" : "SpaceO recovery incomplete",
            detail: outcome.message)
        accessibilityAnnouncement(outcome.message)
        refreshControlPlane(afterMutation: true)
        // A fresh sample: the next step the sheet offers depends on it.
        sampleRecoveryHostHealth()
    }

    private var isPreview: Bool { ViewerPreviewScenario.current != nil }
}

// MARK: - Production seams

extension ViewerRecoveryEnvironment {
    /// Output kept from one helper run.
    static let maximumHelperOutput = 64 * 1024

    static func production(
        transport: @escaping ViewerModel.DaemonTransport
    ) -> ViewerRecoveryEnvironment {
        ViewerRecoveryEnvironment(
            runHelper: { arguments in runBundledHelper(arguments) },
            sampleHostHealth: { DisplayHostHealthReport.preview() },
            daemonProcess: { pid, startedAt in
                guard let startedAt,
                      let identity = ProcessIdentity.current(of: pid), identity.isPrecise,
                      executableName(of: pid) == "spaceo" else { return nil }
                let kernelStart = Double(identity.startedAtMicroseconds) / 1_000_000
                guard abs(kernelStart - startedAt.timeIntervalSince1970)
                        <= ViewerDaemonRecovery.startTimeTolerance else { return nil }
                return identity
            },
            isAlive: { $0.isAlive },
            signal: { identity, signal in
                // Re-read the identity immediately before signalling: a recycled pid is a
                // stranger's process.
                guard identity.isPrecise, identity.isAlive,
                      executableName(of: identity.pid) == "spaceo" else { return false }
                return kill(identity.pid, signal) == 0
            },
            spaceODisplaysOnline: { Stage.spaceODisplayIDs().count },
            daemonStatus: {
                for _ in 0..<10 {
                    if let response = try? transport(Request(cmd: "pool")), response.ok,
                       let daemon = response.daemon {
                        return daemon
                    }
                    usleep(300_000)
                }
                return nil
            },
            journalSafety: { Stage.displaySafetyStatus() },
            sleep: { Thread.sleep(forTimeInterval: max(0, min($0, 5))) })
    }

    private static func executableName(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).lastPathComponent
    }

    /// Runs the CLI that ships inside this Viewer, so the daemon it starts is this version.
    /// Output goes to a private file rather than a pipe: the helper can start a daemon that
    /// outlives it, and an inherited pipe would never reach end-of-file.
    private static func runBundledHelper(_ arguments: [String]) -> ViewerHelperResult {
        guard let executable = ViewerDaemonExecutable.resolve() else {
            return ViewerHelperResult(
                exitStatus: 127, output: "The SpaceO helper is not available in this build.")
        }
        // A drain legitimately waits for agents; everything else answers within two minutes.
        let waitsForSessions = arguments.contains("--timeout")
        return run(executable, arguments: arguments,
                   allowance: waitsForSessions
                       ? TimeInterval(ViewerDaemonRecovery.restartTimeoutSeconds + 60) : 150)
    }

    /// Run `executable` to completion or `allowance`, keeping a bounded amount of what it said.
    static func run(_ executable: URL, arguments: [String],
                    allowance: TimeInterval) -> ViewerHelperResult {
        let capture = FileManager.default.temporaryDirectory
            .appendingPathComponent("spaceo-viewer-helper-\(UUID().uuidString).log")
        guard FileManager.default.createFile(
            atPath: capture.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let sink = try? FileHandle(forWritingTo: capture) else {
            return ViewerHelperResult(
                exitStatus: 126, output: "Could not record the SpaceO helper's output.")
        }
        defer {
            try? sink.close()
            try? FileManager.default.removeItem(at: capture)
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = sink
        process.standardError = sink
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return ViewerHelperResult(exitStatus: 126, output: error.localizedDescription)
        }
        if exited.wait(timeout: .now() + max(0.1, allowance)) == .timedOut {
            process.terminate()
            _ = exited.wait(timeout: .now() + 5)
            return ViewerHelperResult(
                exitStatus: 124, output: "The SpaceO helper did not finish in time.")
        }
        let data = (try? FileHandle(forReadingFrom: capture))
            .flatMap { try? $0.read(upToCount: maximumHelperOutput) } ?? Data()
        return ViewerHelperResult(
            exitStatus: process.terminationStatus,
            output: String(decoding: data, as: UTF8.self))
    }
}
