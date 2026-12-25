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
        Image(systemName: finished ? "checkmark" : "flag")
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(Circle().fill(ink.opacity(0.14)))
            .overlay(Circle().strokeBorder(theme.ruleHard, lineWidth: 0.5))
    }
}

/// The project the open conversation is in, beside the themes' marks; a tap
/// opens its page.
struct ProjectPastille: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    let project: Project
    var size: CGFloat = 30

    var body: some View {
        Button { store.page = project } label: { ProjectMark(size: size, finished: project.state == .done).contentShape(Circle()) }
            .buttonStyle(.plain)
            .help(String(format: session.localized("project.pastille"), project.name))
            .accessibilityLabel(String(format: session.localized("project.pastille"), project.name))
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
                Label(session.localized("project.file_in"), systemImage: "flag")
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
    private let shown = 5

    var body: some View {
        if store.available {
            SidebarSectionHead(label: session.localized("projects.title"),
                               count: store.active.count, expanded: expanded,
                               onToggle: { withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() } })
            if expanded {
                VStack(spacing: 1) {
                    ForEach(store.active.prefix(shown)) { p in
                        row(p.name, icon: "flag") { store.page = p }
                    }
                    if !store.suggested.isEmpty {
                        row(String(format: session.localized("projects.suggested_count"), store.suggested.count), icon: "sparkles", quiet: true) { store.showList = true }
                    } else if !store.finished.isEmpty || store.active.count > shown {
                        row(session.localized("projects.all"), icon: "ellipsis", quiet: true) { store.showList = true }
                    }
                    row(session.localized("projects.new"), icon: "plus", quiet: true) { store.draft = Project() }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
    }

    private func row(_ label: String, icon: String, quiet: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.scaled(size: 13, weight: .medium))
                    .foregroundStyle(quiet ? theme.inkMute : (session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark))
                    .frame(width: 26)
                Text(label)
                    .font(.scaled(size: 16))
                    .foregroundStyle(quiet ? theme.inkSoft : theme.ink)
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

// MARK: - The list

struct ProjectsListSheet: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    var onOpen: () -> Void = {}

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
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
    @State private var editing = false
    @State private var confirmDelete = false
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
                    if project.state == .done {
                        Label(session.localized("project.is_done"), systemImage: "checkmark")
                            .font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                actions
                if failed {
                    Text(session.localized("project.failed")).font(.scaled(size: 12)).foregroundStyle(.red)
                }

                if !project.instructions.isEmpty {
                    block("project.instructions") {
                        Text(project.instructions).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !project.contextItems.isEmpty {
                    block("project.documents") {
                        ForEach(project.contextItems) { item in
                            Label(item.title, systemImage: symbol(item.type))
                                .font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(1)
                        }
                    }
                }
                block("project.conversations") { conversationRows }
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
                        Button { editing = true } label: { Label(session.localized("project.edit"), systemImage: "pencil") }
                        if project.state == .done {
                            Button { set(.active) } label: { Label(session.localized("project.resume"), systemImage: "arrow.uturn.backward") }
                        } else {
                            Button { set(.done) } label: { Label(session.localized("project.finish"), systemImage: "checkmark") }
                        }
                        Button(role: .destructive) { confirmDelete = true } label: { Label(session.localized("project.delete"), systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel(session.localized("project.actions"))
                }
            }
        }
        .sheet(isPresented: $editing) {
            ProjectEditor(draft: project, session: session) { project = $0 }
                .environment(\.mauriceTheme, theme)
        }
        .alert(session.localized("project.delete.title"), isPresented: $confirmDelete) {
            Button(session.localized("project.delete"), role: .destructive) {
                Task { if await store.delete(project) { onClose() } else { failed = true } }
            }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { Text(session.localized("project.delete.message")) }
        .task { await reload() }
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
        gardens.openGardenId = nil
        onClose()
        onOpen()
    }

    private func reload() async {
        guard let id = project.rawId else { return }
        conversations = await store.conversations(of: id) ?? conversations ?? []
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
        }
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
    @State private var saving = false
    @State private var failed = false
    let onSaved: (Project) -> Void

    init(draft: Project, session: SessionStore, onSaved: @escaping (Project) -> Void) {
        _draft = State(initialValue: draft)
        let ctx = ComposerStore(session: session)
        ctx.items = draft.contextItems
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
                    field("project.goal", hint: "project.goal.hint", text: $draft.goal, lines: 2...5)
                    field("project.instructions", hint: "project.instructions.hint", text: $draft.instructions, lines: 4...14)
                    VStack(alignment: .leading, spacing: 6) {
                        label("project.documents")
                        Text(session.localized("project.documents.hint")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                            .fixedSize(horizontal: false, vertical: true)
                        ContextTray(accent: accent, onAddMore: { showAdd = true }).environment(ctx)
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
            if let saved = await store.save(draft, context: ctx.items) {
                onSaved(saved)
                dismiss()
            } else {
                failed = true
                saving = false
            }
        }
    }
}
