import AppKit
import CoreMedia
import CoreVideo
import Foundation
import SpaceOKit

/// Deterministic screens for looking at the Viewer: `SpaceO Viewer --background --preview <name>`.
///
/// A preview talks to no daemon and captures no display. Sessions, displays and permissions come
/// from fixtures; the canvas shows a drawn stand-in for an agent's screen; Control is never
/// taken (the `control` scenario draws its chrome only). `scripts/viewer-snapshots.sh` launches
/// every scenario inside a SpaceO session and saves a screenshot of each, so a change to the
/// Viewer can be checked screen by screen without touching the real desktop or real sessions.
enum ViewerPreviewScenario: String, CaseIterable, Sendable {
    case welcome
    case onboardingAccess = "onboarding-access"
    case onboardingAgents = "onboarding-agents"
    case onboardingDone = "onboarding-done"
    case session
    case needsYou = "needs-you"
    case control
    case wholeDisplay = "whole-display"
    case activity
    case noPermission = "no-permission"
    case permissionGuide = "permission-guide"
    case offline
    case removeDisplay = "remove-display"
    case removalRefused = "removal-refused"
    case daemonStopped = "daemon-stopped"
    case recovery
    case recoveryRefused = "recovery-refused"
    case miniMonitor = "mini-monitor"
    case settingsGeneral = "settings-general"
    case settingsAgents = "settings-agents"
    case settingsPermissions = "settings-permissions"
    case settingsService = "settings-service"
    case settingsDisplays = "settings-displays"
    case settingsNotifications = "settings-notifications"

    static let current: ViewerPreviewScenario? = {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--preview"), index + 1 < arguments.count
        else { return nil }
        return ViewerPreviewScenario(rawValue: arguments[index + 1])
    }()

    var hasSessions: Bool {
        switch self {
        case .welcome, .onboardingAccess, .onboardingAgents, .onboardingDone, .offline: false
        case .daemonStopped, .recovery, .recoveryRefused: false
        default: true
        }
    }

    /// The fixture daemon is an older version that has stopped changing displays.
    var daemonIsStopped: Bool {
        switch self {
        case .removalRefused, .daemonStopped, .recovery, .recoveryRefused: true
        default: false
        }
    }

    var permissions: PermissionState {
        switch self {
        case .noPermission, .permissionGuide: PermissionState(screenRecording: false, accessibility: false)
        case .onboardingAccess: PermissionState(screenRecording: true, accessibility: false)
        default: PermissionState(screenRecording: true, accessibility: true)
        }
    }

    var onboardingPage: FirstSessionWalkthrough.Page {
        switch self {
        case .onboardingAccess: .access
        case .onboardingAgents: .agents
        case .onboardingDone: .tryIt
        default: .welcome
        }
    }
}

@MainActor
enum ViewerPreview {
    nonisolated static let exclusiveDisplay: CGDirectDisplayID = 70_001
    nonisolated static let sharedDisplay: CGDirectDisplayID = 70_002

    static var displays: [DisplayEntry] {
        [DisplayEntry(id: exclusiveDisplay, bounds: CGRect(x: 4_000, y: 0, width: 1_920, height: 1_080),
                      isSpaceO: true, isActive: true, name: "Stage A"),
         DisplayEntry(id: sharedDisplay, bounds: CGRect(x: 6_000, y: 0, width: 1_920, height: 1_080),
                      isSpaceO: true, isActive: true, name: "Stage B")]
    }

    /// What a real stopped daemon throws, so the snapshot shows the words a person gets. A
    /// made-up short error here once hid a paragraph of terminal advice in the real window.
    nonisolated static let offlineError = Transport.TransportError.notRunning("/tmp/spaceo-501.sock")

    static func makeModel(_ scenario: ViewerPreviewScenario) -> ViewerModel {
        let offline = scenario == .offline
        let sessionsVisible = scenario.hasSessions
        let permissions = scenario.permissions
        let stopped = scenario.daemonIsStopped
        let model = ViewerModel(
            streamEngine: PreviewStreamEngine(),
            discoveryProvider: { (offline ? [] : displays, permissions) },
            daemonTransport: { request in
                if offline { throw offlineError }
                return response(to: request, sessions: sessionsVisible ? sessions(now: Date()) : [],
                                stopped: stopped)
            },
            permissionPrompt: { _ in },
            accessibilityAnnouncement: { _ in })
        let connections = model.agentConnections
        connections.pinnedStates = [
            .claudeCode: .connected(path: ViewerAgentConnections.spaceoPath, current: true),
            .codex: .notConnected,
            .cursor: .notConnected,
            .claudeDesktop: .notInstalled,
        ]
        return model
    }

    /// Scenario state that needs a first poll to have landed.
    static func stage(_ scenario: ViewerPreviewScenario, on model: ViewerModel) {
        switch scenario {
        case .session:
            model.selectSession("lisbon")
            model.inspectorVisible = true
        case .needsYou:
            model.selectSession("invoice")
            model.inspectorVisible = true
        case .control:
            model.selectSession("lisbon")
            model.previewControlChrome = true
            model.keyDestination = ViewerKeyDestination(
                pid: 4_242, windowID: 9, appName: "Safari", windowTitle: "Flights to Lisbon",
                isSessionApp: true)
        case .wholeDisplay:
            model.selectDisplay(sharedDisplay)
        case .activity:
            model.selectSession("notes")
            model.inspectorVisible = true
            model.inspectorSection = .events
            for (title, detail) in [("Agent action", "click · confirmed · Button — Save"),
                                    ("Agent action", "type · confirmed · Text — Release notes"),
                                    ("Session started", "")] {
                model.appendEvent(severity: .info, title: title, detail: detail,
                                  sessionID: "notes", isAgentAction: title == "Agent action")
            }
        case .noPermission:
            model.selectSession("lisbon")
        case .permissionGuide:
            model.selectSession("lisbon")
            model.permissionGuide = .screenRecording
        case .offline:
            let start = Date().addingTimeInterval(-10)
            model.applyControlPlaneFailure(
                offlineError, now: start)
            model.applyControlPlaneFailure(
                offlineError, now: Date())
        case .removeDisplay:
            model.selectDisplay(sharedDisplay)
            model.request(.removeDisplay(sharedDisplay))
        case .removalRefused:
            model.selectDisplay(sharedDisplay)
            model.recordControlPlaneActionFailure(
                "Couldn't remove Virtual Display 2",
                error: SpaceOError.badRequest(stoppedReason),
                subject: .removeDisplay(sharedDisplay))
        case .daemonStopped:
            model.showSettings(.displays)
        case .recovery:
            model.presentRecovery()
        case .recoveryRefused:
            model.presentRecovery()
            model.recovery.finish(.refused(
                "SpaceO wouldn't stop: " + ViewerDisplaySafety.concise(stoppedReason),
                canEndProcess: true), daemon: daemonInstance)
        case .miniMonitor:
            model.selectSession("lisbon")
            MiniMonitorController.shared.setVisible(true, model: model)
        case .settingsGeneral: model.showSettings(.general)
        case .settingsAgents: model.showSettings(.agents)
        case .settingsPermissions: model.showSettings(.permissions)
        case .settingsService: model.showSettings(.spaceo)
        case .settingsDisplays: model.showSettings(.displays)
        case .settingsNotifications: model.showSettings(.notifications)
        case .welcome, .onboardingAccess, .onboardingAgents, .onboardingDone:
            break
        }
    }

    // MARK: - Fixture daemon

    nonisolated static let stoppedReason = "display safety circuit is open: host health: "
        + "swap_activity; stop live work and inspect docs/DISPLAY_SAFETY.md before recovery"

    private nonisolated static func response(to request: Request, sessions: [SessionInfo],
                                             stopped: Bool = false) -> Response {
        var response = Response(ok: true)
        switch request.cmd {
        case "session.list":
            response.sessions = sessions
        case "pool":
            response.displays = sessions.isEmpty && stopped
                ? [report(sharedDisplay, x: 6_000, capacity: 1, used: 0)]
                : [report(exclusiveDisplay, x: 4_000, capacity: 1, used: 1),
                   report(sharedDisplay, x: 6_000, capacity: 2, used: 2)]
            response.sessionsPerDisplay = 2
            response.daemon = DaemonRuntimeInfo(
                version: stopped ? "1.0.9" : SpaceOVersion.current,
                executableSHA256: nil, pid: 4_000,
                instanceID: daemonInstance, startedAt: Date().addingTimeInterval(-5_400),
                accessibilityGranted: true, screenRecordingGranted: true,
                canDrive: true, canCapture: true, responsibleProcess: "Terminal",
                displaySafety: stopped
                    ? DisplaySafetyStatus(state: .blocked, reason: stoppedReason) : nil)
        default:
            break
        }
        return response
    }

    private nonisolated static let daemonInstance = UUID()

    private nonisolated static func report(_ id: CGDirectDisplayID, x: Double, capacity: Int,
                               used: Int) -> DisplayPool.DisplayReport {
        let json = """
        {"displayID":\(id),"x":\(x),"y":0,"width":1920,"height":1080,
         "capacity":\(capacity),"used":\(used),"spaces":[]}
        """
        // Fixture literals: a decode failure is a programming error in this file.
        return try! Wire.decoder.decode(DisplayPool.DisplayReport.self, from: Data(json.utf8))
    }

    private nonisolated static func sessions(now: Date) -> [SessionInfo] {
        let stamp = ISO8601DateFormatter().string(from: now)
        let recent = ISO8601DateFormatter().string(from: now.addingTimeInterval(-2))
        return [
            session(id: "lisbon", title: "Book a flight to Lisbon", display: exclusiveDisplay,
                    frame: CGRect(x: 4_000, y: 0, width: 1_920, height: 1_080), tile: 0, capacity: 1,
                    owner: "Claude Code", apps: [("Safari", "com.apple.Safari", 501)],
                    window: "Flights to Lisbon",
                    extra: ",\"lastAgentAction\":\"click\",\"lastAgentActionAt\":\"\(recent)\","
                        + "\"lastAgentActionTarget\":\"Button — Search flights\","
                        + "\"lastAgentActionOutcome\":\"confirmed\","
                        + "\"lastAgentActionX\":4700,\"lastAgentActionY\":420",
                    created: now.addingTimeInterval(-1_900), stamp: stamp),
            session(id: "notes", title: "Draft release notes", display: sharedDisplay,
                    frame: CGRect(x: 6_000, y: 0, width: 960, height: 1_080), tile: 0, capacity: 2,
                    owner: "Codex",
                    apps: [("TextEdit", "com.apple.TextEdit", 502), ("Notes", "com.apple.Notes", 503)],
                    window: "Release notes.rtf", extra: ",\"colorTag\":\"blue\"",
                    created: now.addingTimeInterval(-3_600), stamp: stamp),
            session(id: "invoice", title: "Pay the March invoice", display: sharedDisplay,
                    frame: CGRect(x: 6_960, y: 0, width: 960, height: 1_080), tile: 1, capacity: 2,
                    owner: "Claude Code", apps: [("Safari", "com.apple.Safari", 504)],
                    window: "Acme Billing — Pay",
                    extra: ",\"inputPaused\":true,"
                        + "\"agentPauseReason\":\"Enter the 2FA code sent to your phone\"",
                    created: now.addingTimeInterval(-600), stamp: stamp),
        ]
    }

    private nonisolated static func session(
        id: String, title: String, display: CGDirectDisplayID, frame: CGRect, tile: Int,
        capacity: Int, owner: String, apps: [(String, String, Int32)], window: String,
        extra: String, created: Date, stamp: String
    ) -> SessionInfo {
        let appsJSON = apps.map {
            "{\"pid\":\($0.2),\"name\":\"\($0.0)\",\"bundleID\":\"\($0.1)\",\"startedByUs\":true}"
        }.joined(separator: ",")
        let windowJSON = """
        {"windowID":\(apps[0].2 + 9_000),"pid":\(apps[0].2),"title":"\(window)",
         "x":\(frame.minX + 40),"y":\(frame.minY + 60),"width":\(frame.width - 80),
         "height":\(frame.height - 120),"onStage":true,"spaces":[]}
        """
        let json = """
        {"id":"\(id)","title":"\(title)","displayID":\(display),
         "x":\(frame.minX),"y":\(frame.minY),"width":\(frame.width),"height":\(frame.height),
         "tileIndex":\(tile),"tileCapacity":\(capacity),"exclusiveDisplay":\(capacity == 1),
         "spaces":[],"hasOwnSpace":true,"apps":[\(appsJSON)],"windows":[\(windowJSON)],
         "createdAt":"\(ISO8601DateFormatter().string(from: created))",
         "teardownPending":false,"runtimeAttached":true,"lastActivityAt":"\(stamp)",
         "controllerOwner":{"id":"\(owner.lowercased())","kind":"mcp","label":"\(owner)"}\(extra)}
        """
        return try! Wire.decoder.decode(SessionInfo.self, from: Data(json.utf8))
    }
}

// MARK: - Drawn stand-in for a live stream

/// Delivers a drawn picture of a desktop twice a second, so the canvas, its overlays and the
/// stream-health footer behave as they do live.
final class PreviewStreamEngine: ViewerDisplayStreaming, @unchecked Sendable {
    func start(
        displayID: CGDirectDisplayID,
        pointSize: CGSize,
        sourceRect: CGRect?,
        onFrame: @escaping @Sendable (CMSampleBuffer) -> Void,
        onStopped: @escaping @Sendable (Error?) -> Void
    ) async throws -> any ViewerDisplayStreamSession {
        let session = PreviewStreamSession(displayID: displayID, size: pointSize,
                                           sourceRect: sourceRect, onFrame: onFrame)
        session.begin()
        return session
    }
}

final class PreviewStreamSession: ViewerDisplayStreamSession, @unchecked Sendable {
    private let size: CGSize
    private let displayID: CGDirectDisplayID
    private let queue = DispatchQueue(label: "spaceo.viewer.preview", qos: .utility)
    private let onFrame: @Sendable (CMSampleBuffer) -> Void
    private let timer: DispatchSourceTimer
    private var sample: CMSampleBuffer?

    init(displayID: CGDirectDisplayID, size: CGSize, sourceRect: CGRect?,
         onFrame: @escaping @Sendable (CMSampleBuffer) -> Void) {
        self.displayID = displayID
        self.size = size
        self.onFrame = onFrame
        timer = DispatchSource.makeTimerSource(queue: queue)
        sample = Self.makeSample(displayID: displayID, size: size, crop: sourceRect)
    }

    func begin() {
        timer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self, let sample = self.sample else { return }
            self.onFrame(sample)
        }
        timer.resume()
    }

    func stop() async { timer.cancel() }
    func updateCrop(_ sourceRect: CGRect?) async throws {
        // The preview shares the live stream's crop-only path when switching tiles.
        queue.async { [self] in
            sample = Self.makeSample(displayID: displayID, size: size, crop: sourceRect)
        }
    }

    enum Page: String {
        case flights = "Flights to Lisbon"
        case notes = "Release notes"
        case invoice = "March invoice"

        static func pages(displayID: CGDirectDisplayID, crop: CGRect?) -> [Page] {
            guard displayID == ViewerPreview.sharedDisplay else { return [.flights] }
            guard let crop else { return [.notes, .invoice] }
            return crop.minX > 0 ? [.invoice] : [.notes]
        }
    }

    /// A wallpaper and one mock app window per tile, drawn into an IOSurface-backed buffer the
    /// console can present the same way it presents a captured frame.
    private static func makeSample(displayID: CGDirectDisplayID, size displaySize: CGSize,
                                   crop: CGRect?) -> CMSampleBuffer? {
        let size = crop?.size ?? displaySize
        let width = max(64, Int(size.width)), height = max(64, Int(size.height))
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        // Flip to top-left origin so the drawing reads like screen coordinates.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        drawDesktop(in: CGRect(x: 0, y: 0, width: width, height: height),
                    pages: Page.pages(displayID: displayID, crop: crop))
        NSGraphicsContext.restoreGraphicsState()

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero,
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }

    private static func drawDesktop(in bounds: CGRect, pages: [Page]) {
        // Abstract waves make it easy to see the edge of each preview screen.
        let sky = NSColor(srgbRed: 0.45, green: 0.84, blue: 1, alpha: 1)
        let sea = NSColor(srgbRed: 0.04, green: 0.38, blue: 0.94, alpha: 1)
        let indigo = NSColor(srgbRed: 0.06, green: 0.11, blue: 0.54, alpha: 1)
        NSGradient(colors: [sea, sky, .white])?.draw(in: bounds, angle: -30)
        let width = bounds.width, height = bounds.height
        for index in 0..<4 {
            let rise = CGFloat(index) * height * 0.21
            let wave = NSBezierPath()
            wave.move(to: CGPoint(x: 0, y: height * 0.10 + rise))
            wave.curve(to: CGPoint(x: width, y: rise - height * 0.15),
                       controlPoint1: CGPoint(x: width * 0.3, y: height + rise),
                       controlPoint2: CGPoint(x: width * 0.67, y: rise - height * 0.42))
            wave.line(to: CGPoint(x: width, y: height))
            wave.line(to: CGPoint(x: 0, y: height))
            wave.close()
            NSGradient(colors: index.isMultiple(of: 2) ? [sky, sea, indigo] : [indigo, sea, sky])?
                .draw(in: wave, angle: 28)
        }
        let tileWidth = bounds.width / CGFloat(pages.count)
        for (index, page) in pages.enumerated() {
            let tile = CGRect(x: CGFloat(index) * tileWidth, y: 24, width: tileWidth,
                              height: bounds.height - 24)
            drawWindow(in: tile.insetBy(dx: tile.width * 0.09, dy: tile.height * 0.09), page: page)
        }
    }

    private static func drawWindow(in frame: CGRect, page: Page) {
        let title = page.rawValue
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 30
        shadow.shadowOffset = NSSize(width: 0, height: -8)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
        NSBezierPath(roundedRect: frame, xRadius: 26, yRadius: 26).fill()
        NSGraphicsContext.restoreGraphicsState()

        let bar = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 52)
        NSColor(calibratedWhite: 0.93, alpha: 1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 24, yRadius: 24).fill()
        for (offset, color) in [(20.0, NSColor.systemRed), (40, .systemYellow), (60, .systemGreen)] {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: frame.minX + offset, y: frame.minY + 20,
                                        width: 12, height: 12)).fill()
        }
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.25, alpha: 1)]
        (title as NSString).draw(at: CGPoint(x: frame.minX + 90, y: frame.minY + 16),
                                 withAttributes: titleAttributes)

        func label(_ text: String, x: CGFloat = 62, y: CGFloat, size: CGFloat,
                   color: NSColor = .black, weight: NSFont.Weight = .regular) {
            (text as NSString).draw(at: CGPoint(x: frame.minX + x, y: frame.minY + y),
                                   withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                    .foregroundColor: color])
        }
        let blue = NSColor(srgbRed: 0.02, green: 0.35, blue: 0.82, alpha: 1)
        label(title, y: 120, size: 50, weight: .bold)
        switch page {
        case .flights:
            label("London   →   Lisbon     ·     One way", y: 202, size: 32, color: .darkGray)
            for (index, flight) in ["08:30 – 11:15", "12:15 – 15:00", "18:40 – 21:30"].enumerated() {
                let y = CGFloat(315 + index * 155)
                let row = CGRect(x: frame.minX + 60, y: frame.minY + y, width: frame.width - 120, height: 128)
                NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
                NSBezierPath(roundedRect: row, xRadius: 20, yRadius: 20).fill()
                label(flight, x: 102, y: y + 39, size: 38, weight: .semibold)
                label("Nonstop", x: 640, y: y + 44, size: 32, color: .darkGray)
                label(["£124", "£169", "£143"][index], x: frame.width - 230,
                      y: y + 39, size: 38, color: blue, weight: .semibold)
            }
        case .notes:
            label("What’s new", y: 240, size: 36, color: blue, weight: .semibold)
            label("Find requests for help in one place.", y: 312, size: 31)
            label("Pause an agent or take over its screen.", y: 370, size: 31)
        case .invoice:
            label("Acme Billing", y: 202, size: 32, color: .darkGray)
            label("Confirm it’s you", y: 367, size: 39, weight: .semibold)
            label("Enter the code sent to your phone.", y: 432, size: 30, color: .darkGray)
            for index in 0..<6 {
                let box = CGRect(x: frame.minX + 62 + CGFloat(index * 94), y: frame.minY + 519,
                                 width: 78, height: 94)
                NSColor.lightGray.setStroke()
                let path = NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12)
                path.lineWidth = 3
                path.stroke()
            }
        }
    }
}
