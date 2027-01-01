import SwiftUI

// MARK: - Notes in the side column's place
//
// A set of notes, or a project's: a way back, a search field and the list. The
// conversation stays where it is and notes open beside it, one after another.

struct NotesColumn: View {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(ProjectsStore.self) private var projects
    @Environment(ChatService.self) private var chat
    @Environment(\.mauriceTheme) private var theme
    let place: ColumnPlace
    /// Brings the main pane forward, on a phone.
    let onShow: () -> Void

    @State private var query = ""
    /// Only the notes of this type (its key); nil: all.
    @State private var kind: String?
    @FocusState private var searching: Bool
    @State private var webThemes: [WebTheme] = []
    @State private var accessNote: ServerGardenNote?
    @State private var showTrash = false
    /// Remembered across launches: whoever sorts by title means it.
    @AppStorage("maurice.garden.sort") private var sortRaw = GardenSort.defaultChoice.rawValue
    private var sort: GardenSort { GardenSort(rawValue: sortRaw) ?? .defaultChoice }

    private struct WebTheme: Decodable, Identifiable { let id: String; let name: String }
    private struct WebThemes: Decodable { let themes: [WebTheme] }

    private var garden: ServerGarden? { if case .set(let id) = place { return gardens.garden(id) } else { return nil } }
    private var project: Project? { projects.project(place.projectId) }

    private var all: [ServerGardenNote] {
        let found = garden.map(gardens.entries) ?? gardens.notes(project?.notes ?? [])
        switch sort {
        case .recent: return found.sorted { ($0.updated_at ?? "", $0.id) > ($1.updated_at ?? "", $1.id) }
        case .title: return found.sorted {
            let c = $0.title.localizedCaseInsensitiveCompare($1.title)
            return c == .orderedSame ? $0.id < $1.id : c == .orderedAscending
        }
        }
    }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces), whole = all
        let types = GardensStore.types(in: whole), only = types.first { noteTypeKey($0) == kind }
        let all = only == nil ? whole : whole.filter { $0.type.map(noteTypeKey) == kind }
        let shown = q.isEmpty ? all : all.filter { $0.title.localizedStandardContains(q) || $0.slug.localizedStandardContains(q) }
        VStack(alignment: .leading, spacing: 0) {
            ColumnBack(action: leave)
            head(only)
            field
            if !types.isEmpty { kinds(types, of: whole, only: only) }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(shown) { n in row(n) }
                    if shown.isEmpty {
                        Text(session.localized(!q.isEmpty ? "gardens.no_match" : garden == nil ? "project.notes.empty" : garden?.mine == true ? "gardens.sidebar.empty" : "gardens.empty"))
                            .font(.scaled(size: SidebarMetrics.child)).foregroundStyle(theme.inkMute)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 16)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await gardens.load(); await projects.load() }
            #endif
            .fadesAtFoot()
        }
        #if os(iOS)
        .safeAreaInset(edge: .bottom, spacing: 0) { SectionBar().padding(.bottom, Platform.isPad ? 10 : 4) }
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Its last note moved on, or the project was finished elsewhere.
        .onChange(of: garden == nil && project == nil && (place.projectId == nil || projects.available)) { _, gone in if gone { leave() } }
        .task { await loadWebThemes() }
        .sheet(isPresented: $showTrash) {
            NoteTrashSheet().environment(session).environment(gardens).environment(\.mauriceTheme, theme)
        }
        .sheet(item: $accessNote) { note in
            NoteAccessSheet(note: note).environment(session).environment(gardens).environment(\.mauriceTheme, theme)
        }
    }

    private func leave() {
        searching = false
        withAnimation(.easeOut(duration: 0.22)) { gardens.column = place.parent }
    }

    /// What the notes are, to see one kind at a time.
    private func kinds(_ types: [String], of notes: [ServerGardenNote], only: String?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                pill(session.localized("note.type.all"), on: only == nil) { kind = nil }
                ForEach(types, id: \.self) { t in
                    let n = notes.count { $0.type.map(noteTypeKey) == noteTypeKey(t) }
                    pill("\(noteTypeLabel(t))  \(n)", on: only == t) { kind = only == t ? nil : noteTypeKey(t) }
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 8)
    }
    private func pill(_ title: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(title).font(.scaled(size: SidebarMetrics.child - 1, weight: .medium)).lineLimit(1)
                .foregroundStyle(on ? theme.bg : theme.inkSoft)
                .padding(.horizontal, 11).frame(minHeight: TypeScale.scaled(30))
                .background(on ? theme.ink : theme.ink.opacity(0.07), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func head(_ only: String?) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: garden == nil ? "folder" : "note.text").font(.scaled(size: SidebarMetrics.head - 3, weight: .medium))
                Text(garden.map(gardens.title) ?? project?.name ?? "").font(.scaled(size: SidebarMetrics.head, weight: .bold)).lineLimit(2)
                if let garden, !garden.mine {
                    AvatarStack(participants: gardens.others(of: garden), serverBase: session.serverURL, size: SidebarMetrics.avatar, ring: theme.surfaceAlt, max: 2).fixedSize()
                }
            }
            .foregroundStyle(theme.ink)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            // A project's note is one of the member's own.
            if gardens.canWrite, let into = garden ?? gardens.gardens.first(where: \.mine) {
                SidebarPlus(label: session.localized("gardens.new_note"), strong: true) {
                    gardens.writingFor = project?.rawId
                    gardens.writingType = only ?? project?.contextItems.first { $0.type == .notetype }?.rawId
                    gardens.writingIn = into
                }
            }
            more
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.top, 4)
    }

    private var more: some View {
        Menu {
            Picker(session.localized("sort.menu"), selection: Binding(get: { sort }, set: { sortRaw = $0.rawValue })) {
                ForEach(GardenSort.allCases, id: \.self) { Text(session.localized($0.labelKey)).tag($0) }
            }
            .pickerStyle(.inline)
            if let garden {
                if webThemes.count > 1 {
                    Picker(session.localized("gardens.webtheme"), selection: Binding(get: { gardens.themeId(of: garden) }, set: { id in Task { await gardens.setTheme(id, for: garden) } })) {
                        ForEach(webThemes) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                }
                Button { gardens.browseGarden(garden) } label: { Label(session.localized("gardens.browse_garden"), systemImage: "safari") }
                if garden.mine, let n = gardens.trash, n > 0 {
                    Button { showTrash = true } label: { Label("\(session.localized("trash.title")) (\(n))", systemImage: "trash") }
                }
            } else if let project {
                Button { projects.page = project } label: { Label(session.localized("project.sidebar.page"), systemImage: "gearshape") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.scaled(size: SidebarMetrics.glyph + 2, weight: .medium)).foregroundStyle(theme.ink)
                .frame(width: TypeScale.scaled(SidebarMetrics.hit), height: TypeScale.scaled(SidebarMetrics.hit))
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(session.localized("note.more"))
    }

    private var field: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.scaled(size: 13, weight: .medium)).foregroundStyle(theme.inkMute)
            TextField(session.localized("gardens.search"), text: $query)
                .textFieldStyle(.plain).font(.scaled(size: SidebarMetrics.row - 1)).foregroundStyle(theme.ink)
                .focused($searching)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never).submitLabel(.search)
                #else
                .onExitCommand { query = ""; searching = false }
                #endif
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.scaled(size: 15)).foregroundStyle(theme.inkMute)
                        .frame(width: SidebarMetrics.hit, height: SidebarMetrics.hit).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(session.localized("sidebar.search_clear"))
            }
        }
        .padding(.leading, 11).padding(.trailing, query.isEmpty ? 11 : 0)
        .frame(minHeight: SidebarMetrics.rowHeight + 2)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(theme.ruleHard, lineWidth: 0.5))
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 8)
    }

    private func row(_ n: ServerGardenNote) -> some View {
        let here = (gardens.openNote ?? chat.besideNote)?.id == n.id
        return Button {
            searching = false
            if gardens.open(n) { onShow() }
        } label: {
            HStack(spacing: 6) {
                Text(n.title).font(.scaled(size: SidebarMetrics.row)).foregroundStyle(theme.ink).lineLimit(1)
                Spacer(minLength: 4)
                // Written by Maurice in the night, and not reviewed yet.
                if n.isUnreviewed {
                    Image(systemName: "moon.stars").font(.scaled(size: SidebarMetrics.glyph - 1)).foregroundStyle(theme.inkSoft)
                        .help(session.localized("gardens.unreviewed.help")).accessibilityLabel(session.localized("gardens.unreviewed"))
                }
                // A post and its translation often have the same title.
                if n.isPost { Text(n.locale.uppercased()).font(.scaled(size: 11, weight: .medium)).foregroundStyle(theme.inkMute) }
                // Among all of the member's: someone else reads this one.
                if garden?.mine != false, gardens.isShared(n) {
                    Image(systemName: "person.2").font(.scaled(size: SidebarMetrics.glyph - 1)).foregroundStyle(theme.inkSoft)
                        .accessibilityLabel(session.localized("gardens.shared"))
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(SidebarMetrics.rowHeight), alignment: .leading)
            .background(here ? theme.ink.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(here ? .isSelected : [])
        .noteMenu(n) { accessNote = n }
    }

    private func loadWebThemes() async {
        guard garden != nil, let url = session.serverURL else { return }
        if let r: WebThemes = try? await APIClient(baseURL: url).get("/api/web-themes", token: session.tokenForActiveUser) { webThemes = r.themes }
    }
}

/// The projects a note of the member's can be in, those it is in ticked.
struct NoteFilingMenu: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    let note: ServerGardenNote

    var body: some View {
        let choices = store.active.filter { $0.notes != nil }
        if note.isNote, note.owner_id == session.activeUserId, !choices.isEmpty {
            Menu {
                ForEach(choices) { p in
                    let there = p.notes?.contains(note.slug) == true
                    Button { Task { await store.file(note.slug, in: p, !there) } } label: {
                        if there { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                    }
                }
            } label: { Label(session.localized("project.file_in"), systemImage: "folder") }
        }
    }
}
