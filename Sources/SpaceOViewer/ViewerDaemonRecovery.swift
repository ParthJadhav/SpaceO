import Darwin
import Foundation
import SpaceOKit

// MARK: - What the daemon says about display changes

/// Whether the running daemon will add or remove a virtual display right now.
///
/// The daemon has always reported this (`displaySafety`, `hostHealth`), and the Viewer never
/// read it: it offered Remove Display against a daemon that had already said it would refuse,
/// then showed the refusal for one poll. Derived only from the last control-plane answer.
enum ViewerDisplaySafety: Equatable, Sendable {
    case ready
    /// Refusing for now; the daemon resumes on its own once the Mac settles.
    case paused(reasons: [String])
    /// Stopped until an operator recovers it. Nothing resumes by waiting.
    case blocked(reason: String)

    static let maximumReasonLength = 240

    static func evaluate(_ daemon: DaemonRuntimeInfo?) -> ViewerDisplaySafety {
        // A daemon too old to report either field has not said no: absence is not a refusal.
        guard let daemon else { return .ready }
        if let safety = daemon.displaySafety, safety.state == .blocked {
            return .blocked(reason: bounded(safety.reason ?? ""))
        }
        guard let health = daemon.hostHealth, health.state == .blocked else { return .ready }
        if health.temporaryRefusal == true {
            return .paused(reasons: health.reasons.prefix(8).map(bounded))
        }
        return .blocked(reason: bounded("host health: " + health.reasons.joined(separator: ", ")))
    }

    private static func bounded(_ text: String) -> String {
        String(text.prefix(maximumReasonLength))
    }

    var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }

    /// The daemon's own words, for the person who wants them and for a bug report.
    var daemonReason: String? {
        switch self {
        case .ready: nil
        case let .paused(reasons): reasons.joined(separator: ", ")
        case let .blocked(reason): reason.isEmpty ? nil : reason
        }
    }

    /// Why, as a noun phrase that completes "after <cause>". Nil for a reason this build does
    /// not recognise, so the daemon's own words are shown instead of a guess.
    var cause: String? {
        guard let reason = daemonReason?.lowercased() else { return nil }
        if reason.contains("swap_activity") { return "heavy memory swapping" }
        if reason.contains("memory_pressure") { return "low memory" }
        if reason.contains("waiting_for_quiet_intervals") { return "heavy memory use" }
        if reason.contains("colorsync") { return "a busy colour service" }
        return nil
    }

    /// The reason in a few words: the recognised cause, else the daemon's words without the
    /// boilerplate around them.
    var shortReason: String? {
        if let cause { return cause.prefix(1).uppercased() + cause.dropFirst() }
        guard let daemonReason else { return nil }
        let reason = Self.concise(daemonReason)
        return reason.isEmpty ? nil : String(reason.prefix(80))
    }

    /// A daemon refusal without the wrapper every display-safety refusal carries: what was
    /// being attempted, "circuit is open", and the pointer to the safety document.
    static func concise(_ text: String) -> String {
        var reason = text
        if let marker = reason.range(of: "circuit is open: ") {
            reason = String(reason[marker.upperBound...])
            if let semicolon = reason.firstIndex(of: ";") {
                reason = String(reason[..<semicolon])
            }
        }
        return reason.trimmingCharacters(in: .whitespaces)
    }

    /// A latch the documented `safety clear-host-health` recovery can clear once the owner is
    /// gone. Every other failure class needs the operator to read the log first.
    var isHostHealthLatch: Bool {
        guard case let .blocked(reason) = self else { return false }
        return reason.lowercased().contains("host health")
    }
}

/// Everything the recovery surfaces need to know about the running daemon, in one value.
struct ViewerDaemonCondition: Equatable, Sendable {
    var runningVersion: String?
    var viewerVersion: String
    var safety: ViewerDisplaySafety
    var pid: Int32?
    /// The daemon process this describes. A refusal to stop belongs to one instance.
    var instanceID: UUID?
    /// When the daemon says it started; checked against the kernel before any signal.
    var startedAt: Date?
    var liveSessions: Int
    var virtualDisplays: Int
    var supervisedByLaunchd: Bool

    static func evaluate(
        daemon: DaemonRuntimeInfo?,
        liveSessions: Int,
        virtualDisplays: Int,
        viewerVersion: String = SpaceOVersion.current
    ) -> ViewerDaemonCondition {
        let version = daemon.map { String($0.version.prefix(40)) }.flatMap { $0.isEmpty ? nil : $0 }
        return ViewerDaemonCondition(
            runningVersion: version,
            viewerVersion: viewerVersion,
            safety: .evaluate(daemon),
            pid: daemon?.pid,
            instanceID: daemon?.instanceID,
            startedAt: daemon?.startedAt,
            liveSessions: max(0, liveSessions),
            virtualDisplays: max(0, virtualDisplays),
            supervisedByLaunchd: daemon?.supervisedByLaunchd == true)
    }

    var isOutdated: Bool {
        guard let runningVersion else { return false }
        return runningVersion != viewerVersion
    }

    /// Whether anything here is worth a recovery sheet.
    var needsRecovery: Bool { isOutdated || safety.isBlocked }

    /// A blocked daemon is stopped and replaced; an outdated one that still works is restarted
    /// once its sessions finish.
    var plan: ViewerRecoveryPlan { safety.isBlocked ? .replaceBlockedDaemon : .restartWhenIdle }

    // MARK: Words

    static let outdatedTitle = "Restart to finish updating"

    var title: String {
        switch safety {
        case .blocked: "SpaceO needs recovery"
        case .paused: "Display changes paused"
        case .ready: isOutdated ? Self.outdatedTitle : "SpaceO is running"
        }
    }

    /// The two versions, when they differ.
    var versionNote: String? {
        guard isOutdated, let runningVersion else { return nil }
        return "Running \(runningVersion); this Viewer is \(viewerVersion)."
    }

    var explanation: String {
        switch safety {
        case .blocked:
            let why = safety.cause.map { "Blocked after \($0)." } ?? "Blocked as a precaution."
            guard isOutdated, let runningVersion else { return why + " Restart to recover." }
            return why + " Restart to update from \(runningVersion)."
        case .paused:
            let why = safety.cause.map { "Paused after \($0). " } ?? ""
            return why + "Resumes on its own."
        case .ready:
            return versionNote ?? ""
        }
    }

    /// What pressing the sheet's primary button does, before it is pressed.
    var planSummary: String {
        let sessions = liveSessions == 1 ? "1 session" : "\(liveSessions) sessions"
        switch plan {
        case .restartWhenIdle:
            return liveSessions == 0
                ? "Restarts into \(viewerVersion)."
                : "Restarts into \(viewerVersion) once \(sessions) "
                    + (liveSessions == 1 ? "finishes." : "finish.")
        case .replaceBlockedDaemon:
            return liveSessions == 0
                ? "Removes its displays, then restarts into \(viewerVersion)."
                : "Ends \(sessions), then restarts into \(viewerVersion)."
        }
    }

    /// Why an operator action was refused, in the person's terms; nil when the daemon's state
    /// does not explain it and its own words should be shown.
    var refusalExplanation: String? {
        switch safety {
        case .blocked, .paused: explanation
        case .ready: nil
        }
    }
}

// MARK: - A refused operator action

/// The last operator action the daemon refused, kept until the person dismisses it or it stops
/// being true.
///
/// A refusal used to live in `note` and `daemonError`. The next successful status poll, two
/// seconds later, cleared one, and any stream restart cleared the other, so "Remove Display"
/// could be confirmed and appear to do nothing at all.
struct ViewerActionFailure: Equatable, Identifiable, Sendable {
    enum Subject: Equatable, Sendable {
        case removeDisplay(UInt32)
        case session(String)
        case other
    }

    enum Remedy: Equatable, Sendable {
        /// Waiting or retrying cannot work; the daemon has to be recovered.
        case recover
        case retry
        case none
    }

    static let maximumDetailLength = 600

    let id: UUID
    let title: String
    /// The reason in one short line (`ViewerErrorText`).
    let detail: String
    /// The daemon's own words, bounded: shown on hover, never in the card.
    let daemonText: String
    let subject: Subject
    let occurredAt: Date

    init(id: UUID = UUID(), title: String, detail: String, daemonText: String? = nil,
         subject: Subject = .other, occurredAt: Date = Date()) {
        self.id = id
        self.title = title
        self.detail = String(detail.prefix(Self.maximumDetailLength))
        self.daemonText = String((daemonText ?? detail).prefix(Self.maximumDetailLength))
        self.subject = subject
        self.occurredAt = occurredAt
    }

    func message(for condition: ViewerDaemonCondition) -> String {
        guard subject.isDisplayChange, let explanation = condition.refusalExplanation else {
            return detail
        }
        return explanation
    }

    func remedy(for condition: ViewerDaemonCondition) -> Remedy {
        guard subject.isDisplayChange else { return .none }
        switch condition.safety {
        case .blocked: return .recover
        case .paused, .ready: return .retry
        }
    }

    /// True once the thing the person asked for has happened some other way, or can no longer
    /// be asked for.
    func isResolved(displayIDs: Set<UInt32>, sessionIDs: Set<String>) -> Bool {
        switch subject {
        case let .removeDisplay(id): !displayIDs.contains(id)
        case let .session(id): !sessionIDs.contains(id)
        case .other: false
        }
    }
}

extension ViewerActionFailure.Subject {
    var isDisplayChange: Bool {
        if case .removeDisplay = self { return true }
        return false
    }
}

// MARK: - Recovery

enum ViewerRecoveryPlan: Equatable, Sendable {
    /// `spaceo daemon restart --operator`: drain, stop, start this build.
    case restartWhenIdle
    /// Stop the blocked daemon, clear an eligible host-health latch, start this build.
    case replaceBlockedDaemon
}

enum ViewerRecoveryOutcome: Equatable, Sendable {
    case recovered(String)
    /// A daemon is back and still refuses display changes.
    case stillBlocked(String)
    /// The daemon would not stop. `canEndProcess` offers the operator's last resort.
    case refused(String, canEndProcess: Bool)
    case failed(String)

    var message: String {
        switch self {
        case let .recovered(text), let .stillBlocked(text), let .refused(text, _),
             let .failed(text):
            text
        }
    }

    var isSuccess: Bool {
        if case .recovered = self { return true }
        return false
    }
}

/// What the recovery sheet shows: the Mac's health right now, the run in progress, its result.
struct ViewerRecoveryState: Equatable, Sendable {
    enum Phase: Equatable, Sendable { case idle, running, finished(ViewerRecoveryOutcome) }

    enum HostHealth: Equatable, Sendable {
        case unknown, sampling
        case settled
        case unsettled(String)
    }

    static let maximumProgressLines = 12

    var phase: Phase = .idle
    var progress: [String] = []
    var hostHealth: HostHealth = .unknown
    /// The daemon instance that was asked to stop and would not, while holding a display.
    /// Remembered across a later attempt that ended nothing (this Mac had not settled), so
    /// the person is not sent back through a refusal they have already seen. It names one
    /// process: a daemon that replaced it has refused nothing and is never offered for ending.
    private(set) var stopRefusedBy: UUID?

    var isRunning: Bool { phase == .running }

    var outcome: ViewerRecoveryOutcome? {
        if case let .finished(outcome) = phase { return outcome }
        return nil
    }

    /// Whether ending `daemon`'s process may be offered at all; `ViewerEndProcessPolicy` then
    /// decides whether it may be confirmed right now. False for any daemon other than the
    /// one that refused.
    func canEndProcess(daemon: UUID?) -> Bool {
        guard let stopRefusedBy, stopRefusedBy == daemon, !isRunning else { return false }
        switch outcome {
        case .refused, .failed: return true
        case .recovered, .stillBlocked, nil: return false
        }
    }

    /// Record how a run against `daemon` ended.
    mutating func finish(_ outcome: ViewerRecoveryOutcome, daemon: UUID?) {
        switch outcome {
        case .refused(_, canEndProcess: true): stopRefusedBy = daemon
        case .recovered, .stillBlocked: stopRefusedBy = nil
        case .refused, .failed: break
        }
        phase = .finished(outcome)
    }

    mutating func append(_ line: String) {
        progress.append(String(line.prefix(200)))
        if progress.count > Self.maximumProgressLines {
            progress.removeFirst(progress.count - Self.maximumProgressLines)
        }
    }
}

/// Why ending the daemon's process is not offered right now. Empty means it may be confirmed.
///
/// Ending a display owner makes macOS remove its virtual displays. `docs/DISPLAY_SAFETY.md`
/// makes that an operator decision and never an automatic one, so the Viewer offers it only
/// after the daemon refused to stop, only for a process it can identify exactly, and only
/// while a fresh sample says this Mac has settled.
enum ViewerEndProcessPolicy {
    static func blockers(
        condition: ViewerDaemonCondition,
        hostHealth: ViewerRecoveryState.HostHealth,
        refusedToStop: Bool
    ) -> [String] {
        var blockers: [String] = []
        if !refusedToStop {
            blockers.append("Try a restart first.")
        }
        if condition.pid == nil {
            blockers.append("SpaceO's process is unknown.")
        }
        switch hostHealth {
        case .settled: break
        case .unknown, .sampling:
            blockers.append("Checking this Mac…")
        case let .unsettled(reason):
            blockers.append("This Mac is busy (\(reason)). Close some apps, then check again.")
        }
        return blockers
    }

    /// What the confirmation says will happen, including what cannot be undone.
    static func confirmationMessage(condition: ViewerDaemonCondition) -> String {
        let displays = condition.virtualDisplays == 1
            ? "its virtual display" : "its \(condition.virtualDisplays) virtual displays"
        var message = "macOS removes \(displays) and may briefly rearrange your windows."
        if condition.liveSessions > 0 {
            let sessions = condition.liveSessions == 1
                ? "1 session's windows" : "Windows from \(condition.liveSessions) sessions"
            message += " \(sessions) move to your desktop."
        }
        return message
    }
}

struct ViewerHelperResult: Equatable, Sendable {
    var exitStatus: Int32
    var output: String

    var succeeded: Bool { exitStatus == 0 }

    /// The last thing the helper said, preferring the `error`/`message` of its final JSON line.
    var summary: String {
        let lines = output.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        for line in lines.reversed() {
            guard line.hasPrefix("{"), let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            if let text = (object["error"] ?? object["message"]) as? String, !text.isEmpty {
                return String(text.prefix(ViewerActionFailure.maximumDetailLength))
            }
        }
        let last = lines.last.map { $0.hasPrefix("error: ") ? String($0.dropFirst(7)) : $0 }
        return String((last ?? "").prefix(ViewerActionFailure.maximumDetailLength))
    }
}

/// Everything a recovery touches outside the Viewer. Tests supply recordings; nothing here is
/// reached by a safe test.
struct ViewerRecoveryEnvironment: Sendable {
    /// Run the bundled `spaceo` helper to completion.
    var runHelper: @Sendable ([String]) -> ViewerHelperResult
    /// One independent read-only health interval (about five seconds).
    var sampleHostHealth: @Sendable () -> DisplayHostHealthReport
    /// The exact process behind `pid`, or nil unless it is a SpaceO process we can name
    /// precisely whose kernel start time matches when the daemon says it started.
    var daemonProcess: @Sendable (pid_t, Date?) -> ProcessIdentity?
    var isAlive: @Sendable (ProcessIdentity) -> Bool
    var signal: @Sendable (ProcessIdentity, Int32) -> Bool
    var spaceODisplaysOnline: @Sendable () -> Int
    /// The daemon answering now, or nil when none answers.
    var daemonStatus: @Sendable () -> DaemonRuntimeInfo?
    /// The persisted display-safety journal, read without taking its lease. A daemon that
    /// has just started reports no safety state until it first reads this file.
    var journalSafety: @Sendable () -> DisplaySafetyStatus
    var sleep: @Sendable (TimeInterval) -> Void
}

/// The steps themselves, off the main actor. Every wait is bounded and every step that fails
/// reports the helper's or the daemon's reason, shortened to a line.
struct ViewerDaemonRecovery: Sendable {
    static let terminationGrace: TimeInterval = 10
    /// How far the daemon's reported start may sit from the kernel's before the pid is treated
    /// as someone else's.
    static let startTimeTolerance: TimeInterval = 120
    static let displayRemovalWait: TimeInterval = 10
    static let pollInterval: TimeInterval = 0.25
    static let journalReadAttempts = 4
    /// A drain waits for agents to finish; fifteen minutes matches `spaceo daemon restart`.
    static let restartTimeoutSeconds = 900

    let environment: ViewerRecoveryEnvironment
    let progress: @Sendable (String) -> Void

    func restart(_ condition: ViewerDaemonCondition) -> ViewerRecoveryOutcome {
        switch condition.plan {
        case .restartWhenIdle:
            progress(condition.liveSessions == 0
                ? "Restarting…" : "Waiting for sessions to finish…")
            return startThisBuild(condition, waitingForSessions: true)
        case .replaceBlockedDaemon:
            progress("Stopping SpaceO…")
            let stop = environment.runHelper(["daemon", "stop", "--operator", "--json"])
            guard stop.succeeded else {
                // Ending the process is the remedy for one case only: an owner that cannot
                // retire the displays it still holds.
                return .refused(
                    "SpaceO wouldn't stop: \(ViewerErrorText.clause(stop.summary))",
                    canEndProcess: condition.pid != nil && condition.virtualDisplays > 0)
            }
            return clearAndStart(condition)
        }
    }

    /// The operator's confirmed last resort. Re-checks everything the confirmation relied on.
    func endProcess(_ condition: ViewerDaemonCondition) -> ViewerRecoveryOutcome {
        guard let pid = condition.pid,
              let process = environment.daemonProcess(pid, condition.startedAt) else {
            return .failed("Couldn't identify SpaceO's process. Nothing was ended.")
        }
        progress("Checking this Mac…")
        let health = environment.sampleHostHealth()
        guard health.state == .ready else {
            return .failed("This Mac is busy (\(Self.describe(health))). Nothing was ended.")
        }
        guard environment.isAlive(process) else {
            progress("SpaceO had already exited.")
            return clearAndStart(condition)
        }
        progress("Ending SpaceO (pid \(process.pid))…")
        _ = environment.signal(process, SIGTERM)
        if !waitForExit(process) {
            // An older daemon turns SIGTERM into the same stop it just refused.
            _ = environment.signal(process, SIGKILL)
            guard waitForExit(process) else {
                return .failed("SpaceO (pid \(process.pid)) didn't exit. Nothing else changed.")
            }
        }
        progress("Removing displays…")
        var waited: TimeInterval = 0
        while environment.spaceODisplaysOnline() > 0, waited < Self.displayRemovalWait {
            environment.sleep(Self.pollInterval)
            waited += Self.pollInterval
        }
        return clearAndStart(condition)
    }

    private func waitForExit(_ process: ProcessIdentity) -> Bool {
        var waited: TimeInterval = 0
        while environment.isAlive(process) {
            guard waited < Self.terminationGrace else { return false }
            environment.sleep(Self.pollInterval)
            waited += Self.pollInterval
        }
        return true
    }

    private func clearAndStart(_ condition: ViewerDaemonCondition) -> ViewerRecoveryOutcome {
        var uncleared: String?
        if condition.safety.isHostHealthLatch {
            if condition.supervisedByLaunchd {
                // launchd restarts the daemon at once and it takes the journal lock again.
                uncleared = "launchd restarted SpaceO first"
            } else {
                progress("Clearing the block…")
                let clear = environment.runHelper(
                    ["safety", "clear-host-health", "--operator", "--json"])
                if !clear.succeeded { uncleared = ViewerErrorText.clause(clear.summary) }
            }
        }
        progress("Starting SpaceO…")
        let outcome = startThisBuild(condition, waitingForSessions: false)
        guard case .stillBlocked = outcome, let uncleared, !uncleared.isEmpty else {
            return outcome
        }
        return .stillBlocked(outcome.message + " Couldn't clear it: \(uncleared)")
    }

    private func startThisBuild(_ condition: ViewerDaemonCondition,
                                waitingForSessions: Bool) -> ViewerRecoveryOutcome {
        var arguments = ["daemon", "restart", "--operator", "--json"]
        if waitingForSessions {
            arguments += ["--timeout", String(Self.restartTimeoutSeconds)]
        }
        let restart = environment.runHelper(arguments)
        guard restart.succeeded else {
            return .refused(
                "SpaceO didn't restart: \(ViewerErrorText.clause(restart.summary))",
                canEndProcess: false)
        }
        guard var running = environment.daemonStatus() else {
            return .failed("SpaceO started but isn't answering yet.")
        }
        var safety = ViewerDisplaySafety.evaluate(running)
        if !safety.isBlocked, running.displaySafety == nil {
            // A daemon that has just started has not read the journal and reports nothing,
            // which is not the same as ready: a latch nobody cleared is still on disk and
            // refuses the next display. Until the daemon has read the file, the file decides.
            let journal = readJournal(mustBeKnown: condition.safety.isBlocked)
            if journal.state != .ready, let again = environment.daemonStatus(),
               again.displaySafety != nil {
                // It read the journal meanwhile, and owns it from here: a pending marker
                // is then its own work in flight, not an interruption.
                running = again
                safety = ViewerDisplaySafety.evaluate(again)
            } else if journal.state == .blocked {
                safety = .blocked(reason: String(
                    (journal.reason ?? "").prefix(ViewerDisplaySafety.maximumReasonLength)))
            } else if journal.state == .unknown, condition.safety.isBlocked {
                return .stillBlocked("SpaceO \(running.version) is running, but the block "
                    + "wasn't confirmed cleared.")
            }
        }
        if safety.isBlocked {
            return .stillBlocked("SpaceO \(running.version) still blocks display changes"
                + (safety.shortReason.map { " (\($0))." } ?? "."))
        }
        // launchd restarts the spaceo it was installed with, which can be an older one.
        guard running.version == condition.viewerVersion else {
            return .failed("SpaceO restarted as \(running.version), not "
                + "\(condition.viewerVersion)."
                + (running.supervisedByLaunchd == true
                    ? " Update the spaceo that launchd starts." : ""))
        }
        return .recovered("SpaceO \(running.version) is running.")
    }

    /// A concurrent journal write reads as unknown; ask again briefly before believing it.
    private func readJournal(mustBeKnown: Bool) -> DisplaySafetyStatus {
        var status = environment.journalSafety()
        var attempts = 1
        while mustBeKnown, status.state == .unknown, attempts < Self.journalReadAttempts {
            environment.sleep(Self.pollInterval)
            status = environment.journalSafety()
            attempts += 1
        }
        return status
    }

    static func describe(_ health: DisplayHostHealthReport) -> String {
        let reasons = health.reasons.prefix(4).joined(separator: ", ")
        return reasons.isEmpty ? health.state.rawValue : String(reasons.prefix(120))
    }

    static func hostHealth(_ report: DisplayHostHealthReport) -> ViewerRecoveryState.HostHealth {
        report.state == .ready ? .settled : .unsettled(describe(report))
    }
}
