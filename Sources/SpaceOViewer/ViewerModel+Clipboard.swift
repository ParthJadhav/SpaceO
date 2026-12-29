import AppKit
import Foundation
import SpaceOKit

/// SPAO-160. The two "let me help" gestures every VM console has — copy out, drop a file in —
/// plus pasting the person's clipboard into the agent's app while they hold Control. Every one
/// of them is an explicit user action, and every one goes through the daemon's session
/// clipboard broker rather than the agent's apps touching the general pasteboard.
extension ViewerModel {

    struct PendingFileDrop: Identifiable, Equatable {
        let id = UUID()
        let sessionID: String
        let files: [URL]
        let defaultApp: String
    }

    /// The inline "press ⌘V again" prompt. Not a sheet: a sheet becomes the key window, and the
    /// console losing key status ends Control — so the confirmation used to end the very Control
    /// it was confirming a paste for.
    struct PendingPaste: Identifiable, Equatable {
        let id = UUID()
        let sessionID: String
        let sessionTitle: String
        let windowID: CGWindowID
        let pid: pid_t
        let expires: Date

        func matches(_ destination: ViewerKeyDestination?) -> Bool {
            windowID == destination?.windowID && pid == destination?.pid
        }

        var prompt: String {
            "Press ⌘V again to paste into \(sessionTitle)."
        }
    }

    /// How long the second ⌘V may take. Long enough to read the prompt; short enough that a
    /// stray ⌘V much later is a new request rather than a confirmation.
    static let pasteConfirmationLifetime: TimeInterval = 6

    static let maximumDroppedFiles = 16
    static let maximumPasteBytes = 64 * 1_024

    // MARK: - Copy from Session (⇧⌘C)

    /// Read the selected session's clipboard buffer through the daemon and put it on the
    /// person's pasteboard. This is the only place the Viewer writes the general pasteboard on
    /// its own initiative, and only because the person just asked for exactly that.
    func copyFromSession() {
        guard let session = selectedSession else {
            note = InputNote(text: "Select a session to copy from.", isWarning: true)
            return
        }
        var request = Request(cmd: "clipboard.get")
        request.session = session.id
        request.operatorScope = true
        let transport = daemonTransport
        let writer = pasteboardWriter
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let response = try transport(request)
                guard response.ok else {
                    throw SpaceOError.badRequest(response.error ?? "clipboard.get failed")
                }
                let value = response.value ?? ""
                await MainActor.run { [weak self] in
                    guard !value.isEmpty else {
                        self?.note = InputNote(
                            text: "The session clipboard is empty.", isWarning: false)
                        return
                    }
                    writer(value)
                    self?.note = InputNote(
                        text: "Copied.",
                        isWarning: false)
                    self?.appendEvent(
                        severity: .info, title: "Copied from session",
                        detail: "\(value.utf8.count) bytes placed on this Mac's clipboard.",
                        sessionID: session.id)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.recordControlPlaneActionFailure(
                        "Copy from session failed", error: error, sessionID: session.id)
                }
            }
        }
    }

    // MARK: - Drop to open

    /// A file landed on the console. Ask before doing anything: the drop confirms which app
    /// opens it, defaulting to the session's first app, else TextEdit.
    func requestOpenFiles(_ urls: [URL]) {
        let files = Array(urls.filter(\.isFileURL).prefix(Self.maximumDroppedFiles))
        guard !files.isEmpty else { return }
        guard let session = selectedSession, canvasMode == .session else {
            note = InputNote(
                text: "Select a session first.", isWarning: true)
            return
        }
        pendingFileDrop = PendingFileDrop(
            sessionID: session.id,
            files: files,
            defaultApp: session.apps.first?.name ?? "TextEdit")
    }

    func cancelOpenFiles() {
        pendingFileDrop = nil
    }

    /// `run` the app with the files, operator-scoped. The files stay where they are; the daemon
    /// passes their paths to the app.
    func confirmOpenFiles(_ drop: PendingFileDrop, app: String) {
        pendingFileDrop = nil
        let appName = app.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appName.isEmpty else { return }
        var request = Request(cmd: "run")
        request.session = drop.sessionID
        request.app = appName
        request.files = drop.files.map(\.path)
        request.operatorScope = true
        let transport = daemonTransport
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let response = try transport(request)
                guard response.ok else {
                    throw SpaceOError.badRequest(response.error ?? "run failed")
                }
                await MainActor.run { [weak self] in
                    self?.appendEvent(
                        severity: .info, title: "Opened dropped files",
                        detail: "\(appName): " + drop.files.map(\.lastPathComponent).joined(separator: ", "),
                        sessionID: drop.sessionID)
                    self?.refreshControlPlane(afterMutation: true)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.recordControlPlaneActionFailure(
                        "Open failed", error: error, sessionID: drop.sessionID)
                }
            }
        }
    }

    // MARK: - ⌘V while Control is active

    enum PasteContents {
        case empty, tooLarge, text(String)
    }

    func capturePasteContents() -> PasteContents {
        guard let text = pasteboardReader(), !text.isEmpty else { return .empty }
        return text.utf8.count <= Self.maximumPasteBytes ? .text(text) : .tooLarge
    }

    /// Called from the input controller's intercept. Returns true when the chord was taken.
    /// The first paste into each session asks once — inline, on the canvas; a second ⌘V is the
    /// answer — and later pastes go straight through.
    @discardableResult
    func requestBrokeredPaste(now: Date = Date(), contents: PasteContents? = nil) -> Bool {
        guard interactionEnabled else { return false }
        guard let session = selectedSession else {
            pendingPasteConfirmation = nil
            note = InputNote(text: "Paste blocked. Select a session first.", isWarning: true)
            return true
        }
        // Membership may have changed since the click that pinned this window.
        guard let destination = keyDestination,
              destination.windowID != 0, destination.pid > 0,
              session.windowDiscoveryFailure == nil,
              session.apps.contains(where: { $0.pid == destination.pid }),
              session.windows.contains(where: {
                  $0.windowID == destination.windowID && $0.pid == destination.pid && $0.onStage
              }) else {
            pendingPasteConfirmation = nil
            note = InputNote(text: "Paste blocked. Click a window in this session first.", isWarning: true)
            return true
        }
        if !pasteConfirmedSessions.contains(session.id) {
            let expires = now.addingTimeInterval(Self.pasteConfirmationLifetime)
            guard expires > Date() else {
                pendingPasteConfirmation = nil
                note = InputNote(text: "Paste confirmation expired. Press ⌘V again.", isWarning: true)
                return true
            }
            guard let pending = pendingPasteConfirmation, pending.sessionID == session.id,
                  pending.matches(destination), now <= pending.expires else {
                let pending = PendingPaste(
                    sessionID: session.id,
                    sessionTitle: ViewerSessionGrouping.displayTitle(session),
                    windowID: destination.windowID, pid: destination.pid,
                    expires: expires)
                pendingPasteConfirmation = pending
                accessibilityAnnouncement(pending.prompt)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(max(0, expires.timeIntervalSinceNow)))
                    if self?.pendingPasteConfirmation?.id == pending.id {
                        self?.pendingPasteConfirmation = nil
                    }
                }
                return true
            }
            pendingPasteConfirmation = nil
            pasteConfirmedSessions.insert(session.id)
        }
        performBrokeredPaste(contents ?? capturePasteContents(), into: session.id,
                             windowID: destination.windowID, pid: destination.pid)
        return true
    }

    func cancelBrokeredPaste() {
        pendingPasteConfirmation = nil
    }

    /// A prompt the Viewer raised in answer to the person's own chord is on screen.
    var pendingViewerPrompt: Bool {
        pendingPasteConfirmation != nil
    }

    /// Paste the person's text into the app they are driving, and leave nothing behind.
    ///
    /// Require live destination validation before private staging. The session-only restore
    /// clears any unconsumed stage even if the key request failed or the window disappeared.
    private func performBrokeredPaste(
        _ contents: PasteContents, into sessionID: String, windowID: CGWindowID, pid: pid_t
    ) {
        guard let ticket = input.controlTicket else { return }
        let text: String
        switch contents {
        case .text(let value):
            text = value
        case .empty:
            note = InputNote(text: "No text to paste.", isWarning: true)
            return
        case .tooLarge:
            note = InputNote(
                text: "Too large to paste (over \(Self.maximumPasteBytes / 1_024) KB).",
                isWarning: true)
            return
        }
        let title = sessions.first { $0.id == sessionID }
            .map(ViewerSessionGrouping.displayTitle) ?? sessionID
        let transport = daemonTransport
        // Capture text and destination at the shortcut, but wait for the previous
        // restore before reading this session's shared clipboard.
        let previous = lastPasteBySession[sessionID]
        let input = self.input
        lastPasteBySession[sessionID] = Task.detached(priority: .userInitiated) { [weak self] in
            await previous?.value
            guard input.controlTicket == ticket else { return }
            let outcome = Self.brokeredPaste(
                text: text, sessionID: sessionID, windowID: windowID, pid: pid,
                transport: transport, stillInControl: { input.controlTicket == ticket })
            await MainActor.run { [weak self] in
                guard let self else { return }
                switch outcome {
                case .pasted:
                    self.note = InputNote(
                        text: "Pasted into \(title).",
                        isWarning: false)
                case let .failed(error):
                    self.recordControlPlaneActionFailure(
                        "Paste failed", error: error, sessionID: sessionID)
                case let .pastedButNotRestored(error):
                    self.recordControlPlaneActionFailure(
                        "Pasted text may stay in the session clipboard",
                        error: SpaceOError.badRequest(
                            "The agent may be able to read it (\(error.localizedDescription))."),
                        sessionID: sessionID)
                case let .failedAndNotRestored(pasteError, restoreError):
                    self.recordControlPlaneActionFailure(
                        "Paste failed",
                        error: SpaceOError.badRequest(
                            "\(pasteError.localizedDescription). The agent may be able to read the "
                                + "text (\(restoreError.localizedDescription))."),
                        sessionID: sessionID)
                }
            }
        }
    }

    enum BrokeredPasteOutcome {
        case pasted
        case failed(Error)
        case pastedButNotRestored(Error)
        case failedAndNotRestored(paste: Error, restore: Error)
    }

    /// The four-request sequence, off the main actor. See `performBrokeredPaste`.
    nonisolated static func brokeredPaste(
        text: String,
        sessionID: String,
        windowID: CGWindowID,
        pid: pid_t,
        transport: DaemonTransport,
        stillInControl: () -> Bool
    ) -> BrokeredPasteOutcome {
        func send(_ request: Request) throws -> Response {
            // Only the session-only restore may outlive this Control period.
            guard request.window == nil || stillInControl() else {
                throw SpaceOError.badRequest("Paste cancelled because Control ended.")
            }
            let response = try transport(request)
            guard response.ok else {
                throw SpaceOError.badRequest(response.error ?? "\(request.cmd) failed")
            }
            return response
        }
        // Check the live destination before sending text, again at staging and at delivery.
        // Restoration must still work after the window has disappeared.
        var get = Request(cmd: "clipboard.get")
        get.session = sessionID
        get.operatorScope = true
        get.window = windowID
        get.pid = pid
        var stage = get
        stage.cmd = "clipboard.set"
        stage.text = text
        var press = get
        press.cmd = "key"
        press.key = "cmd+v"

        // Without the previous contents there is nothing safe to restore to, so nothing is
        // staged: better no paste than a secret left behind or the agent's clipboard erased.
        let previous: String
        do {
            let response = try send(get)
            // Older daemons accept the request but ignore both destination fields.
            guard response.validatedPasteWindow == windowID, response.validatedPastePID == pid else {
                throw SpaceOError.badRequest("Paste blocked. Update and restart the SpaceO daemon to verify the destination.")
            }
            previous = response.value ?? ""
        } catch {
            return .failed(error)
        }
        // A broker value can fit in the get response but exceed the smaller request limit
        // once the restore includes JSON escaping and the other request fields.
        let restore = clipboardSet(previous)
        do {
            try Transport.validateRequest(restore)
        } catch {
            return .failed(SpaceOError.badRequest(
                "Paste cancelled because the session clipboard cannot be restored safely."))
        }
        do {
            _ = try send(stage)
        } catch {
            // The set did not land; the broker still holds `previous`.
            return .failed(error)
        }
        var pasteError: Error?
        do {
            _ = try send(press)
        } catch {
            pasteError = error
        }
        do {
<<<<<<< HEAD
||||||| 2fb794b
            _ = try send(clipboardSet(previous))
=======
            var restore = Request(cmd: "clipboard.set")
            restore.session = sessionID
            restore.operatorScope = true
            restore.text = previous
>>>>>>> bf124f6f8bc1a976cdf856f81816cc3ca43645bf
            _ = try send(restore)
        } catch {
            if let pasteError { return .failedAndNotRestored(paste: pasteError, restore: error) }
            return .pastedButNotRestored(error)
        }
        if let pasteError { return .failed(pasteError) }
        return .pasted
    }
}

/// The one chord the captured surface keeps for itself besides the local exit.
enum ViewerPastePolicy {
    static let pasteKeyCode: UInt16 = 9   // kVK_ANSI_V

    static func isBrokeredPaste(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let meaningful = modifiers.intersection([.command, .control, .option, .shift])
        return keyCode == pasteKeyCode && meaningful == [.command]
    }
}
