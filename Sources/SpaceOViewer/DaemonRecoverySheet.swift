import SpaceOKit
import SwiftUI

/// Explains why the SpaceO service needs recovering, shows what is true right now, and runs the
/// recovery. The ordinary restart is one button. Ending the service's process is offered only
/// after it refused to stop, and asks again before doing it.
struct DaemonRecoverySheet: View {
    @Environment(ViewerModel.self) private var model
    @State private var confirmsEndProcess = false

    var body: some View {
        let condition = model.daemonCondition
        let recovery = model.recovery
        VStack(alignment: .leading, spacing: 18) {
            header(condition)
            facts(condition, recovery)
            status(condition, recovery)
            buttons(condition, recovery)
        }
        .padding(24)
        .frame(width: 540)
        .confirmationDialog(
            "End the SpaceO service?", isPresented: $confirmsEndProcess, titleVisibility: .visible
        ) {
            Button("End Service", role: .destructive) { model.endDaemonProcess() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ViewerEndProcessPolicy.confirmationMessage(condition: condition))
        }
    }

    private func header(_ condition: ViewerDaemonCondition) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: condition.safety.isBlocked
                  ? "exclamationmark.shield.fill" : "arrow.triangle.2.circlepath")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background((condition.safety.isBlocked ? Color.orange : Color.blue).gradient,
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(condition.title).font(.title2.weight(.semibold))
                Text(condition.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func facts(_ condition: ViewerDaemonCondition,
                       _ recovery: ViewerRecoveryState) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            fact("Running service",
                 condition.runningVersion.map {
                     condition.isOutdated
                         ? "Version \($0) · this Viewer is \(condition.viewerVersion)"
                         : "Version \($0)"
                 } ?? "Unknown version",
                 ok: !condition.isOutdated)
            if let reason = condition.safety.daemonReason {
                fact("Reported by SpaceO", reason, ok: false)
            }
            fact("Sessions",
                 condition.liveSessions == 0 ? "None running"
                     : "\(condition.liveSessions) running",
                 ok: condition.liveSessions == 0)
            fact("Virtual displays",
                 condition.virtualDisplays == 0 ? "None attached"
                     : "\(condition.virtualDisplays) attached",
                 ok: nil)
            switch recovery.hostHealth {
            case .unknown, .sampling:
                fact("This Mac right now", "Checking…", ok: nil, busy: true)
            case .settled:
                fact("This Mac right now", "Settled", ok: true)
            case let .unsettled(reason):
                fact("This Mac right now", "Not settled (\(reason))", ok: false)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func status(_ condition: ViewerDaemonCondition,
                        _ recovery: ViewerRecoveryState) -> some View {
        switch recovery.phase {
        case .idle:
            Text(condition.needsRecovery ? condition.planSummary
                 : "Nothing needs recovering right now.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        case .running:
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(recovery.progress.enumerated()), id: \.offset) { index, line in
                    HStack(spacing: 8) {
                        if index == recovery.progress.count - 1 {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "checkmark").foregroundStyle(.secondary)
                        }
                        Text(line).font(.callout)
                    }
                }
                if recovery.progress.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Starting…").font(.callout)
                    }
                }
                Text("You can close this window; SpaceO keeps going.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case let .finished(outcome):
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(outcome.message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } icon: {
                    Image(systemName: outcome.isSuccess
                          ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(outcome.isSuccess ? .green : .orange)
                }
                if recovery.canEndProcess {
                    endProcessExplanation
                } else if case .stillBlocked = outcome {
                    manualRecovery
                }
            }
        }
    }

    /// The last resort, said plainly before the button that does it.
    private var endProcessExplanation: some View {
        let blockers = model.endProcessBlockers
        return VStack(alignment: .leading, spacing: 6) {
            Text("SpaceO cannot remove its own virtual display while it is stopped, so it cannot "
                 + "shut down cleanly. Ending the service makes macOS remove the display "
                 + "instead. That is safe only while this Mac is settled.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(blockers, id: \.self) { blocker in
                Label(blocker, systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var manualRecovery: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Once this Mac has settled, quit your agents' SpaceO connections and run:")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text(Self.clearCommand)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(nsColor: .textBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 5))
                CopyButton(text: Self.clearCommand)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
            }
        }
    }

    static let clearCommand = "spaceo safety clear-host-health --operator"

    private func buttons(_ condition: ViewerDaemonCondition,
                         _ recovery: ViewerRecoveryState) -> some View {
        HStack(spacing: 8) {
            if !recovery.isRunning, recovery.hostHealth != .sampling,
               recovery.hostHealth != .settled {
                Button("Check Again") { model.sampleRecoveryHostHealth() }
            }
            Spacer()
            Button(recovery.outcome?.isSuccess == true ? "Done" : "Close") {
                model.dismissRecovery()
            }
            .keyboardShortcut(recovery.outcome?.isSuccess == true ? .defaultAction : .cancelAction)
            if recovery.canEndProcess {
                Button("End Service…", role: .destructive) { confirmsEndProcess = true }
                    .disabled(!model.endProcessBlockers.isEmpty)
            } else if recovery.outcome?.isSuccess != true, condition.needsRecovery {
                Button(recovery.outcome == nil ? "Restart SpaceO" : "Try Again") {
                    model.runRecovery()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(recovery.isRunning)
            }
        }
    }

    private func fact(_ label: String, _ value: String, ok: Bool?,
                      busy: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: ok == nil ? "circle.fill"
                          : ok == true ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(ok == nil ? AnyShapeStyle(.tertiary)
                                         : ok == true ? AnyShapeStyle(.green)
                                         : AnyShapeStyle(.orange))
                        .font(ok == nil ? .system(size: 6) : .body)
                }
            }
            .frame(width: 18)
            .accessibilityHidden(true)
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 130, alignment: .leading)
            Text(value)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }
}
