import SpaceOKit
import SwiftUI

enum ViewerStyle {
    static let cornerRadius: CGFloat = 13

    static let paper = Color(nsColor: .controlBackgroundColor)
    static let canvasBackdrop = Color(nsColor: .windowBackgroundColor)
    static let accent = Color.accentColor
    static let active = Color.green
    static let destructive = Color.red
    static let attention = Color.orange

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
        case .idle: .secondary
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

/// Glass is reserved for controls. Keep the screen itself on its existing rendering path.
extension View {
    func viewerGlass<S: InsettableShape>(in shape: S, tint: Color? = nil,
                                         interactive: Bool = false) -> some View {
        modifier(ViewerGlass(shape: shape, tint: tint, interactive: interactive))
    }

    /// Separate the material from text, input and scrolling in larger controls.
    func viewerGlassBackground<S: InsettableShape>(in shape: S) -> some View {
        background {
            Color.clear.viewerGlass(in: shape).allowsHitTesting(false)
        }
    }

    @ViewBuilder
    func viewerGlassGroup() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 6) { self }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private struct ViewerGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(tint ?? ViewerStyle.paper, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.18)).allowsHitTesting(false))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
            } else {
                content.background(frosted)
            }
            #else
            content.background(frosted)
            #endif
        }
    }

    private var frosted: some View {
        let rim = scheme == .dark ? 0.38 : 0.92
        return shape.fill(.thinMaterial)
            .opacity(0.56)
            .overlay {
                if let tint { shape.fill(tint.gradient) }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(rim), .white.opacity(0.07),
                                            .white.opacity(rim * 0.7)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            .allowsHitTesting(false)
    }
}

/// Static colour for the window. The backdrop never samples the remote desktop.
struct WorkspaceBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            ViewerStyle.canvasBackdrop
            if !reduceTransparency {
                LinearGradient(colors: [.cyan.opacity(0.22), .clear, .indigo.opacity(0.26)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.blue.opacity(scheme == .dark ? 0.30 : 0.23), .clear],
                               center: UnitPoint(x: 0.88, y: -0.1), startRadius: 0, endRadius: 480)
                RadialGradient(colors: [.mint.opacity(0.32), .clear],
                               center: UnitPoint(x: 0.12, y: 1), startRadius: 0, endRadius: 440)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
