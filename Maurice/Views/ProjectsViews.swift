import SwiftUI

// MARK: - Projects
//
// The sidebar's section, the list, a project's page and its editor. The model
// and the store are in ProjectsStore.swift.

private struct ProjectMark: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    var size: CGFloat = 30
    var finished = false

    var body: some View {
        let ink = (session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark)
        Image(systemName: finished ? "checkmark" : "folder")
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(Circle().fill(ink.opacity(0.14)))
            .overlay(Circle().strokeBorder(theme.ruleHard, lineWidth: 0.5))
    }
}

/// The project the open conversation is in, by name, beside the themes' marks:
/// what Maurice can do and what he reads depend on it. A tap opens its page.
struct ProjectPastille: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let project: Project
    var size: CGFloat = 30

    private var most: CGFloat {
        #if os(iOS)
        Platform.isPad ? 220 : 130
        #else
        220
        #endif
    }

    var body: some View {
        Button { store.page = project } label: {
            HStack(spacing: 5) {
                Image(systemName: project.state == .done ? "checkmark" : "folder").font(.system(size: size * 0.42, weight: .medium))
                AtMost(width: most) {
                    Text(project.name).font(.system(size: size * 0.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
                }
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, size * 0.35)
            .frame(height: size)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(String(format: session.localized("project.pastille"), project.name))
        .accessibilityLabel(String(format: session.localized("project.pastille"), project.name))
    }
}

/// As wide as its content, up to a width: `frame(maxWidth:)` takes all of it.
/// What is proposed is left aside: the iPad's bar proposes next to nothing.
private struct AtMost: Layout {
    let width: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let it = subviews.first else { return .zero }
        let ideal = it.sizeThatFits(.unspecified)
        return CGSize(width: min(ideal.width, width), height: ideal.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// "File in a project", for a conversation's context menu.
struct ProjectFilingMenu: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(ChatService.self) private var chat
    @Environment(SessionStore.self) private var session
    let conversation: ServerConversation

    var body: some View {
        if store.available, !store.active.isEmpty || conversation.project_id != nil {
            Menu {
                ForEach(store.active) { p in
                    Button { file(p.rawId) } label: {
                        if p.rawId == conversation.project_id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                    }
                }
                if conversation.project_id != nil {
                    Divider()
                    Button { file(nil) } label: { Label(session.localized("project.take_out"), systemImage: "minus.circle") }
                }
            } label: {
                Label(session.localized("project.file_in"), systemImage: "folder")
            }
        }
    }

    private func file(_ id: String?) {
        Task { if await chat.setProject(id, forConversation: conversation.id) { await store.load() } }
    }
}

// MARK: - Sidebar

struct ProjectsSidebarSection: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @AppStorage("maurice.sidebar.projects") private var expanded = true
    /// Goes to the chat: the compact layout slides to it.
    let onOpen: () -> Void
    @State private var invitation: ProjectInvitation?
    private let shown = 5

    var body: some View {
        if store.available {
            SidebarSectionHead(label: session.localized("projects.title"), icon: "folder",
                               count: store.active.count, expanded: expanded,
                               onToggle: { withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() } },
                               addLabel: session.localized("projects.new"), onAdd: { store.draft = Project() })
            // Whatever is folded away: someone waits for an answer.
            if !store.invitations.isEmpty {
                VStack(spacing: 1) {
                    ForEach(store.invitations) { i in row(session.localized("project.invitation.row", i.name), icon: "person.crop.circle.badge.plus") { invitation = i } }
                }
                .padding(.horizontal, 10)
                .sheet(item: $invitation) { i in
                    ProjectInvitationSheet(invitation: i) { store.page = $0 }.environment(\.mauriceTheme, theme)
                }
            }
            if expanded {
                if store.active.isEmpty { SidebarExplainer(subject: .projects) }
                VStack(spacing: 1) {
                    ForEach(store.active.prefix(shown)) { p in
                        ProjectSidebarRow(project: p, onOpen: onOpen)
                    }
                    // What Maurice suggests is in that list, not here.
                    if !store.suggested.isEmpty || !store.finished.isEmpty || store.active.count > shown {
                        SidebarChildRow(text: session.localized("projects.all"), ink: theme.inkMute) { store.showList = true }
                    }
                }
                .padding(.horizontal, 10)
            }
        }
    }

    private func row(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.scaled(size: 13, weight: .medium))
                    .foregroundStyle((session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark))
                    .frame(width: 26)
                Text(label)
                    .font(.scaled(size: 16))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: TypeScale.scaled(36))
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One project in the sidebar: the line opens it in the column's place, the +
/// starts a conversation in it.
private struct ProjectSidebarRow: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(ChatService.self) private var chat
    @Environment(GardensStore.self) private var gardens
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let project: Project
    let onOpen: () -> Void
    @State private var busy = false

    /// One of its screens has something to say.
    private var calls: Bool { (project.rawId.flatMap { store.screens[$0] } ?? []).contains { !$0.badges.isEmpty } }

    var body: some View {
        let ink = (session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark)
        SidebarEntryRow(name: project.name, spoken: spoken,
                        addLabel: "\(session.localized("project.new_conversation")), \(project.name)",
                        onOpen: enter, onAdd: begin) {
            if !project.mine || project.people?.contains(where: \.isIn) == true {
                Image(systemName: "person.2").font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
            }
            if project.waiting || project.proposals > 0 || project.developingUntil != nil {
                Image(systemName: project.waiting || project.proposals > 0 ? "exclamationmark.circle" : "hammer").font(.scaled(size: 11, weight: .medium)).foregroundStyle(ink)
            }
            if calls { Circle().fill(ink).frame(width: 7, height: 7) }
        }
        .disabled(busy)
        .contextMenu {
            Button(action: begin) { Label(session.localized("project.new_conversation"), systemImage: "plus") }
            Button { store.page = project } label: { Label(session.localized("project.sidebar.page"), systemImage: "gearshape") }
        }
        .modifier(KeepsScreens(project: project.rawId))
    }

    private var spoken: String {
        var words: [String] = []
        if project.waiting { words.append(session.localized("project.version.new")) } else if project.developingUntil != nil { words.append(session.localized("project.dev")) }
        if project.proposals > 0 { words.append(session.localized("project.proposal.title")) }
        if calls { words.append(session.localized("project.sidebar.calls")) }
        return words.joined(separator: ", ")
    }

    private func enter() {
        guard let id = project.rawId else { return }
        withAnimation(.easeOut(duration: 0.22)) { gardens.column = .project(id) }
    }
    private func begin() {
        guard !busy else { return }
        busy = true
        Task {
            if await store.begin(in: project, chat: chat) { gardens.openNote = nil; onOpen() }
            busy = false
        }
    }
}

/// Reads a project's screens again after each answer, which may have changed
/// what it keeps, and once its page is closed or the app comes back.
private struct KeepsScreens: ViewModifier {
    @Environment(ProjectsStore.self) private var store
    @Environment(ChatService.self) private var chat
    @Environment(\.scenePhase) private var scenePhase
    let project: String?

    func body(content: Content) -> some View {
        content.task(id: "\(chat.isStreaming)/\(store.page == nil)/\(scenePhase == .active)") {
            guard !chat.isStreaming, store.page == nil, scenePhase == .active, let project else { return }
            await store.loadScreens(of: project)
        }
    }
}

/// A project in the side column's place: its notes, its screens and its
/// conversations. What fills the main pane does not change with it.
struct ProjectColumn: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(ChatService.self) private var chat
    @Environment(GardensStore.self) private var gardens
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let id: String
    /// Brings the main pane forward, on a phone.
    let onOpen: () -> Void

    @State private var listed: [ProjectConversation]?
    @State private var busy = false

    private var project: Project? { store.project(id) }

    /// The project's conversations, newest first: the server's list, corrected
    /// by what the chat has seen since (one just begun, renamed or filed).
    private var conversations: [ProjectConversation] {
        var all = Dictionary((listed ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for c in chat.conversations {
            if c.project_id == id { all[c.id] = ProjectConversation(id: c.id, title: c.title, updatedAt: c.updated_at) } else { all[c.id] = nil }
        }
        return all.values.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ColumnBack { withAnimation(.easeOut(duration: 0.22)) { gardens.column = nil } }
            if let project {
                head(project)
                ScrollView { inside(project).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 16) }
                    #if os(iOS)
                    .refreshable { await store.load(); await read(); await store.loadScreens(of: id) }
                    #endif
                    .fadesAtFoot()
            }
        }
        #if os(iOS)
        .safeAreaInset(edge: .bottom, spacing: 0) { SectionBar().padding(.bottom, Platform.isPad ? 10 : 4) }
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Deleted, or no longer shared with the member.
        .onChange(of: store.available && project == nil, initial: true) { _, gone in
            if gone { withAnimation(.easeOut(duration: 0.22)) { gardens.column = nil } }
        }
        .task(id: "\(project?.conversations ?? 0)/\(chat.conversations.count)") { await read() }
        .modifier(KeepsScreens(project: id))
    }

    private func read() async { if let now = await store.conversations(of: id) { listed = now } }

    private func head(_ project: Project) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "folder").font(.scaled(size: SidebarMetrics.head - 3, weight: .medium))
                Text(project.name).font(.scaled(size: SidebarMetrics.head, weight: .bold)).lineLimit(2)
            }
            .foregroundStyle(theme.ink)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            SidebarPlus(label: session.localized("project.new_conversation"), strong: true) { begin(project) }.disabled(busy)
            Button { store.page = project } label: {
                Image(systemName: "ellipsis")
                    .font(.scaled(size: SidebarMetrics.glyph + 2, weight: .medium)).foregroundStyle(theme.ink)
                    .frame(width: TypeScale.scaled(SidebarMetrics.hit), height: TypeScale.scaled(SidebarMetrics.hit))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(session.localized("project.sidebar.page"))
            .accessibilityLabel(session.localized("project.sidebar.page"))
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.top, 4)
    }

    private func inside(_ project: Project) -> some View {
        let all = conversations, screens = store.screens[id] ?? []
        return LazyVStack(spacing: 1) {
            if let notes = project.notes {
                NotesLinkRow(name: session.localized("gardens.section"), count: gardens.notes(notes).count) {
                    withAnimation(.easeOut(duration: 0.22)) { gardens.column = .projectNotes(id) }
                }
            }
            ForEach(screens) { s in
                ScreenLinkRow(screen: s, here: store.openScreen?.project == id && store.openScreen?.slug == s.slug) {
                    gardens.openNote = nil
                    onOpen()
                    store.openScreen = .init(project: id, slug: s.slug, title: s.title)
                }
            }
            if project.notes != nil || !screens.isEmpty {
                Rectangle().fill(theme.ruleHard).frame(height: 0.5).padding(.horizontal, 10).padding(.vertical, 8)
            }
            if all.isEmpty, listed != nil {
                Text(session.localized("project.sidebar.empty")).font(.scaled(size: SidebarMetrics.child)).foregroundStyle(theme.inkMute)
                    .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(SidebarMetrics.childHeight), alignment: .leading).padding(.horizontal, 10)
            }
            ForEach(all) { c in
                let here = c.id == chat.activeConversationId && gardens.openNote == nil && store.openScreen == nil
                let unread = chat.unread.contains(c.id)
                SidebarChildRow(text: c.title ?? session.localized("chat.new_conversation"), ink: theme.ink, bold: unread, here: here, full: true) {
                    gardens.openNote = nil
                    onOpen()
                    Task { await chat.selectConversation(c.id) }
                }
                .contextMenu {
                    Button {
                        Task { if await chat.setProject(nil, forConversation: c.id) { listed?.removeAll { $0.id == c.id }; await store.load() } }
                    } label: { Label(session.localized("project.take_out"), systemImage: "minus.circle") }
                }
            }
        }
    }

    private func begin(_ project: Project) {
        guard !busy else { return }
        busy = true
        Task {
            if await store.begin(in: project, chat: chat) { gardens.openNote = nil; onOpen() }
            busy = false
        }
    }
}

/// One of the project's screens: its title, and its badges at the end.
private struct ScreenLinkRow: View {
    @Environment(\.mauriceTheme) private var theme
    let screen: ProjectScreen
    let here: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "macwindow")
                    .font(.scaled(size: SidebarMetrics.glyph + 1)).foregroundStyle(theme.inkSoft)
                    .frame(width: TypeScale.scaled(SidebarMetrics.glyph + 5))
                Text(screen.title).font(.scaled(size: SidebarMetrics.row)).foregroundStyle(theme.ink).lineLimit(1)
                Spacer(minLength: 4)
                ScreenBadges(badges: screen.badges)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: TypeScale.scaled(SidebarMetrics.rowHeight))
            .background(here ? theme.ink.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([screen.title] + screen.badges.map(\.text)).joined(separator: ", "))
        .accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - The list

struct ProjectsListSheet: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    var onOpen: () -> Void = {}
    @State private var invitation: ProjectInvitation?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(store.invitations) { i in
                        Button { invitation = i } label: {
                            Label(session.localized("project.invitation.row", i.name), systemImage: "person.crop.circle.badge.plus")
                                .font(.scaled(size: 15, weight: .medium)).foregroundStyle(theme.ink)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 12).fill(theme.bg)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    group("projects.section.suggested", store.suggested, hint: "projects.suggested_hint")
                    group("projects.section.active", store.active)
                    group("projects.section.done", store.finished)
                    if store.projects.isEmpty {
                        Text(session.localized("projects.empty")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
                    }
                }
                .padding(18)
            }
            .background(theme.surface)
            .navigationDestination(for: String.self) { id in
                if let p = store.project(id) {
                    ProjectPage(project: p, onClose: { dismiss() }, onOpen: onOpen)
                }
            }
            .navigationTitle(session.localized("projects.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized("common.done")) { dismiss() }.tint(theme.ink)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 460, idealHeight: 640)
        #endif
        .sheet(item: $invitation) { ProjectInvitationSheet(invitation: $0).environment(\.mauriceTheme, theme) }
        .task { await store.load() }
    }

    @ViewBuilder
    private func group(_ title: String, _ rows: [Project], hint: String? = nil) -> some View {
        if !rows.isEmpty {
            Text(session.localized(title))
                .font(.scaled(size: 10, design: .monospaced)).tracking(1.1).textCase(.uppercase)
                .foregroundStyle(theme.inkMute).padding(.horizontal, 4).padding(.top, 8)
            if let hint {
                Text(session.localized(hint)).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
            ForEach(rows) { p in
                NavigationLink(value: p.id) {
                    HStack(spacing: 12) {
                        ProjectMark(size: 36, finished: p.state == .done)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.scaled(size: 15, weight: .medium)).foregroundStyle(theme.ink).lineLimit(2)
                            Text(String(format: session.localized("project.conversations_count"), p.conversations))
                                .font(.scaled(size: 11.5)).foregroundStyle(theme.inkSoft)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(theme.inkMute)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(theme.bg))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.ruleHard, lineWidth: 0.5))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - The page

/// A project's page in a sheet of its own (from the sidebar or the header).
struct ProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let project: Project
    var onOpen: () -> Void = {}

    var body: some View {
        NavigationStack { ProjectPage(project: project, showsDone: true, onClose: { dismiss() }, onOpen: onOpen) }
            #if os(macOS)
            .frame(minWidth: 460, idealWidth: 520, minHeight: 460, idealHeight: 640)
            #endif
    }
}

struct ProjectPage: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(ChatService.self) private var chat
    @Environment(GardensStore.self) private var gardens
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    var showsDone = false
    /// Closes the sheet the page is in.
    let onClose: () -> Void
    /// A conversation was opened: the compact layout slides to the chat.
    let onOpen: () -> Void

    @State private var project: Project
    @State private var conversations: [ProjectConversation]?
    /// Its sources' names, by item.
    @State private var titles: [String: String] = [:]
    @State private var taught: [ProjectAction] = []
    @State private var reading: ProjectAction?
    @State private var schedules: [ProjectSchedule] = []
    @State private var timing: ProjectAction?
    /// Nil until a server that knows of them answered.
    @State private var requests: [ProjectRequest]?
    private enum Asking: Identifiable { case new, one(ProjectRequest); var id: String { if case .one(let r) = self { r.id } else { "" } } }
    @State private var asking: Asking?
    @State private var version: ProjectVersion?
    @State private var proposals: [ProjectProposal] = []
    /// Nil for whoever it is not, and until a server that has some answered.
    @State private var tools: ProjectTools?
    private enum Tab: String { case project, actions, tools, sharing }
    @State private var tab = Tab.project
    @State private var weighing: ProjectProposal?
    @State private var note = ""
    @State private var approving = false
    @State private var forgetting: ProjectVersion.Gone?
    @State private var toDevelop: ProjectVersion.Pending?
    /// Why the yes was not taken.
    @State private var moved: String?
    @State private var editing = false
    @State private var confirmDelete = false
    @State private var gathering = false
    @State private var sharing = false
    @State private var leaving = false
    @State private var changes: [ProjectChange] = []
    @State private var busy = false
    @State private var failed = false

    init(project: Project, showsDone: Bool = false, onClose: @escaping () -> Void, onOpen: @escaping () -> Void) {
        _project = State(initialValue: project)
        self.showsDone = showsDone
        self.onClose = onClose
        self.onOpen = onOpen
    }

    private var accent: Color { session.activeDeviceUser?.color ?? .blue }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(project.name).font(.scaled(size: 24, design: .serif)).foregroundStyle(theme.ink)
                    if !project.goal.isEmpty {
                        Text(project.goal).font(.scaled(size: 15)).foregroundStyle(theme.inkSoft)
                    }
                    if let owner = project.owner {
                        Label(session.localized("library.shared_by", owner), systemImage: "person.2")
                            .font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                    }
                    if project.state == .done {
                        Label(session.localized("project.is_done"), systemImage: "checkmark")
                            .font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                actions
                if let until = project.developingUntil.flatMap(parseServerDate) { developingBanner(until) }
                if let news = version?.waiting { block("project.version.new") { newsRows(news) } }
                proposalsBlock
                if failed {
                    Text(session.localized("project.failed")).font(.scaled(size: 12)).foregroundStyle(.red)
                }

                if tabs.count > 1 { tabPicker }
                switch shownTab {
                case .project:
                block("project.conversations") { conversationRows }
                if let requests { block("project.ask.block") { requestRows(requests) } }
                if project.mine, project.state != .proposed { block("project.documents") { sourceRows } }
                if !project.instructions.isEmpty {
                    block("project.instructions") {
                        Text(project.instructions).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if project.knowsFolder, project.state != .proposed { block("project.folder") { folderRows } }
                case .actions:
                block("project.teach") { taughtRows }
                case .tools:
                if let id = project.rawId, let known = tools {
                    ProjectToolsView(project: id, tools: Binding(get: { tools ?? known }, set: { tools = $0 }), accent: accent)
                }
                case .sharing:
                if sharesIt, let people = project.people { block("project.share.people") { peopleRows(people) } }
                if hasChanges { block("project.changes") { changeRows } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .background(theme.surface)
        .navigationTitle(session.localized(project.state == .proposed ? "project.kicker.suggested" : "project.kicker"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized("common.done")) { onClose() }.tint(theme.ink)
                }
            }
            if project.state != .proposed {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if !project.mine {
                            forgetSites
                            Button(role: .destructive) { leaving = true } label: { Label(session.localized("project.leave"), systemImage: "rectangle.portrait.and.arrow.right") }
                        } else {
                        Button { editing = true } label: { Label(session.localized("project.edit"), systemImage: "pencil") }
                        if project.state == .done {
                            Button { set(.active) } label: { Label(session.localized("project.resume"), systemImage: "arrow.uturn.backward") }
                        } else {
                            Button { set(.done) } label: { Label(session.localized("project.finish"), systemImage: "checkmark") }
                        }
                        forgetSites
                        Button(role: .destructive) { confirmDelete = true } label: { Label(session.localized("project.delete"), systemImage: "trash") }
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel(session.localized("project.actions"))
                }
            }
        }
        .sheet(isPresented: $editing) {
            ProjectEditor(draft: project, session: session) { project = $0; Task { await nameSources() } }
                .environment(\.mauriceTheme, theme)
        }
        .sheet(isPresented: $gathering, onDismiss: { Task { await store.load(); refresh() } }) {
            ProjectGatherSheet(project: project, accent: accent).environment(\.mauriceTheme, theme)
        }
        .sheet(isPresented: $sharing, onDismiss: { Task { await reload() } }) {
            ProjectShareSheet(project: project, accent: accent).environment(\.mauriceTheme, theme)
        }
        .alert(session.localized("project.leave"), isPresented: $leaving) {
            Button(session.localized("project.leave"), role: .destructive) {
                Task { if let me = session.activeUserId, await store.takeOut(me, of: project) { onClose() } else { failed = true } }
            }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { Text(session.localized("project.leave.message")) }
        .alert(session.localized("project.dev"), isPresented: Binding(get: { toDevelop != nil }, set: { if !$0 { toDevelop = nil } }), presenting: toDevelop) { p in
            Button(session.localized("project.dev.start")) { develop(true, hash: p.hash) }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { p in Text(session.localized("project.dev.runs", (p.added + p.changed).joined(separator: ", "))) }
        .alert(forgetting.map(goneName) ?? "", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting) { g in
            if g.settling {
                Button(session.localized("project.gone.keep")) { forget(g, .keep) }
                Button(session.localized("project.gone.erase_all"), role: .destructive) { forget(g, .erase) }
            } else {
                Button(session.localized("project.gone.erase"), role: .destructive) { forget(g, nil) }
            }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { g in Text(g.settling ? session.localized("project.gone.together", g.together ?? 0) : session.localized("project.gone.message")) }
        .sheet(item: $reading) { a in
            ProjectActionSheet(action: a).environment(\.mauriceTheme, theme)
        }
        .sheet(item: $timing, onDismiss: { Task { if let id = project.rawId { schedules = await store.schedules(of: id) } } }) { a in
            if let id = project.rawId, let s = schedules.first(where: { $0.action == a.id }) {
                ProjectScheduleSheet(project: id, action: a, schedule: s, accent: accent).environment(\.mauriceTheme, theme)
            }
        }
        .sheet(item: $asking, onDismiss: { Task { if let id = project.rawId { requests = await store.requests(of: id) } } }) { a in
            if let id = project.rawId {
                ProjectRequestSheet(project: id, request: { if case .one(let r) = a { r } else { nil } }(), accent: accent) { c in
                    shown()
                    Task { await chat.openAnswering(c) }
                }
                .environment(\.mauriceTheme, theme)
            }
        }
        .alert(session.localized("project.delete.title"), isPresented: $confirmDelete) {
            Button(session.localized("project.delete"), role: .destructive) {
                Task { if await store.delete(project) { onClose() } else { failed = true } }
            }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { Text(session.localized("project.delete.message")) }
        .task { await reload() }
    }

    private var sharesIt: Bool { project.people != nil && project.mine && project.state == .active && project.folder != nil }
    private var hasChanges: Bool { !changes.isEmpty && (!project.mine || project.people?.contains(where: \.isIn) == true) }
    /// Those that hold something; with one alone there is nothing to choose.
    private var tabs: [Tab] {
        guard project.state != .proposed else { return [.project] }
        return [.project] + (!taught.isEmpty || version?.pending != nil ? [.actions] : [])
            + (tools != nil && project.folder != nil && project.state == .active ? [.tools] : [])
            + (sharesIt || hasChanges ? [.sharing] : [])
    }
    private var shownTab: Tab { tabs.contains(tab) ? tab : .project }
    private var tabPicker: some View {
        let waiting = taught.filter(\.waits).count
        return Picker(session.localized("project.tab"), selection: Binding(get: { shownTab }, set: { tab = $0 })) {
            ForEach(tabs, id: \.self) { t in
                Text(session.localized("project.tab.\(t.rawValue)") + (t == .actions && waiting > 0 ? " (\(waiting))" : "")).tag(t)
            }
        }
        .pickerStyle(.segmented).labelsHidden()
        // What an action was given since is asked for again when it is looked at.
        .onChange(of: tab) { Task { if let id = project.rawId, project.mine { if tab == .tools { tools = await store.tools(of: id) ?? tools } else if tab == .actions { taught = await store.actions(of: id) ?? taught } } } }
    }

    /// Takes back the lasting yes given to sites from this project's views.
    @ViewBuilder
    private var forgetSites: some View {
        if let id = project.rawId, !ViewLinks.sites(member: session.activeUserId, project: id).isEmpty {
            Button { ViewLinks.forget(member: session.activeUserId, project: id) } label: { Label(session.localized("view.link.forget"), systemImage: "link") }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if project.state == .proposed {
            HStack(spacing: 10) {
                primary("project.accept") { set(.active) }
                Button(session.localized("project.refuse")) {
                    act { if await store.setState(.dismissed, of: project) != nil { onClose() } else { failed = true } }
                }
                .buttonStyle(.plain).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).padding(.horizontal, 8)
            }
        } else {
            primary("project.new_conversation") {
                act {
                    if await chat.createConversation(projectId: project.rawId, force: true) { shown() } else { failed = true }
                }
            }
        }
    }

    /// What every conversation of the project has at hand.
    @ViewBuilder
    private var sourceRows: some View {
        if project.contextItems.isEmpty {
            Text(session.localized("project.documents.hint")).font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Those filed from the notes are listed where all of its notes are.
        let filed = project.contextItems.filter(\.filed).count
        if filed > 0 {
            link("project.notes.filed", icon: "note.text") {
                gardens.column = project.rawId.map { .projectNotes($0) }
                onClose()
                // Where a phone shows one pane at a time, that is the column.
                gardens.showColumn()
            }
        }
        ForEach(project.contextItems.filter { !$0.filed }) { item in
            VStack(alignment: .leading, spacing: 3) {
                if let path = item.webPath {
                    Button { Task { await openInGarden(path, session: session) } } label: { sourceTitle(item) }.buttonStyle(.plain)
                } else {
                    sourceTitle(item)
                }
                if !item.arrived.isEmpty { sourceNote("project.sources.arrived", item.arrived) }
                if item.actionsOnly {
                    Text(session.localized("project.sources.actions_only")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft).padding(.leading, 26)
                } else if !item.held.isEmpty {
                    sourceNote(item.type == .notetype ? "note.type.held" : "project.sources.held", item.held)
                    if item.type == .note {
                    link("project.sources.take", icon: "plus.circle") {
                        act { if let saved = await store.takeSources(of: project) { project = saved; await nameSources() } else { failed = true } }
                    }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        link(project.contextItems.isEmpty ? "project.sources.choose" : "project.sources.change", icon: "books.vertical") { editing = true }
    }

    private func sourceTitle(_ item: TrayItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol(item.type)).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).frame(width: 18)
            Text(titles[item.id] ?? item.title).font(.scaled(size: 15)).foregroundStyle(theme.ink).lineLimit(1)
            if item.noteCount > 1 || item.type == .notetype {
                Text(session.localized("project.sources.notes", item.noteCount)).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
            }
        }
        .contentShape(Rectangle())
    }

    /// The first few by name, then how many more.
    private func sourceNote(_ key: String, _ names: [String]) -> some View {
        let more = names.count - 3
        return Text(session.localized(key, names.prefix(3).joined(separator: ", ") + (more > 0 ? " (+\(more))" : "")))
            .font(.scaled(size: 12)).foregroundStyle(theme.inkSoft).fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 26)
    }

    /// The project holds what its sources are, not what they are called.
    private func nameSources() async {
        guard !project.contextItems.isEmpty else { return }
        let ctx = ComposerStore(session: session)
        ctx.items = project.contextItems
        await ctx.reweigh()
        titles = Dictionary(ctx.items.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
    }

    @ViewBuilder
    private var folderRows: some View {
        if let f = project.folder {
            VStack(alignment: .leading, spacing: 3) {
                Label((f.path + [f.name]).joined(separator: " › "), systemImage: "folder").font(.scaled(size: 15)).foregroundStyle(theme.ink)
                Text(session.localized("project.folder.files", f.files)).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                if !f.sharedWith.isEmpty, project.mine, project.people?.isEmpty != false {
                    Text(session.localized("project.folder.shared", f.sharedWith.joined(separator: ", "))).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if project.mine { link("project.folder.gather", icon: "tray.and.arrow.down") { gathering = true } }
            #if os(macOS)
            if let here = f.here {
                link("library.copies.in_finder", icon: "macwindow") {
                    if FileManager.default.fileExists(atPath: here.path) { NSWorkspace.shared.activateFileViewerSelecting([here]) } else { failed = true }
                }
            }
            #endif
        } else if project.mine {
            Text(session.localized("project.folder.none")).font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
                .fixedSize(horizontal: false, vertical: true)
            link("project.folder.make", icon: "folder.badge.plus") {
                act { if let saved = await store.setFolder("new", of: project) { project = saved } else { failed = true } }
            }
        }
    }

    @ViewBuilder private func peopleRows(_ people: [ProjectPerson]) -> some View {
        ForEach(people) { p in
            HStack(spacing: 8) {
                Text(p.name).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                if !p.isIn { Text(session.localized("project.share.waiting")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft) }
            }
        }
        ForEach(version?.gone ?? []) { g in
            VStack(alignment: .leading, spacing: 3) {
                Text(goneName(g)).font(.scaled(size: 15)).foregroundStyle(theme.inkSoft)
                Text(session.localized(g.erased == true ? "project.gone.held" : g.agreed ? "project.gone" : "project.gone.paused")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                link(g.settling ? "project.gone.decide" : "project.gone.erase", icon: "eraser") { forgetting = g }
            }
        }
        link(people.isEmpty ? "project.share" : "project.share.change", icon: "person.crop.circle.badge.plus") { sharing = true }
    }

    @ViewBuilder private var changeRows: some View {
        ForEach(Array(changes.prefix(8).enumerated()), id: \.offset) { _, c in
            HStack {
                Text("\(c.who) · \(c.action)").font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                if let at = parseServerDate(c.at) {
                    Text(at.formatted(date: .abbreviated, time: .shortened)).font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func goneName(_ g: ProjectVersion.Gone) -> String { g.erased == true ? session.localized("project.gone.erased") : g.name }
    private func forget(_ g: ProjectVersion.Gone, _ together: ProjectsStore.Together?) {
        act { if let id = project.rawId, await store.eraseNotes(of: g.id, in: id, together: together) { await reload() } else { failed = true } }
    }
    private func develop(_ on: Bool, hash: String? = nil) {
        // Refused when the files changed since they were shown: shown again.
        act { if let saved = await store.setDeveloping(on, hash: hash, of: project) { project = saved } else { failed = true; await reload() } }
    }

    @ViewBuilder private var proposalsBlock: some View {
        if !proposals.isEmpty {
            block(project.mine ? "project.proposal.title" : "project.proposal.mine") { ForEach(proposals) { proposalRow($0) } }
                .sheet(item: $weighing, onDismiss: { Task { await reload() } }) { p in
                    ProjectProposalSheet(project: project, proposal: p, accent: accent).environment(\.mauriceTheme, theme)
                }
        }
    }

    /// To its owner, what someone proposes; to whoever proposed it, what became of it.
    @ViewBuilder private func proposalRow(_ p: ProjectProposal) -> some View {
        let words = VStack(alignment: .leading, spacing: 2) {
            Text(project.mine ? session.localized("project.proposal.by", p.by.name) : p.actions.joined(separator: ", ")).font(.scaled(size: 15)).foregroundStyle(theme.ink)
            if project.mine { Text(p.actions.joined(separator: ", ")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft).lineLimit(2) }
            else { Text(session.localized("project.proposal.\(p.state)")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft) }
            if !p.answer.isEmpty { Text(p.answer).font(.scaled(size: 13, design: .serif)).italic().foregroundStyle(theme.ink) }
            if project.trying == p.id { Text(session.localized("project.proposal.trying")).font(.scaled(size: 12)).foregroundStyle(accent.legible(onDark: theme.isDark)) }
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        if project.mine {
            Button { weighing = p } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "tray.and.arrow.down").foregroundStyle(accent.legible(onDark: theme.isDark))
                    words
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
                }
                .padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine)
        } else { words.padding(.vertical, 5) }
    }

    private func developingBanner(_ until: Date) -> some View {
        Label(session.localized(project.trying == nil ? "project.dev.until" : "project.proposal.until", until.formatted(date: .omitted, time: .shortened)), systemImage: "hammer")
            .font(.scaled(size: 13, weight: .medium)).foregroundStyle(accent.legible(onDark: theme.isDark))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.14)))
    }

    /// What waits for the member's yes, and the yes.
    @ViewBuilder private func newsRows(_ n: ProjectNews) -> some View {
        ProjectNewsView(news: n, owner: project.owner ?? "")
        if let moved { Text(session.localized(moved)).font(.scaled(size: 13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        yes("project.version.accept") { id in await store.accept(n.number, of: id) }
    }

    private func yes(_ key: String, _ say: @escaping (String) async -> ProjectsStore.Said) -> some View {
        Button {
            guard let id = project.rawId, !approving else { return }
            approving = true; moved = nil
            Task {
                defer { approving = false }
                switch await say(id) {
                case .done: note = ""; await reload()
                case .failed: moved = "project.failed"
                // Shown as it is now, for the yes to be to that.
                case .changed: await reload(); moved = "project.teach.moved"
                }
            }
        } label: {
            Text(session.localized(key))
                .font(.scaled(size: 14, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(Capsule().fill(accent.opacity(approving ? 0.4 : 1)))
        }
        .buttonStyle(.plain).disabled(approving).padding(.vertical, 6)
    }

    /// Those that changed first, with what publishes them all; then the others.
    @ViewBuilder private var taughtRows: some View {
        let waiting = taught.filter(\.waits)
        Text(project.owner.map { session.localized("project.teach.what_shared", $0) } ?? session.localized("project.teach.what")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
        ForEach(waiting) { taughtRow($0) }
        if let pending = version?.pending {
            ForEach(pending.removed, id: \.self) { Text(session.localized("project.version.removed", $0)).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
            if pending.instructions { Text(session.localized("project.version.words")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).fixedSize(horizontal: false, vertical: true) }
            if pending.renamed == true { Text(session.localized("project.version.renamed", project.name)).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
            if version?.shared == true {
                TextField(session.localized("project.version.note"), text: $note, axis: .vertical).lineLimit(1...4)
                    .textFieldStyle(.plain).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                    .padding(10).background(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.ruleHard, lineWidth: 0.5))
            }
            if let moved { Text(session.localized(moved)).font(.scaled(size: 13)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            yes("project.version.publish") { id in await store.publish(pending.hash, note: String(note.prefix(1_000)), of: id) }
        }
        ForEach(taught.filter { !$0.waits }) { taughtRow($0) }
        if let everywhere = project.actionsEverywhere {
            Toggle(isOn: Binding(get: { everywhere }, set: { on in
                project.actionsEverywhere = on
                act {
                    if let saved = await store.setActionsEverywhere(on, of: project) { project = saved } else { project.actionsEverywhere = !on; failed = true }
                }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.localized("project.teach.everywhere")).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                    Text(session.localized("project.teach.everywhere_note")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .tint(accent).disabled(busy).padding(.top, 6)
        }
        if project.mine, version != nil {
            Toggle(isOn: Binding(get: { project.developingUntil != nil }, set: { on in
                if on, let pending = version?.pending { toDevelop = pending } else { develop(on) }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.localized("project.dev")).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                    Text(session.localized(version?.shared == true ? "project.dev.note_shared" : "project.dev.note")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .tint(accent).disabled(busy).padding(.top, 6)
        }
    }

    @ViewBuilder private func taughtRow(_ a: ProjectAction) -> some View {
        Button { reading = a } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: a.waits ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(a.waits ? accent.legible(onDark: theme.isDark) : theme.inkMute)
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.name).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                    Text(a.description).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft).lineLimit(2)
                    if a.waits {
                        Text(session.localized("project.teach.\(a.approved)")).font(.scaled(size: 12))
                            .foregroundStyle(accent.legible(onDark: theme.isDark))
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
            }
            .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        if let missing = a.missing, !missing.isEmpty, tools != nil {
            Button { tab = .tools } label: {
                Label(session.localized("project.tools.missing", missing.map(session.toolFunction).joined(separator: ", ")), systemImage: "switch.2")
                    .font(.scaled(size: 13)).foregroundStyle(accent.legible(onDark: theme.isDark)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 28).padding(.bottom, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        if let s = schedules.first(where: { $0.action == a.id }) { whenRow(a, s) }
    }

    /// Under the action: when it runs by itself, or the way to have it do so.
    private func whenRow(_ a: ProjectAction, _ s: ProjectSchedule) -> some View {
        Button { timing = a } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: s.on ? "clock.fill" : "clock")
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.on ? s.plan.map { session.words($0) } ?? "" : session.localized("project.when.set"))
                    if s.on, s.last_ok == false { Text(session.localized("project.when.failed")).foregroundStyle(.red) }
                }
                .multilineTextAlignment(.leading)
            }
            .font(.scaled(size: 13)).foregroundStyle(accent.legible(onDark: theme.isDark))
            .padding(.leading, 28).padding(.bottom, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(a.name), " + (s.on ? s.plan.map { session.words($0) } ?? "" : session.localized("project.when.set")))
    }

    @ViewBuilder private func requestRows(_ all: [ProjectRequest]) -> some View {
        if all.isEmpty {
            Text(session.localized("project.ask.empty")).font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(all) { r in
            Button { asking = .one(r) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: r.on ? "clock.fill" : "clock").foregroundStyle(r.on ? accent.legible(onDark: theme.isDark) : theme.inkMute)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text).font(.scaled(size: 15)).foregroundStyle(theme.ink).lineLimit(2)
                        Text(r.on ? session.words(r.plan) : session.localized(r.paused ? "project.ask.paused" : "project.ask.off")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                        if r.last_ok == false { Text(session.localized("project.ask.failed")).font(.scaled(size: 12)).foregroundStyle(.red) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
                }
                .padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
        link("project.ask.add", icon: "plus.circle") { asking = .new }
    }

    private func link(_ key: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(session.localized(key), systemImage: icon).font(.scaled(size: 14)).foregroundStyle(accent.legible(onDark: theme.isDark))
                .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy)
    }

    /// As the store has it now: a move changed what the folder holds.
    private func refresh() { if let now = store.project(project.rawId) { project = now } }

    @ViewBuilder
    private var conversationRows: some View {
        if let conversations {
            if conversations.isEmpty {
                Text(session.localized("project.conversations.empty")).font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(conversations) { c in
                Button {
                    shown()
                    Task { await chat.selectConversation(c.id) }
                } label: {
                    HStack {
                        Text(c.title ?? session.localized("chat.new_conversation"))
                            .font(.scaled(size: 15)).foregroundStyle(theme.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        if let at = parseServerDate(c.updatedAt) {
                            Text(at.formatted(date: .abbreviated, time: .omitted)).font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
                        }
                    }
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if project.state != .proposed {
                        Button(role: .destructive) {
                            Task { if await chat.setProject(nil, forConversation: c.id) { await reload(); await store.load() } }
                        } label: { Label(session.localized("project.take_out"), systemImage: "minus.circle") }
                    }
                }
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private func shown() {
        gardens.openNote = nil
        onClose()
        onOpen()
    }

    private func reload() async {
        guard let id = project.rawId else { return }
        async let known = store.actions(of: id)
        conversations = await store.conversations(of: id) ?? conversations ?? []
        if let known = await known { taught = known }
        version = await store.version(of: id)
        proposals = await store.proposals(of: id)
        schedules = project.mine ? await store.schedules(of: id) : []
        tools = project.mine && project.state == .active ? await store.tools(of: id) : nil
        requests = project.state == .proposed ? nil : await store.requests(of: id)
        await store.load()
        refresh()
        await nameSources()
        if project.people?.isEmpty == false || !project.mine { changes = await store.changes(of: id) }
    }

    private func set(_ state: Project.State) {
        act {
            if let saved = await store.setState(state, of: project) {
                project = saved
                await reload()
                await chat.loadConversations(keepingOlder: true)
            } else { failed = true }
        }
    }

    private func act(_ work: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true; failed = false
        Task { await work(); busy = false }
    }

    private func primary(_ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(session.localized(key)).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(Capsule().fill(accent.opacity(busy ? 0.4 : 1)))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private func block<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.localized(key))
                .font(.scaled(size: 10, design: .monospaced)).tracking(1.1).textCase(.uppercase).foregroundStyle(theme.inkMute)
            content()
        }
    }

    private func symbol(_ type: ComposerItemType) -> String {
        switch type {
        case .note: return "doc.text"
        case .book: return "book.closed"
        case .conversation: return "bubble.left"
        case .file: return "doc"
        case .folder: return "folder"
        case .fiche: return "bookmark"
        case .notetype: return "tag"
        }
    }
}

// MARK: - Shared with others

/// The people of the household, each asked into the project or taken out of it.
private struct ProjectShareSheet: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State var project: Project
    let accent: Color
    @State private var everyone: [DeviceUser]?
    @State private var busy: String?
    @State private var removing: DeviceUser?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(project.name).font(.scaled(size: 24, design: .serif)).foregroundStyle(theme.ink)
                    Text(session.localized("project.share.hint")).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                    if let everyone {
                        let all = session.libraryOthers(everyone)
                        if all.isEmpty { Text(session.localized("library.no_one")).font(.scaled(size: 14)).foregroundStyle(theme.inkMute) }
                        ForEach(all) { row($0) }
                    } else if !failed { ProgressView().controlSize(.small) }
                    if failed { Text(session.localized("project.failed")).font(.scaled(size: 13)).foregroundStyle(.red) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .background(theme.surface)
            .navigationTitle(session.localized("project.share"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(session.localized("common.done")) { dismiss() }.tint(theme.ink) } }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 380, idealHeight: 460)
        #endif
        .alert(removing?.displayName ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button(session.localized("gardens.remove_member"), role: .destructive) { if let m = removing { set(m, in: false) } }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { Text(session.localized("project.share.remove")) }
        .task {
            guard let url = session.serverURL, let all: [ServerUser] = try? await APIClient(baseURL: url).get("/api/users", token: session.tokenForActiveUser) else { failed = true; return }
            everyone = all.map { DeviceUser(from: $0) }
        }
    }

    private func row(_ m: DeviceUser) -> some View {
        let person = project.people?.first { $0.id == m.id }, tint = accent.legible(onDark: theme.isDark)
        return HStack(spacing: 11) {
            UserAvatar(avatarURL: m.avatarURL, serverURL: session.serverURL, initial: String(m.displayName.prefix(1)), color: Color(hex: m.avatarColor), size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.displayName).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                if m.role == "guest" { Text(session.localized("settings.user.guest")).font(.scaled(size: 11)).foregroundStyle(theme.inkMute) }
                if person?.isIn == false { Text(session.localized("project.share.waiting")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft) }
            }
            Spacer(minLength: 8)
            if busy == m.id { ProgressView().controlSize(.small) } else {
                Button { if person == nil { set(m, in: true) } else { removing = m } } label: {
                    Text(session.localized(person == nil ? "project.share.invite" : "gardens.remove_member"))
                        .font(.scaled(size: 14, weight: .medium)).foregroundStyle(person == nil ? tint : .red)
                        .frame(minHeight: TypeScale.scaled(44)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(busy != nil)
                .accessibilityLabel("\(session.localized(person == nil ? "project.share.invite" : "gardens.remove_member")) \(m.displayName)")
            }
        }
    }

    private func set(_ m: DeviceUser, in isIn: Bool) {
        busy = m.id; failed = false; removing = nil
        Task {
            defer { busy = nil }
            if isIn {
                if let now = await store.invite(m.id, to: project) { project = now } else { failed = true }
            } else if await store.takeOut(m.id, of: project) { project.people?.removeAll { $0.id == m.id } } else { failed = true }
        }
    }
}

/// What it is to say yes: said before it is said.
private struct ProjectInvitationSheet: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let invitation: ProjectInvitation
    var onAccepted: (Project) -> Void = { _ in }
    @State private var busy = false
    @State private var wrong: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(invitation.name).font(.scaled(size: 24, design: .serif)).foregroundStyle(theme.ink)
                    Label(session.localized("library.shared_by", invitation.from), systemImage: "person.2").font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                    Text(session.localized("project.invitation.text")).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                    if let news = invitation.version { ProjectNewsView(news: news, owner: invitation.from) }
                    if let wrong { Text(session.localized(wrong)).font(.scaled(size: 14)).foregroundStyle(.red) }
                    HStack(spacing: 10) {
                        Button { answer(true) } label: {
                            Text(session.localized("project.invitation.accept")).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .background(Capsule().fill((session.activeDeviceUser?.color ?? .blue).opacity(busy ? 0.4 : 1)))
                        }
                        Button { answer(false) } label: {
                            Text(session.localized("project.invitation.refuse")).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                                .padding(.horizontal, 8).padding(.vertical, 10).contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain).disabled(busy)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .background(theme.surface)
            .navigationTitle(session.localized("project.invitation"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(session.localized("common.close")) { dismiss() }.tint(theme.ink) } }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 320, idealHeight: 380)
        #endif
    }

    private func answer(_ accept: Bool) {
        busy = true; wrong = nil
        Task {
            defer { busy = false }
            switch await store.answer(invitation, accept: accept) {
            case .done(let project): dismiss(); if let project { onAccepted(project) }
            case .provider: wrong = "project.invitation.provider"
            case .failed: wrong = "project.failed"
            }
        }
    }
}

private extension ProjectVersion.Gone {
    /// Nothing is left of theirs alone: what they wrote with others is to be decided.
    var settling: Bool { (alone ?? 0) == 0 && (together ?? 0) > 0 }
}

// MARK: - What a version brings

/// The owner's words as theirs, and apart from them what Maurice himself sees:
/// whoever writes a program is not the one to be believed about what changed in it.
private struct ProjectNewsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let news: ProjectNews
    let owner: String
    @State private var reading: ProjectAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !news.first { line("project.version.waits") }
            ForEach(news.notes, id: \.number) { n in
                VStack(alignment: .leading, spacing: 3) {
                    heading(session.localized("project.version.says", owner))
                    Text(n.note).font(.scaled(size: 15, design: .serif)).italic().foregroundStyle(theme.ink)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(theme.ruleHard).frame(width: 2) }
            }
            heading(session.localized(news.first ? "project.version.holds" : "project.version.seen"))
            ForEach(news.actions.filter { news.added.contains($0.name) || news.changed.contains($0.name) }) { a in
                Button { reading = a } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(news.first ? a.name : session.localized(news.added.contains(a.name) ? "project.version.added" : "project.version.changed", a.name)).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                            Text(a.description).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft).lineLimit(2)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityElement(children: .combine)
            }
            ForEach(news.removed, id: \.self) { Text(session.localized("project.version.removed", $0)).font(.scaled(size: 14)).foregroundStyle(theme.ink) }
            if news.renamed == true, let name = news.name { Text(session.localized("project.version.renamed", name)).font(.scaled(size: 14)).foregroundStyle(theme.ink) }
            if news.instructions {
                if news.words.isEmpty { line("project.version.words") } else {
                    DisclosureGroup {
                        Text(news.words).font(.scaled(size: 13)).foregroundStyle(theme.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    } label: { Text(session.localized(news.first ? "project.instructions" : "project.version.words")).font(.scaled(size: 14)).foregroundStyle(theme.ink) }
                    .tint(theme.inkSoft)
                }
            }
            if news.first, news.actions.isEmpty, !news.instructions { line("project.version.nothing") }
        }
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: $reading) { ProjectActionSheet(action: $0, showsState: false).environment(\.mauriceTheme, theme) }
    }

    private func heading(_ text: String) -> some View { Text(text).font(.scaled(size: 12, weight: .medium)).foregroundStyle(theme.inkMute) }
    private func line(_ key: String) -> some View { Text(session.localized(key)).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
}

// MARK: - What someone proposes

/// What a proposal changes, line by line, and its owner's answer: try it on a
/// copy, publish it, or say no.
private struct ProjectProposalSheet: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let proposal: ProjectProposal
    let accent: Color
    @State private var seen: ProjectProposalSeen?
    @State private var trying = false
    @State private var busy = false
    @State private var wrong: String?
    @State private var refusing = false
    @State private var why = ""

    private var stale: Bool { seen?.changes.contains(where: \.stale) == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(session.localized("project.proposal.by", proposal.by.name)).font(.scaled(size: 24, design: .serif)).foregroundStyle(theme.ink)
                    if !proposal.note.isEmpty {
                        Text(proposal.note).font(.scaled(size: 15, design: .serif)).italic().foregroundStyle(theme.ink)
                            .padding(.leading, 10).overlay(alignment: .leading) { Rectangle().fill(theme.ruleHard).frame(width: 2) }
                    }
                    if let seen {
                        ForEach(seen.changes) { change($0) }
                        if stale { small("project.proposal.stale", .red) }
                        if !seen.also.isEmpty { Text(session.localized("project.proposal.also", seen.also.joined(separator: ", "))).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
                        answer(seen)
                    } else if wrong == nil { ProgressView().controlSize(.small) }
                    if let wrong { small(wrong, .red) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .background(theme.surface)
            .navigationTitle(project.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(session.localized("common.close")) { dismiss() }.tint(theme.ink) } }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 680, minHeight: 500, idealHeight: 720)
        #endif
        .task { trying = project.trying == proposal.id; await look() }
        .alert(session.localized("project.proposal.refuse"), isPresented: $refusing) {
            TextField(session.localized("project.proposal.why"), text: $why)
            Button(session.localized("project.proposal.refuse"), role: .destructive) {
                work { if await store.refuseProposal(proposal.id, why: String(why.prefix(1_000)), of: project.id) { dismiss() } else { wrong = "project.failed" } }
            }
            Button(session.localized("common.cancel"), role: .cancel) {}
        }
    }

    @ViewBuilder private func change(_ c: ProjectProposalSeen.Change) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.localized(c.kind == "new" ? "project.version.added" : c.kind == "removed" ? "project.version.removed" : "project.version.changed", c.title))
                .font(.scaled(size: 16, weight: .medium)).foregroundStyle(theme.ink)
            if !c.notes.isEmpty {
                Label(session.localized("project.teach.notes", c.notes.map { $0 == "body" ? session.localized("project.teach.notes.body") : $0 }.joined(separator: ", ")), systemImage: "note.text")
                    .font(.scaled(size: 13, weight: c.notes_new.isEmpty ? .regular : .semibold))
                    .foregroundStyle(c.notes_new.isEmpty ? theme.inkSoft : accent.legible(onDark: theme.isDark))
            }
            ForEach(c.files) { f in
                DisclosureGroup {
                    // Long lines turn: what is added must be read to its end.
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(f.lines.enumerated()), id: \.offset) { _, l in
                            Text("\(l.sign) \(l.text)").font(.scaled(size: 12, design: .monospaced))
                                .foregroundStyle(l.sign == "+" || l.sign == "-" ? theme.ink : theme.inkMute)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(l.sign == "+" ? Color.green.opacity(0.16) : l.sign == "-" ? Color.red.opacity(0.14) : .clear)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    HStack { Text(f.name).foregroundStyle(theme.ink); Spacer(); Text("+\(f.plus) −\(f.minus)").monospacedDigit().foregroundStyle(theme.inkSoft) }
                        .font(.scaled(size: 14))
                }
                .tint(theme.inkSoft)
            }
        }
    }

    @ViewBuilder private func answer(_ seen: ProjectProposalSeen) -> some View {
        Toggle(isOn: Binding(get: { trying }, set: { on in
            work { if let p = await store.tryProposal(proposal.id, on, of: project.id) { trying = p.trying == proposal.id } else { wrong = "project.failed" } }
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.localized("project.proposal.try")).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                Text(session.localized("project.proposal.try_note")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
            }
        }
        .tint(accent).disabled(busy)
        HStack(spacing: 18) {
            Button {
                work {
                    switch await store.publishProposal(proposal.id, also: seen.also_hash, note: "", of: project.id) {
                    case .done: dismiss()
                    case .changed: wrong = "project.teach.moved"; await look()
                    case .failed: wrong = "project.failed"
                    }
                }
            } label: {
                Text(session.localized("project.proposal.publish")).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10).background(Capsule().fill(accent.opacity(busy || stale ? 0.4 : 1)))
            }
            .disabled(busy || stale)
            Button { refusing = true } label: { Text(session.localized("project.proposal.refuse")).font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.inkSoft) }
                .disabled(busy)
        }
        .buttonStyle(.plain)
    }

    private func small(_ key: String, _ color: Color) -> some View { Text(session.localized(key)).font(.scaled(size: 13)).foregroundStyle(color) }
    private func look() async {
        seen = await store.proposal(proposal.id, of: project.id)
        if seen == nil { wrong = "project.proposal.gone" }
    }
    private func work(_ f: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true; wrong = nil
        Task { await f(); busy = false }
    }
}

// MARK: - An action, and all it holds

/// What an action says it does, and all it holds: the very text that runs.
private struct ProjectActionSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let action: ProjectAction
    var showsState = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(action.name).font(.scaled(size: 24, design: .serif)).foregroundStyle(theme.ink)
                    Text(action.description).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                    if showsState {
                        Label(session.localized("project.teach.\(action.approved)"), systemImage: action.waits ? "exclamationmark.circle" : "checkmark.circle")
                            .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                    }
                    if let notes = action.notes, !notes.isEmpty {
                        Label(session.localized("project.teach.notes", notes.map { $0 == "body" ? session.localized("project.teach.notes.body") : $0 }.joined(separator: ", ")), systemImage: "note.text")
                            .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                    }
                    if let used = action.tools, !used.isEmpty {
                        Label(session.localized("project.teach.tools", used.map(session.toolFunction).joined(separator: ", ")), systemImage: "switch.2")
                            .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                    }
                    Text(session.localized("project.teach.files"))
                        .font(.scaled(size: 10, design: .monospaced)).tracking(1.1).textCase(.uppercase).foregroundStyle(theme.inkMute)
                    ForEach(action.files) { f in
                        DisclosureGroup {
                            // By lines: a program may be long.
                            LazyVStack(alignment: .leading, spacing: 1) {
                                ForEach(Array(f.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, line in
                                    Text(line.isEmpty ? " " : String(line)).font(.scaled(size: 12, design: .monospaced)).foregroundStyle(theme.ink)
                                }
                            }
                            .padding(.top, 6)
                        } label: { Text(f.name).font(.scaled(size: 14)).foregroundStyle(theme.ink) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .background(theme.surface)
            .navigationTitle(session.localized("chat.activity.action"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(session.localized("common.close")) { dismiss() }.tint(theme.ink) } }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 560, minHeight: 460, idealHeight: 640)
        #endif
    }
}

// MARK: - When an action runs by itself

private extension SessionStore {
    var locale: Locale { Locale(identifier: localeIdentifier ?? Locale.preferredLanguages.first ?? "en") }
    /// Monday first.
    func weekdays(_ names: KeyPath<Calendar, [String]>) -> [String] {
        var c = Calendar(identifier: .gregorian); c.locale = locale
        let all = c[keyPath: names]
        return Array(all[1...]) + [all[0]]
    }
    func moment(_ s: String?) -> String? {
        s.flatMap(parseServerDate)?.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
    func words(_ p: ProjectSchedule.Plan) -> String {
        switch p.every {
        case .day: return localized("project.when.day", p.at)
        case .week:
            let names = weekdays(\.shortStandaloneWeekdaySymbols)
            return localized("project.when.week", p.days.compactMap { names.indices.contains($0 - 1) ? names[$0 - 1] : nil }.joined(separator: ", "), p.at)
        case .month:
            let d = p.days.first ?? 1
            return d == 31 ? localized("project.when.month_last", p.at) : localized("project.when.month", d, p.at)
        }
    }
}

/// The hours being chosen, as the member sets them.
private struct PlanChoice {
    var every: ProjectSchedule.Plan.Every
    var weekdays: Set<Int>
    var monthday: Int
    var time: Date

    init(_ p: ProjectSchedule.Plan) {
        every = p.every
        weekdays = p.every == .week ? Set(p.days) : [1]
        monthday = p.every == .month ? p.days.first ?? 1 : 1
        let t = p.at.split(separator: ":").compactMap { Int($0) }
        // Any day will do, but one whose clocks do not change.
        time = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: t.first ?? 8, minute: t.last ?? 0)) ?? Date()
    }
    var plan: ProjectSchedule.Plan {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return .init(every: every, days: every == .week ? weekdays.sorted() : every == .month ? [monthday] : [], at: String(format: "%02d:%02d", c.hour ?? 8, c.minute ?? 0))
    }
    var incomplete: Bool { every == .week && weekdays.isEmpty }
}

private struct PlanFields: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Binding var choice: PlanChoice
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
        Picker(session.localized("project.when"), selection: $choice.every) {
            ForEach(ProjectSchedule.Plan.Every.allCases, id: \.self) { Text(session.localized("project.when.every.\($0.rawValue)")).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        if choice.every == .week {
            let short = session.weekdays(\.veryShortStandaloneWeekdaySymbols), full = session.weekdays(\.standaloneWeekdaySymbols)
            HStack(spacing: 6) {
                ForEach(1...7, id: \.self) { d in
                    let chosen = choice.weekdays.contains(d)
                    Button { if chosen { choice.weekdays.remove(d) } else { choice.weekdays.insert(d) } } label: {
                        Text(short[d - 1].uppercased()).font(.scaled(size: 14, weight: .semibold))
                            .foregroundStyle(chosen ? .white : theme.ink)
                            .frame(maxWidth: 40).frame(height: 40)
                            .background(Circle().fill(chosen ? accent : theme.ink.opacity(0.07)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(full[d - 1]).accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        if choice.every == .month {
            row("project.when.on_day") {
                Picker(session.localized("project.when.on_day"), selection: $choice.monthday) {
                    ForEach(1...31, id: \.self) { Text($0 == 31 ? session.localized("project.when.last_day") : "\($0)").tag($0) }
                }
                .labelsHidden().fixedSize().tint(theme.ink)
            }
            if choice.monthday == 29 || choice.monthday == 30 { Text(session.localized("project.when.short")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft) }
        }
        row("project.when.at") {
            DatePicker(session.localized("project.when.at"), selection: $choice.time, displayedComponents: .hourAndMinute)
                .labelsHidden().environment(\.locale, session.locale)
        }
        }
    }

    private func row<Content: View>(_ key: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack { Text(session.localized(key)).font(.scaled(size: 15)).foregroundStyle(theme.ink); Spacer(minLength: 8); content() }
    }
}

/// The hours of one action, how it went last, and a way to run it at once.
private struct ProjectScheduleSheet: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let project: String
    let action: ProjectAction
    let accent: Color

    @State private var state: ProjectSchedule
    @State private var on: Bool
    @State private var choice: PlanChoice
    @State private var busy = false
    @State private var running = false
    @State private var failed = false

    init(project: String, action: ProjectAction, schedule: ProjectSchedule, accent: Color) {
        self.project = project; self.action = action; self.accent = accent
        let p = schedule.plan ?? schedule.suggested ?? .init(every: .week, days: [1], at: "08:00")
        _state = State(initialValue: schedule)
        // Whoever comes here for the first time comes to turn it on.
        _on = State(initialValue: schedule.on || schedule.plan == nil)
        _choice = State(initialValue: PlanChoice(p))
    }

    private var plan: ProjectSchedule.Plan { choice.plan }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(action.name).font(.scaled(size: 24, design: .serif)).foregroundStyle(theme.ink)
                    Toggle(isOn: $on) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.localized("project.when.on")).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                            Text(session.localized("project.when.hint")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                        }
                    }
                    .tint(accent)
                    if on { PlanFields(choice: $choice, accent: accent) }
                    if let s = state.suggested, s != plan { Text(session.localized("project.when.suggested", session.words(s))).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft) }
                    if failed { Text(session.localized("project.failed")).font(.scaled(size: 13)).foregroundStyle(.red) }
                    Rectangle().fill(theme.ruleHard).frame(height: 0.5)
                    passages
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .background(theme.surface)
            .navigationTitle(session.localized("project.when"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(session.localized("common.cancel")) { dismiss() }.tint(theme.ink) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(session.localized("common.save")) { save() }.tint(theme.ink).disabled(busy || (on && choice.incomplete))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 420, idealHeight: 520)
        #endif
    }

    @ViewBuilder private var passages: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.on, let next = date(state.next_at) { Text(session.localized("project.when.next", next)).font(.scaled(size: 14)).foregroundStyle(theme.ink) }
            if let last = date(state.last_at) {
                Text(session.localized("project.when.last", last)).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                if state.last_ok == false { Text(session.localized("project.when.failed")).font(.scaled(size: 13)).foregroundStyle(.red) }
                if !state.last_said.isEmpty { Text(state.last_said).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).textSelection(.enabled) }
            }
            Button { run() } label: {
                HStack(spacing: 8) {
                    if running { ProgressView().controlSize(.small) } else { Image(systemName: "play") }
                    Text(session.localized("project.when.now"))
                }
                .font(.scaled(size: 14)).foregroundStyle(accent.legible(onDark: theme.isDark)).padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(running)
        }
    }

    private func date(_ s: String?) -> String? { session.moment(s) }
    private func run() {
        running = true; failed = false
        Task { if let s = await store.runNow(action.id, of: project) { state = s } else { failed = true }; running = false }
    }
    private func save() {
        busy = true; failed = false
        Task {
            if await store.setSchedule(plan, on: on, action: action.id, of: project) != nil { dismiss() } else { failed = true }
            busy = false
        }
    }
}

// MARK: - What Maurice is asked again by itself

/// A request in the member's words, and its hours.
private struct ProjectRequestSheet: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let project: String
    /// Nil for a new one.
    let request: ProjectRequest?
    let accent: Color
    /// The conversation where Maurice answers, to be shown.
    let onOpen: (String) -> Void

    @State private var text: String
    @State private var on: Bool
    @State private var choice: PlanChoice
    /// The one saved here before it was tried.
    @State private var saved: String?
    @State private var busy = false
    @State private var failed = false
    @State private var deleting = false

    init(project: String, request: ProjectRequest?, accent: Color, onOpen: @escaping (String) -> Void) {
        self.project = project; self.request = request; self.accent = accent; self.onOpen = onOpen
        _text = State(initialValue: request?.text ?? "")
        _on = State(initialValue: request?.on ?? true)
        _choice = State(initialValue: PlanChoice(request?.plan ?? .init(every: .week, days: [5], at: "17:00")))
        _saved = State(initialValue: request?.id)
    }

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !busy && !words.isEmpty && words.count <= 2_000 && !choice.incomplete }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField(session.localized("project.ask.example"), text: $text, axis: .vertical).lineLimit(3...10)
                            .textFieldStyle(.plain).font(.scaled(size: 16)).foregroundStyle(theme.ink)
                            .padding(12).background(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.ruleHard, lineWidth: 0.5))
                            .accessibilityLabel(session.localized("project.ask.what"))
                        Text(session.localized("project.ask.only_if")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                    }
                    PlanFields(choice: $choice, accent: accent)
                    Toggle(isOn: $on) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.localized("project.ask.on")).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                            Text(session.localized("project.ask.hint")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                        }
                    }
                    .tint(accent)
                    if failed { Text(session.localized("project.failed")).font(.scaled(size: 13)).foregroundStyle(.red) }
                    Rectangle().fill(theme.ruleHard).frame(height: 0.5)
                    passages
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            .background(theme.surface)
            .navigationTitle(session.localized("project.ask.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(session.localized("common.cancel")) { dismiss() }.tint(theme.ink) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(session.localized("common.save")) { act { if await save() { dismiss() } } }.tint(theme.ink).disabled(!ready)
                }
            }
            .alert(session.localized("project.ask.delete"), isPresented: $deleting) {
                Button(session.localized("sidebar.delete"), role: .destructive) {
                    act { if let saved, await store.deleteRequest(saved, of: project) { dismiss() } else { failed = true } }
                }
                Button(session.localized("common.cancel"), role: .cancel) {}
            } message: { Text(session.localized("project.ask.delete.message")) }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 480, idealHeight: 600)
        #endif
    }

    @ViewBuilder private var passages: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let r = request {
                if r.paused { Text(session.localized("project.ask.paused")).font(.scaled(size: 13)).foregroundStyle(theme.ink) }
                if r.on, let next = session.moment(r.next_at) { Text(session.localized("project.when.next", next)).font(.scaled(size: 14)).foregroundStyle(theme.ink) }
                if let last = session.moment(r.last_at) {
                    Text(session.localized("project.when.last", last)).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                    if r.last_ok == false { Text(session.localized("project.ask.failed")).font(.scaled(size: 13)).foregroundStyle(.red) }
                    let said = r.last_ok == true && r.last_said.isEmpty ? session.localized("project.ask.nothing") : r.last_said
                    if !said.isEmpty { Text(said).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).textSelection(.enabled) }
                }
                if let c = r.conversation_id { row("project.ask.open", icon: "bubble.left") { dismiss(); onOpen(c) } }
            }
            row("project.ask.now", icon: "play") {
                act { if await save(), let saved, let c = await store.askNow(saved, of: project) { dismiss(); onOpen(c) } else { failed = true } }
            }
            .disabled(!ready)
            if saved != nil { row("project.ask.delete", icon: "trash") { deleting = true } }
        }
    }

    private func row(_ key: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(session.localized(key), systemImage: icon).font(.scaled(size: 14)).foregroundStyle(accent.legible(onDark: theme.isDark))
                .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(busy)
    }

    private func save() async -> Bool {
        if let r = request, r.text == words, r.plan == choice.plan, r.on == on { return true }
        guard let r = await store.saveRequest(words, choice.plan, on: on, request: saved, of: project) else { failed = true; return false }
        saved = r.id
        return true
    }
    private func act(_ work: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true; failed = false
        Task { await work(); busy = false }
    }
}

// MARK: - What goes in the folder

/// The documents of the library that belong in the project's folder: ticked,
/// they go there; the others stay where they are.
private struct ProjectGatherSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let accent: Color

    private struct Kinds: Encodable { let kinds: [String] }
    private struct Move: Encodable { let items: [String]; let skip: [String] }
    private struct Nothing: Encodable {}
    private struct Undone: Decodable { let left: [String] }

    @State private var found: ProjectGathering?
    @State private var off: Set<String> = []
    @State private var showKinds = false
    @State private var asking = false
    @State private var busy = false
    @State private var notice: String?
    /// The move just made: said on a page of its own, where it can be undone.
    @State private var did: ProjectGathered?
    @State private var askingUndo = false
    private var going: [ProjectGathering.Item] { (found?.items ?? []).filter { !off.contains($0.id) } }

    var body: some View {
        NavigationStack {
            Group { if let did { done(did) } else { choices } }
            .overlay { if busy || (found == nil && notice == nil) { ProgressView() } }
            .disabled(busy)
            .navigationTitle(session.localized("project.gather.title"))
            .scrollContentBackground(.hidden).background(theme.surface)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(session.localized("common.close")) { dismiss() }.disabled(busy) } }
        }
        .presentationBackground(theme.surface)
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 560, minHeight: 460, idealHeight: 680)
        #endif
        .interactiveDismissDisabled(busy)
        .confirmationDialog(session.localized("project.gather.confirm", going.reduce(0) { $0 + $1.files }, project.folder?.name ?? project.name), isPresented: $asking, titleVisibility: .visible) {
            Button(session.localized("project.gather.do")) { move() }
        }
        .confirmationDialog(session.localized("library.undo_confirm"), isPresented: $askingUndo, titleVisibility: .visible) {
            Button(session.localized("library.undo")) { undo() }
        }
        .task { await call { take(try await $0.get("/api/projects/\(project.id)/gather", token: $1)) } }
    }

    private func done(_ did: ProjectGathered) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(session.localized("project.gather.done", did.files)).font(.scaled(size: 22, design: .serif)).foregroundStyle(theme.ink)
                Text(session.localized("project.gather.done.where", project.folder?.name ?? project.name)).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                if !did.left.isEmpty { Text(session.localized("project.gather.left", did.left.joined(separator: ", "))).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
                if let notice { Text(notice).font(.scaled(size: 13)).foregroundStyle(theme.ink) }
                #if os(macOS)
                if let here = project.folder?.here {
                    step("project.gather.open", icon: "folder") { if !NSWorkspace.shared.open(here) { notice = session.localized("project.failed") } }
                }
                #endif
                if found?.items.isEmpty == false { step("project.gather.rest", icon: "list.bullet") { self.did = nil; notice = nil } }
                if did.batch != nil { step("library.undo", icon: "arrow.uturn.backward") { askingUndo = true } }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
    }
    private func step(_ key: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(session.localized(key), systemImage: icon).font(.scaled(size: 15)).foregroundStyle(accent.legible(onDark: theme.isDark))
                .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var choices: some View {
        List {
            if let notice { Text(notice).font(.scaled(size: 13)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true) }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.localized("project.gather.what", project.folder?.name ?? project.name))
                    if let who = project.folder?.sharedWith, !who.isEmpty {
                        Label(session.localized("project.gather.shared", who.joined(separator: ", ")), systemImage: "person.2").foregroundStyle(theme.ink)
                    }
                    if found?.reading == false { Text(session.localized("project.gather.reading_off")).foregroundStyle(theme.ink) }
                }
                .font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
            if let found, !found.kinds.isEmpty { kinds(found.kinds) }
            if let found, found.kinds.contains(where: \.on) {
                if found.items.isEmpty {
                    Text(session.localized("project.gather.nothing")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
                }
                list("project.gather.folders", found.items.filter(\.isFolder), what: "project.gather.folders.what")
                list("project.gather.files", found.items.filter { !$0.isFolder }, what: "project.gather.files.what")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !going.isEmpty {
                Button { asking = true } label: {
                    Text(session.localized("project.gather.move", going.reduce(0) { $0 + $1.files }))
                        .font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.surface)
                        .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(44))
                        .background(theme.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain).disabled(busy).padding(.horizontal, 16).padding(.vertical, 10).background(theme.surface)
            }
        }
    }

    /// Kinds with nothing left outside the folder are not listed.
    private func kinds(_ every: [ProjectGathering.Kind]) -> some View {
        let all = every.filter { $0.count > 0 }
        return Section {
            Button { withAnimation(.easeInOut(duration: 0.18)) { showKinds.toggle() } } label: {
                HStack {
                    let on = all.filter(\.on)
                    Text(on.isEmpty ? session.localized("project.gather.choose") : on.map(\.name).joined(separator: ", "))
                        .font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(showKinds ? nil : 2)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").rotationEffect(.degrees(showKinds ? 90 : 0)).font(.scaled(size: 11, weight: .semibold)).foregroundStyle(theme.inkMute)
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            let accounts = all.filter(\.accounting)
            if !accounts.isEmpty, every.allSatisfy({ !$0.on }) {
                Button(session.localized("project.gather.accounts")) { choose(accounts.map(\.kind)) }.font(.scaled(size: 14)).buttonStyle(.borderless)
            }
            if showKinds {
                Text(session.localized("project.gather.elsewhere")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                ForEach(all) { k in
                    Button { choose(every.filter { $0.kind == k.kind ? !$0.on : $0.on }.map(\.kind)) } label: {
                        HStack(spacing: 10) {
                            mark(k.on)
                            Text(k.name).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                            Spacer(minLength: 6)
                            Text("\(k.count)").font(.scaled(size: 12, design: .monospaced)).foregroundStyle(theme.inkMute)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(k.on ? .isSelected : [])
                }
            }
        } header: { Text(session.localized("project.gather.kinds")) }
    }

    @ViewBuilder
    private func list(_ title: String, _ items: [ProjectGathering.Item], what: String) -> some View {
        if !items.isEmpty {
            Section(session.localized(title)) {
                Text(session.localized(what)).font(.scaled(size: 12)).foregroundStyle(theme.inkMute).fixedSize(horizontal: false, vertical: true)
                ForEach(items) { x in
                    let on = !off.contains(x.id)
                    Button { if on { off.insert(x.id) } else { off.remove(x.id) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            mark(on)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(x.name).font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(2).truncationMode(.middle)
                                Text(x.path.isEmpty ? session.localized("library.top") : x.path.joined(separator: " › ")).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute).lineLimit(2).truncationMode(.head)
                                ForEach(notes(x), id: \.self) { Text($0).font(.scaled(size: 11.5)).foregroundStyle(theme.inkSoft) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
    private func notes(_ x: ProjectGathering.Item) -> [String] {
        var out = x.isFolder ? [session.localized("project.gather.count", x.files, x.matching)] : [x.what]
        if !x.others.isEmpty { out.append(session.localized("project.gather.also", x.others.map { "\($0.name) (\($0.count))" }.joined(separator: ", "))) }
        if x.isFolder, x.unread > 0 { out.append(session.localized("project.gather.unread", x.unread)) }
        if x.copy { out.append(session.localized("project.gather.copy")) }
        return out
    }
    private func mark(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.scaled(size: 17))
            .foregroundStyle(on ? accent.legible(onDark: theme.isDark) : theme.inkMute).frame(width: 22)
    }

    /// A list just come: what was left aside before, and spare copies, are not
    /// ticked; what the member unticked in this one stays so.
    private func take(_ g: ProjectGathering) {
        let before = Set((found?.items ?? []).map(\.id))
        for x in g.items where !before.contains(x.id) && (x.skipped || x.copy) { off.insert(x.id) }
        found = g
    }
    private func choose(_ kinds: [String]) {
        run { take(try await $0.put("/api/projects/\(project.id)/gather", body: Kinds(kinds: kinds), token: $1)) }
    }
    private func move() {
        let items = going.map(\.id), skip = (found?.items ?? []).map(\.id).filter(off.contains)
        run {
            did = try await $0.post("/api/projects/\(project.id)/gather/move", body: Move(items: items, skip: skip), token: $1)
            take(try await $0.get("/api/projects/\(project.id)/gather", token: $1))
        }
    }
    private func undo() {
        guard let batch = did?.batch else { return }
        run {
            let r: Undone = try await $0.post("/api/files/arrangements/\(batch)/undo", body: Nothing(), token: $1)
            did = nil
            notice = r.left.isEmpty ? session.localized("project.gather.undone") : session.localized("library.undo_left", r.left.prefix(8).joined(separator: ", "))
            take(try await $0.get("/api/projects/\(project.id)/gather", token: $1))
        }
    }
    private func run(_ f: @escaping (APIClient, String?) async throws -> Void) {
        guard !busy else { return }
        busy = true; notice = nil
        Task { await call(f); busy = false }
    }
    private func call(_ f: (APIClient, String?) async throws -> Void) async {
        guard let url = session.serverURL else { return }
        do { try await f(APIClient(baseURL: url), session.tokenForActiveUser) } catch is CancellationError {} catch { notice = session.libraryWords(error) }
    }
}

// MARK: - The editor

struct ProjectEditor: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Project
    @State private var ctx: ComposerStore
    @State private var showAdd = false
    @State private var showKnow: Bool
    @State private var saving = false
    @State private var failed = false
    let onSaved: (Project) -> Void

    init(draft: Project, session: SessionStore, onSaved: @escaping (Project) -> Void) {
        // One text about the project: a result written apart, by an earlier app
        // or in a suggestion, joins what Maurice should know and is saved there.
        var draft = draft
        draft.instructions = [draft.goal, draft.instructions].filter { !$0.isEmpty }.joined(separator: "\n\n")
        draft.goal = ""
        _draft = State(initialValue: draft)
        _showKnow = State(initialValue: !draft.instructions.isEmpty)
        let ctx = ComposerStore(session: session)
        ctx.items = draft.contextItems
        ctx.followsLinks = true
        _ctx = State(initialValue: ctx)
        self.onSaved = onSaved
    }

    private var accent: Color { session.activeDeviceUser?.color ?? .blue }
    private var canSave: Bool { !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    field("project.name", hint: "project.name.hint", text: $draft.name, lines: 1...2)
                    if showKnow {
                        field("project.instructions", hint: "project.instructions.hint", text: $draft.instructions, lines: 4...14)
                    } else {
                        Button { withAnimation(.easeInOut(duration: 0.18)) { showKnow = true } } label: {
                            HStack(spacing: 6) {
                                label("project.instructions")
                                Image(systemName: "chevron.right").font(.scaled(size: 10, weight: .semibold)).foregroundStyle(theme.inkMute)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        label("project.documents")
                        Text(session.localized("project.documents.hint")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                            .fixedSize(horizontal: false, vertical: true)
                        ContextTray(accent: accent, onAddMore: { showAdd = true }).environment(ctx)
                        noteUses
                    }
                    if failed { Text(session.localized("project.failed")).font(.scaled(size: 12)).foregroundStyle(.red) }
                }
                .padding(18)
            }
            .background(theme.surface)
            .navigationTitle(session.localized(draft.rawId == nil ? "projects.new" : "project.kicker"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized("common.cancel")) { dismiss() }.tint(theme.ink)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(session.localized(draft.rawId == nil ? "common.create" : "common.save")) { save() }.disabled(!canSave)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 520, idealHeight: 680)
        #endif
        .interactiveDismissDisabled(saving)
        .task { await ctx.reweigh() }
        .sheet(isPresented: $showAdd) {
            AddContextSheet(accent: accent)
                .environment(ctx)
                .environment(\.mauriceTheme, theme)
        }
    }

    /// Which notes its actions alone may read, and no conversation carries.
    @ViewBuilder private var noteUses: some View {
        let notes = ctx.items.filter { ($0.type == .note || $0.type == .notetype) && !$0.filed }
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                label("project.sources.actions_only")
                Text(session.localized("project.sources.actions_only.hint")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(notes) { item in
                    Toggle(isOn: Binding(
                        get: { ctx.items.first { $0.id == item.id }?.actionsOnly ?? false },
                        set: { on in
                            guard let i = ctx.items.firstIndex(where: { $0.id == item.id }) else { return }
                            ctx.items[i].actionsOnly = on
                            Task { await ctx.reweigh() }
                        }
                    )) { Text(item.title).font(.scaled(size: 15)).foregroundStyle(theme.ink).lineLimit(1) }
                    .tint(accent)
                }
            }
            .padding(.top, 10)
        }
    }

    private func label(_ key: String) -> some View {
        Text(session.localized(key))
            .font(.scaled(size: 10, design: .monospaced)).tracking(1.1).textCase(.uppercase).foregroundStyle(theme.inkMute)
    }

    private func field(_ key: String, hint: String, text: Binding<String>, lines: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(key)
            TextField(session.localized(hint), text: text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(lines)
                .font(.scaled(size: 15)).foregroundStyle(theme.ink)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.bg))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.rule, lineWidth: 0.5))
                .accessibilityLabel(session.localized(key))
        }
    }

    private func save() {
        saving = true; failed = false
        Task {
            // Untouched, the sources stay as they were chosen: what was linked
            // since is still said to have come in.
            let same = draft.rawId != nil && NSArray(array: ctx.items.map { $0.payload() }).isEqual(to: draft.contextItems.map { $0.payload() })
            if let saved = await store.save(draft, context: same ? nil : ctx.items) {
                onSaved(saved)
                dismiss()
            } else {
                failed = true
                saving = false
            }
        }
    }
}
