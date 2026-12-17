import SpaceOKit
import SwiftUI
import UniformTypeIdentifiers

/// What the sidebar can select. Recovery records are listed but never selectable: there is
/// nothing left of them to show on the canvas.
enum SidebarItem: Hashable {
    case session(String)
    case display(CGDirectDisplayID)
}

/// The left column: every agent session, the virtual displays they run on, and leftovers that
/// need cleaning up. A real `List` selection, so arrow keys, type-select and the system
/// highlight all behave like every other Mac sidebar.
struct SidebarView: View {
    @Environment(ViewerModel.self) private var model
    /// Group keys the person folded up. Per window, not persisted: a fresh launch shows all.
    @State private var collapsedGroups: Set<String> = []
    @State private var displaysExpanded = false
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let pane = model.settingsPane {
                SettingsSidebar(pane: pane)
            } else {
                header
                sessionsList
                footer
            }
        }
        .background(ViewerStyle.rail)
        .navigationSplitViewColumnWidth(min: 238, ideal: 282, max: 380)
    }

    private var header: some View {
        @Bindable var model = model
        return VStack(spacing: 16) {
            HStack(spacing: 9) {
                SpaceOBrandMark().frame(width: 36, height: 36)
                Text("SpaceO").font(.system(size: 21, weight: .bold, design: .rounded))
                Spacer()
                Menu { NewSessionMenuItems() } label: {
                    Label("New", systemImage: "plus").font(.body.weight(.semibold))
                        .padding(.horizontal, 10).frame(height: 29)
                        .background(ViewerStyle.paper, in: Capsule())
                        .overlay(Capsule().strokeBorder(ViewerStyle.hairline))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.connectivity != .connected)
                .accessibilityLabel("New Session")
                .help("New Session (⇧⌘N)")
            }
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a session", text: $model.searchText)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onExitCommand { model.searchText = ""; searching = false }
                if !model.searchText.isEmpty {
                    Button { model.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(ViewerStyle.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(searching ? ViewerStyle.accent : ViewerStyle.hairline))
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var sessionsList: some View {
        let sessions = model.filteredSessions
        let sections = ViewerSessionGrouping.Sections(sessions)
        let groups = sections.groups
        let now = Date()

        List(selection: selection) {
            if !sections.waiting.isEmpty {
                Section {
                    ForEach(sections.waiting, id: \.id) { sessionRow($0, now: now) }
                } header: {
                    Label("Needs you (\(sections.waiting.count))", systemImage: "hand.raised.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ViewerStyle.attention)
                }
            }
            if sessions.isEmpty {
                emptyRow
            } else if groups.count == 1, let group = groups.first {
                Section {
                    ForEach(group.sessions, id: \.id) { sessionRow($0, now: now) }
                } header: {
                    sectionHeader(group.key == ViewerSessionGrouping.unassignedKey
                                  ? "Sessions" : group.label, count: group.sessions.count)
                }
            } else {
                ForEach(groups, id: \.key) { group in
                    Section(isExpanded: expansion(for: group.key)) {
                        ForEach(group.sessions, id: \.id) { sessionRow($0, now: now) }
                    } header: {
                        sectionHeader(group.label, count: group.sessions.count)
                    }
                }
            }

            if !model.stages.isEmpty {
                Section(isExpanded: $displaysExpanded) {
                    ForEach(model.stages) { displayRow($0) }
                } header: {
                    sectionHeader("Virtual Displays", count: model.stages.count)
                }
            }

            if !model.detachedSessions.isEmpty {
                Section {
                    ForEach(model.detachedSessions, id: \.id) { recoveryRow($0) }
                } header: {
                    sectionHeader("Needs Cleanup", count: model.detachedSessions.count)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .foregroundStyle(ViewerStyle.ink)
        .onChange(of: model.canvasMode, initial: true) { _, mode in
            if mode == .display { displaysExpanded = true }
        }
        .onChange(of: model.selectedSessionID) { _, id in
            // A keyboard shortcut or notification can select a session outside the search.
            if let id, !model.searchText.isEmpty,
               !model.filteredSessions.contains(where: { $0.id == id }) {
                model.searchText = ""
            }
        }
    }

    // MARK: - Selection

    private var selection: Binding<SidebarItem?> {
        Binding(
            get: {
                if model.canvasMode == .session {
                    return model.selectedSessionID.map(SidebarItem.session)
                }
                return model.selectedID.map(SidebarItem.display)
            },
            set: { item in
                model.closeSettings()
                switch item {
                case let .session(id)?: model.selectSession(id)
                case let .display(id)?: model.selectDisplay(id)
                // Clicking empty space would clear the selection; the canvas always shows
                // something while there is something to show, so that is ignored.
                case nil: break
                }
            })
    }

    private func expansion(for key: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedGroups.contains(key) },
            set: { expanded in
                if expanded { collapsedGroups.remove(key) } else { collapsedGroups.insert(key) }
            })
    }

    // MARK: - Rows

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text("\(count)")
                .monospacedDigit()
                .foregroundStyle(ViewerStyle.muted)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(ViewerStyle.hairline, in: Capsule())
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .foregroundStyle(ViewerStyle.muted)
        .accessibilityLabel("\(title), \(count)")
    }

    @ViewBuilder
    private var emptyRow: some View {
        if model.searchText.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("No sessions yet")
                    .font(.callout.weight(.medium))
                Text("They appear here when an agent starts one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            .selectionDisabled()
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text("No matches")
                    .font(.callout.weight(.medium))
                Text("Search looks at titles, owners, apps and window titles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
            .selectionDisabled()
        }
    }

    private func sessionRow(_ session: SessionInfo, now: Date) -> some View {
        let status = model.status(of: session, now: now)
        let title = ViewerSessionGrouping.displayTitle(session)
        let selected = model.canvasMode == .session && model.selectedSessionID == session.id
        return HStack(spacing: 11) {
            AppIconView(app: session.apps.first, size: 34)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let tag = ViewerSessionColorTag(wire: session.colorTag) {
                        Circle().fill(tag.color).frame(width: 8, height: 8)
                            .drawingGroup()
                            .help(tag.title)
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: status.kind.systemImage)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(status.kind.color)
                    Text(status.kind == .needsYou
                         ? ViewerSessionGrouping.groupLabel(session).label : status.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(status.kind.isAlerting ? status.kind.color : ViewerStyle.muted)
                    if !session.apps.isEmpty {
                        Text("· " + ViewerSessionStatus.appsSummary(session))
                            .foregroundStyle(ViewerStyle.muted)
                            .font(.system(size: 12))
                            .truncationMode(.tail)
                    }
                }
                .lineLimit(1)
                if status.kind.isAlerting {
                    Text(status.detail)
                        .font(.callout)
                        .foregroundStyle(ViewerStyle.muted)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(ViewerStyle.ink)
        .background {
            if selected {
                ViewerStyle.rail.padding(.horizontal, -8).padding(.vertical, -2)
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(ViewerStyle.selection)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(ViewerStyle.accent.opacity(0.28)))
            }
        }
        .contentShape(Rectangle())
        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
        .tag(SidebarItem.session(session.id))
        .contextMenu { SessionContextMenu(session: session) }
        .help(ViewerSessionGrouping.showsIdentifier(session) ? "\(title) — \(session.id)" : title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ViewerAccessibility.sessionLabel(
            session,
            breached: model.isolationBreaches.contains(session.id),
            recentActions: ViewerAccessibility.recentActionCount(
                model.agentActivity[session.id] ?? [], now: now)))
        .accessibilityAction(named: "Take Control") { model.takeControl(for: session.id) }
    }

    private func displayRow(_ display: DisplayEntry) -> some View {
        let sessions = model.sessions.filter {
            $0.displayID == display.id && $0.runtimeAttached != false
        }
        let count = sessions.count
        let summary = sessions.prefix(3).map(ViewerSessionGrouping.displayTitle).joined(separator: " · ")
        let detail = sessions.isEmpty ? "No sessions" : summary
        return HStack(spacing: 10) {
            Image(systemName: "display")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(ViewerStyle.displayTitle(display, among: model.stages))
                    .lineLimit(1)
                Text(display.isActive ? detail : "Inactive")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background {
            if model.canvasMode == .display && model.selectedID == display.id {
                ViewerStyle.rail.padding(-8)
                RoundedRectangle(cornerRadius: 10).fill(ViewerStyle.selection)
            }
        }
        .tag(SidebarItem.display(display.id))
        .help("\(count) session\(count == 1 ? "" : "s") · \(ViewerStyle.resolution(display.bounds.width, display.bounds.height))"
              + " · Display \(display.id)")
        .contextMenu {
            Button("Show Whole Display") { model.selectDisplay(display.id) }
            Divider()
            Button("Remove Display…", role: .destructive) {
                model.request(.removeDisplay(display.id))
            }
            .disabled(model.connectivity != .connected || model.interactionEnabled)
        }
    }

    private func recoveryRow(_ session: SessionInfo) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "wrench.and.screwdriver")
                .foregroundStyle(.orange)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(ViewerSessionGrouping.displayTitle(session))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(session.recoveryBlockers?.first?.message
                     ?? "Left behind by an earlier daemon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                // Quits the session's apps; confirmed like End Session.
                Button(session.reclaimable == true ? "Clean Up…" : "Retry Cleanup…") {
                    model.request(.reclaimSession(session.id))
                }
                .controlSize(.small)
                .help("Quit this session's leftover apps and remove what it left behind")
            }
        }
        .padding(.vertical, 3)
        .selectionDisabled()
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { model.showSettings(.agents) } label: {
                Label("Connect an agent", systemImage: "link")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            Divider()
            HStack {
                Button { model.showSettings(.spaceo) } label: {
                    HStack(spacing: 8) {
                        StatusLight(color: ViewerStyle.connectivityColor(model.connectivity))
                        Text(serviceText).lineLimit(1)
                        if !model.issues.isEmpty {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(ViewerStyle.attention)
                                .accessibilityLabel("Needs attention")
                        }
                    }
                }
                .help("SpaceO status and health")
                Spacer()
                Button { model.showSettings(.general) } label: {
                    Image(systemName: "gearshape").font(.title3)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
            }
        }
        .buttonStyle(.plain)
        .font(.body.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(18)
    }

    private var serviceText: String {
        switch model.connectivity {
        case .connected: "SpaceO running"
        case .connecting: "Connecting…"
        case .degraded: "Reconnecting…"
        case .disconnected: "SpaceO offline"
        }
    }
}

/// Everything a person does to one session, from a right-click on its row. The same actions
/// as the toolbar and the Session menu, through the same model calls.
struct SessionContextMenu: View {
    @Environment(ViewerModel.self) private var model
    let session: SessionInfo

    var body: some View {
        Button("Take Control") { model.takeControl(for: session.id) }
            .disabled(!model.canTakeControl(of: session.id))
        Button(session.inputPaused == true ? "Resume Agent" : "Pause Agent") {
            model.setSessionPaused(session.id, paused: session.inputPaused != true)
        }
        .disabled(!model.canChangeAgentPause)
        Divider()
        Menu("Colour") {
            ForEach(ViewerSessionColorTag.allCases) { tag in
                Button {
                    model.annotateSession(session.id, colorTag: .some(tag))
                } label: {
                    if ViewerSessionColorTag(wire: session.colorTag) == tag {
                        Label(tag.title, systemImage: "checkmark")
                    } else {
                        Text(tag.title)
                    }
                }
            }
            Divider()
            Button("None") { model.annotateSession(session.id, colorTag: .some(nil)) }
                .disabled(ViewerSessionColorTag(wire: session.colorTag) == nil)
        }
        Button("Copy Session ID") {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(session.id, forType: .string)
        }
        Divider()
        Button("End Session…", role: .destructive) {
            model.request(.destroySession(session.id))
        }
        .disabled(model.interactionEnabled)
    }
}

private struct SettingsSidebar: View {
    @Environment(ViewerModel.self) private var model
    let pane: ViewerSettingsPane

    var body: some View {
        List(selection: Binding(
            get: { Optional(pane) },
            set: { if let pane = $0 { model.showSettings(pane) } })) {
            Button { model.closeSettings() } label: {
                Label("Sessions", systemImage: "chevron.left")
                    .font(.body.weight(.medium))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Back to sessions (Esc)")
            .padding(.vertical, 4)
            .selectionDisabled()

            Section("Settings") {
                ForEach(ViewerSettingsPane.allCases) { item in
                    HStack(spacing: 10) {
                        SettingsPaneIcon(pane: item)
                        Text(item.title)
                        Spacer(minLength: 0)
                        if badge(for: item) {
                            Circle().fill(.orange).frame(width: 7, height: 7)
                                .accessibilityLabel("Needs attention")
                        }
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(ViewerStyle.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .background {
                        if pane == item {
                            ViewerStyle.rail.padding(-8)
                            RoundedRectangle(cornerRadius: 10).fill(ViewerStyle.selection)
                        }
                    }
                    .tag(item)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .foregroundStyle(ViewerStyle.ink)
    }

    private func badge(for item: ViewerSettingsPane) -> Bool {
        switch item {
        case .permissions: ViewerPermissionKind.allCases.contains { !model.isGranted($0) }
        case .spaceo: model.connectivity != .connected || !model.issues.isEmpty
        default: false
        }
    }
}

/// A new session is most useful with something in it: open an app into it straight away, or
/// start it empty for an agent to fill.
struct NewSessionMenuItems: View {
    @Environment(ViewerModel.self) private var model
    /// The app menu owns ⇧⌘N; the sidebar's copy of these items must not register it twice.
    var ownsShortcut = false
    static let suggestedApps = ["Safari", "TextEdit", "Notes", "Terminal"]

    var body: some View {
        Section("Open in a New Session") {
            ForEach(Self.suggestedApps, id: \.self) { app in
                Button(app) { model.createSessionAndLaunch(app: app) }
            }
            Button("Other App…") {
                let panel = NSOpenPanel()
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.allowedContentTypes = [.application]
                panel.prompt = "Open in Session"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                model.createSessionAndLaunch(app: url.path)
            }
        }
        Divider()
        Button("Empty Session") { model.createSession() }
            .keyboardShortcut(ownsShortcut ? KeyboardShortcut("n", modifiers: [.command, .shift]) : nil)
    }
}
