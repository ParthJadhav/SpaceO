import Foundation
import SpaceOKit

/// Errors as the Viewer words them.
///
/// Daemon and transport errors are written for a terminal and for agents: they name the socket
/// path, the command to type and the tool to call next. Under a button that already says what
/// to do, that is a paragraph nobody reads. Every error the Viewer shows goes through here and
/// comes out as one short line; the full text stays in the daemon log.
enum ViewerErrorText {
    static let maximumLength = 90

    static let notRunning = "SpaceO isn't running."
    static let unreachable = "Couldn't reach SpaceO."
    static let busy = "SpaceO is busy. Try again."
    static let unreadable = "SpaceO sent an unreadable reply."
    static let alreadyRunning = "SpaceO is already running."
    static let noReason = "SpaceO gave no reason."

    static func brief(_ error: Error) -> String {
        if let transport = error as? Transport.TransportError {
            switch transport {
            case .notRunning: return notRunning
            case .socketFailed: return unreachable
            case .busy: return busy
            case .malformed: return unreadable
            case .alreadyRunning: return alreadyRunning
            }
        }
        return brief(error.localizedDescription)
    }

    /// The line under a connection state. Nil when it would only repeat the title above it.
    static func connection(_ error: Error) -> String? {
        let text = brief(error)
        return text == notRunning ? nil : text
    }

    /// A whole sentence: capitalised and closed.
    static func brief(_ message: String) -> String {
        let text = clause(message)
        guard let first = text.first, let last = text.last else { return noReason }
        let sentence = first.uppercased() + text.dropFirst()
        return ".?!…".contains(last) ? sentence : sentence + "."
    }

    /// The reason alone, to follow the Viewer's own words ("SpaceO wouldn't stop: …"): the
    /// first line, the first sentence of it, and no more than `maximumLength` characters.
    static func clause(_ message: String) -> String {
        let firstLine = message.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var text = ViewerDisplaySafety.concise(firstLine)
        let lowered = text.lowercased()
        for (phrase, replacement) in known where lowered.contains(phrase) { return replacement }
        if isBareCommandFailure(lowered) { return noReason }
        for stop in [". ", "; "] {
            if let end = text.range(of: stop) { text = String(text[..<end.lowerBound]) }
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .:;,"))
        guard text.count > maximumLength else { return text }
        return text.prefix(maximumLength - 1)
            .trimmingCharacters(in: CharacterSet(charactersIn: " .:;,(")) + "…"
    }

    /// One line for an action tried on several sessions.
    static func summary(of failures: [(session: String, error: Error)]) -> String {
        guard let first = failures.first else { return "" }
        let reason = brief(first.error)
        guard failures.count > 1 else { return "\(first.session): \(reason)" }
        return "\(failures.count) sessions. \(first.session): \(reason)"
    }

    /// Why a session a previous daemon left behind cannot simply be reused.
    static func recoveryBlocker(code: String, message: String) -> String {
        switch code {
        case "interrupted_mutation", "cleanup_only": "Needs cleanup."
        case "restart_grace_not_elapsed": "Waiting after a restart."
        case "imprecise_process_identity": "Can't verify its apps."
        case "launched_process_survived": "An app is still running."
        case "cleanup_complete": "Cleaned up."
        default: brief(message)
        }
    }

    /// Daemon wording the Viewer has its own words for. Matched on the first line, lowercased.
    private static let known: [(String, String)] = [
        ("no spaceo daemon listening", notRunning),
        ("already listening", alreadyRunning),
        ("daemon is draining", "SpaceO is restarting. Try again shortly."),
        ("daemon is shutting down", "SpaceO is shutting down."),
        ("daemon is busy", busy),
        ("socket error", unreachable),
        ("malformed message", unreadable),
        ("accessibility permission is required", "Accessibility access is needed."),
        ("screen recording permission is required", "Screen Recording access is needed."),
        ("command queue deadline expired", "SpaceO didn't answer in time."),
        ("queue budget exhausted", "SpaceO didn't answer in time."),
        ("teardown incomplete; spaceo kept ownership",
         "Cleanup didn't finish. Close open dialogs, then retry."),
        ("unavailable on this host", "Not available on this Mac."),
    ]

    /// "pool.remove failed": the placeholder used when the daemon refuses without a reason.
    private static func isBareCommandFailure(_ lowered: String) -> Bool {
        guard lowered.hasSuffix(" failed") else { return false }
        let command = lowered.dropLast(" failed".count)
        return command.contains(".") && !command.contains(" ")
    }
}
