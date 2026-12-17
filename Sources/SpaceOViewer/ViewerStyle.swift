import SpaceOKit
import SwiftUI

enum ViewerStyle {
    static let cornerRadius: CGFloat = 13

    // A cool, quiet workspace around the live image. Resolve both appearances at draw time.
    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let paper = adaptive(0xffffff, 0x1e2027)
    static let ink = adaptive(0x1a1d2a, 0xf3f4fa)
    static let muted = adaptive(0x5b6071, 0xb2b7c8)
    static let selection = adaptive(0xe3e7ff, 0x303558)
    static let rail = adaptive(0xf2f4fa, 0x191b22)
    static let accent = adaptive(0x4b51cf, 0xacaeff)
    static let action = adaptive(0x4b51cf, 0x585ddc)
    static let active = adaptive(0x08765a, 0x6ddebf)
    static let destructive = adaptive(0xbf3337, 0xff8b85)
    static let attention = adaptive(0x9a4a08, 0xffb575)
    static let hairline = Color.primary.opacity(0.10)

    static let canvasBackdrop = adaptive(0xf8f9fd, 0x14161c)

    static func connectivityColor(_ state: ViewerConnectivityState) -> Color {
        switch state {
        case .connecting: .blue
        case .connected: .green
        case .degraded: .orange
        case .disconnected: .red
        }
    }

    static func severitySymbol(_ severity: ViewerEventSeverity) -> String {
        switch severity {
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "xmark.octagon.fill"
        }
    }

    static func severityColor(_ severity: ViewerEventSeverity) -> Color {
        switch severity {
        case .info: .blue
        case .warning: .orange
        case .critical: .red
        }
    }

    static func value(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    static func empty(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
    }

    /// "Virtual Display 2" for SpaceO displays, by position among them; the system name for a
    /// physical one. The raw id stays in help text and the inspector.
    static func displayTitle(_ display: DisplayEntry, among stages: [DisplayEntry]) -> String {
        guard display.isSpaceO else { return display.name }
        guard let index = stages.firstIndex(where: { $0.id == display.id }) else {
            return "Virtual Display"
        }
        return "Virtual Display \(index + 1)"
    }

    static func resolution(_ width: Double, _ height: Double) -> String {
        "\(Int(width)) × \(Int(height))"
    }
}

extension ViewerSessionStatus.Kind {
    var color: Color {
        switch self {
        case .breach: .red
        case .needsYou: ViewerStyle.attention
        case .youHaveControl: .accentColor
        case .cleaningUp: .gray
        case .abandoned, .paused: .orange
        case .working: ViewerStyle.active
        case .idle: ViewerStyle.muted
        }
    }

    var systemImage: String {
        switch self {
        case .breach: "exclamationmark.shield.fill"
        case .needsYou: "hand.raised.fill"
        case .youHaveControl: "cursorarrow.rays"
        case .cleaningUp: "hourglass"
        case .abandoned: "exclamationmark.triangle.fill"
        case .paused: "pause.circle.fill"
        case .working: "bolt.fill"
        case .idle: "circle.fill"
        }
    }

    /// Whether the state asks something of the person; the sidebar tints the row's detail line.
    var isAlerting: Bool {
        switch self {
        case .breach, .needsYou, .abandoned: true
        default: false
        }
    }
}

extension ViewerModel {
    /// Whether the toolbar may offer Control right now, from the same facts the policy checks.
    var controlAvailable: Bool {
        controlTargetAvailable
            && streamState.isLive
            && permissions.screenRecording
            && permissions.accessibility
    }

    /// Health alerts, each problem once. A stream that failed only because Screen Recording is
    /// missing is the permission problem again, not a second one.
    var issues: [ViewerHealthAlert] {
        healthAlerts.filter { $0.id != "stream" || permissions.screenRecording }
    }

    /// The one status every surface shows for a session.
    func status(of session: SessionInfo, now: Date = Date()) -> ViewerSessionStatus {
        let controlled = interactionEnabled
            && (canvasMode == .session ? selectedSessionID == session.id
                : sessionsOnSelectedDisplay.contains { $0.id == session.id })
        return .of(session, breached: isolationBreaches.contains(session.id),
                   controlled: controlled, now: now)
    }

    /// The heading for whatever the canvas shows; nil when there is nothing to show. In session
    /// scope that means no session: a virtual display kept briefly after its last session ended
    /// is not something to put in front of the person.
    var canvasTitle: String? {
        switch canvasMode {
        case .session:
            return selectedSession.map(ViewerSessionGrouping.displayTitle)
        case .display:
            return selected.map { ViewerStyle.displayTitle($0, among: stages) }
        }
    }
}
