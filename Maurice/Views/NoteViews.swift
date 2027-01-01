import SwiftUI

// ── A note, in the app ──────────────────────────────────────────
//
// A note opens where the conversation stands: read first, changed with the
// pencil, shared from the button beside it (server: routes/gardens.ts). Fiches
// and cards still open in the browser: they are pages, not one text.

struct NoteContent: Decodable, Equatable {
    let owner_id: String
    let slug: String
    let title: String
    let locale: String
    let text: String
    /// Which state of the note this is; a change says the one it began from.
    let version: String
}

struct NoteResponse: Decodable {
    let note: NoteContent
    let is_owner: Bool
    let can_write: Bool
    let members: [ServerGardenMember]
}

/// What was typed and not saved yet. Kept by the store, so that looking at a
/// conversation in between loses nothing.
struct NoteDraft {
    var title: String
    var text: String
    var base: String
}

struct NotePageView: View {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var hSize
    #endif
    let note: ServerGardenNote
    /// Next to the conversation rather than in its place (NoteBesideViews).
    var beside = false
    var onOpenSidebar: () -> Void = {}
    var onToggleSidebar: () -> Void = {}

    @Environment(ChatService.self) private var chat
    @State private var loaded: NoteResponse?
    @State private var failure: String?
    @State private var saving = false
    @State private var notice: String?
    @State private var stale: NoteResponse?
    @State private var sharing = false
    @State private var confirmDrop = false
    @FocusState private var writing: Bool

    private var draft: NoteDraft? { gardens.drafts[note.id] }
    private var editing: Bool { draft != nil }
    private var accent: Color { (session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark) }
    private var changed: Bool {
        guard let draft, let now = loaded?.note else { return false }
        return draft.title != now.title || draft.text != now.text
    }
    private var others: [ServerGardenMember] { (loaded?.members ?? []).filter { $0.member_id != session.activeUserId } }

    var body: some View {
        VStack(spacing: 0) {
            if !barInWindow { bar }
            if let latest = proposal, !editing { proposalBand(latest) }
            if let notice {
                Text(notice).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.vertical, 9)
                    .background(theme.surfaceAlt)
            }
            if editing { editor } else { reader }
        }
        .background(theme.bg)
        .modifier(PageBar(on: barInWindow, column: beside, leading: { leading }, trailing: { trailing }))
        // Not `.task`: on a phone the pane is taken down and put back while it
        // slides in, and the reading would be cancelled on the way.
        .onAppear { Task { await load() } }
        // Maurice wrote in it, or a change was undone: read it again.
        .onChange(of: chat.aboutNote) { _, now in
            guard now?.isAbout(note) == true else { return }
            Task { await load(); if loaded?.note.title != note.title { await gardens.load() } }
        }
        .sheet(isPresented: $sharing, onDismiss: { Task { await load() } }) {
            NoteAccessSheet(note: note)
                .environment(session).environment(gardens).environment(\.mauriceTheme, theme)
        }
        .alert(session.localized("note.drop_changes"), isPresented: $confirmDrop) {
            Button(session.localized("gardens.new_note.drop_yes"), role: .destructive) { stop() }
            Button(session.localized("common.cancel"), role: .cancel) {}
        }
        // Someone else saved it first: neither text goes without a word.
        .alert(session.localized("note.stale"), isPresented: Binding(get: { stale != nil }, set: { if !$0 { stale = nil } })) {
            Button(session.localized("note.stale.mine")) {
                guard let theirs = stale else { return }
                gardens.drafts[note.id]?.base = theirs.note.version
                stale = nil
                save()
            }
            Button(session.localized("note.stale.theirs"), role: .destructive) {
                if let theirs = stale { loaded = theirs }
                stale = nil
                stop()
            }
            Button(session.localized("common.cancel"), role: .cancel) { stale = nil }
        } message: { Text(session.localized("note.stale.body")) }
    }

    // MARK: The bar

    /// On the Mac always in the window's own bar, level with its buttons: a
    /// row of ours below it left an empty band above the note. On an iPad,
    /// when the note fills the pane.
    private var barInWindow: Bool {
        #if os(macOS)
        true
        #else
        !beside && Platform.isPad
        #endif
    }

    private var bar: some View {
        HStack(spacing: 10) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
        .modifier(TrafficLightRoom(on: !beside))
    }

    @ViewBuilder private var leading: some View {
        if editing {
            Button(session.localized("common.cancel")) { if changed { confirmDrop = true } else { stop() } }
                .buttonStyle(.plain).foregroundStyle(theme.ink).font(.scaled(size: 16))
                .frame(minHeight: 40).disabled(saving)
        } else if beside {
            EmptyView()
        } else {
            HStack(spacing: 8) {
                #if os(iOS)
                if Platform.isPad { SidebarToggle(action: onToggleSidebar) }
                #endif
                back
            }
        }
    }

    @ViewBuilder private var back: some View {
        if chat.besideNote?.id == note.id {
            // Enlarged from beside the conversation: back there.
            round("arrow.down.right.and.arrow.up.left", "note.beside.reduce") { gardens.openNote = nil }
        } else {
            #if os(iOS)
            if !Platform.isPad {
                round("chevron.left", "note.back") { onOpenSidebar() }
            }
            #endif
        }
    }

    @ViewBuilder private var trailing: some View {
        if editing {
            Button(session.localized("common.save"), action: save)
                .buttonStyle(.plain).font(.scaled(size: 15, weight: .semibold))
                .foregroundStyle(theme.bg)
                .padding(.horizontal, 16).frame(minHeight: 38)
                .background(theme.ink, in: Capsule())
                .opacity(saving || !changed || blankTitle ? 0.4 : 1)
                .disabled(saving || !changed || blankTitle)
        } else {
            HStack(spacing: 8) {
                if loaded?.can_write == true { round("pencil", "note.edit", action: start) }
                if loaded?.is_owner == true, !note.isPost {
                    if beside { round("person.badge.plus", "gardens.share") { sharing = true } } else {
                    Button { sharing = true } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "person.badge.plus").font(.scaled(size: 14, weight: .medium))
                            Text(session.localized("gardens.share")).font(.scaled(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(theme.bg)
                        .padding(.horizontal, 14).frame(minHeight: 38)
                        .background(theme.ink, in: Capsule())
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    }
                }
                Menu {
                    Button { gardens.browseNote(note) } label: { Label(session.localized("note.browser"), systemImage: "safari") }
                    NoteTypeMenu(note: note)
                    if loaded?.is_owner == false {
                        Button { sharing = true } label: { Label(session.localized("gardens.note_access"), systemImage: "person.2") }
                    }
                    if gardens.mayDelete(note) {
                        Divider()
                        Button(role: .destructive) { gardens.deleting = note } label: { Label(session.localized("note.delete"), systemImage: "trash") }
                    }
                } label: { disc("ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(session.localized("note.more"))
                if beside {
                    if !inSheet { round("arrow.up.left.and.arrow.down.right", "note.beside.expand") { gardens.openNote = note } }
                    round("xmark", "common.close") { Task { await chat.closeBeside() } }
                }
            }
        }
    }

    private var blankTitle: Bool { (draft?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func round(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { disc(icon) }
            .buttonStyle(.plain)
            .help(session.localized(label))
            .accessibilityLabel(session.localized(label))
    }
    private func disc(_ icon: String) -> some View {
        Image(systemName: icon).font(.scaled(size: 15, weight: .medium)).foregroundStyle(theme.ink)
            .frame(width: 38, height: 38)
            .background(theme.surface, in: Circle())
            .overlay(Circle().strokeBorder(theme.rule, lineWidth: 0.5))
            .contentShape(Circle())
    }

    // MARK: Reading

    @ViewBuilder private var reader: some View {
        if let now = loaded?.note {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(proposal?.title_after ?? now.title)
                        .font(.scaled(size: 27, weight: .semibold, design: .serif)).foregroundStyle(theme.ink)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    Group {
                        if note.isPost { post } else { Button { sharing = true } label: { audience }.buttonStyle(.plain) }
                    }
                    .padding(.top, 10).padding(.bottom, 20)
                    if let marked {
                        NoteChangesText(before: marked.text_before, after: marked.text_after, showsRemoved: marked.state == "proposed", accent: accent)
                            .environment(\.openURL, OpenURLAction(handler: follow))
                    } else if now.text.isEmpty {
                        Text(session.localized("note.empty")).font(.scaled(size: 16)).foregroundStyle(theme.inkMute)
                    } else {
                        NoteText(text: now.text)
                            .environment(\.openURL, OpenURLAction(handler: follow))
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        } else if let failure {
            VStack(spacing: 14) {
                Text(failure).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).multilineTextAlignment(.center)
                Button(session.localized("note.browser")) { gardens.browseNote(note) }
            }
            .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// A post has no audience of its own: what it is, its language, and
    /// whether the site shows it.
    private var post: some View {
        let now = gardens.note(note.owner_id, note.slug) ?? note
        return HStack(spacing: 8) {
            Image(systemName: now.public == true ? "globe" : "lock").font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
            Text([now.type.map(noteTypeLabel), now.locale.uppercased(), session.localized(now.public == true ? "note.post.public" : "note.post.private")].compactMap { $0 }.joined(separator: " · "))
                .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// Who reads it, in faces and in words.
    private var audience: some View {
        HStack(spacing: 8) {
            if others.isEmpty {
                Image(systemName: "lock").font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
            } else {
                AvatarStack(participants: others.map(\.participant), serverBase: session.serverURL,
                            size: SidebarMetrics.avatar, ring: theme.bg, max: 4)
            }
            Text(others.isEmpty ? session.localized("note.only_you") : gardens.label(among: others.map(\.display_name)))
                .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).lineLimit(1)
            if let type = (gardens.note(note.owner_id, note.slug) ?? note).type {
                Text("· " + noteTypeLabel(type)).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    private func follow(_ url: URL) -> OpenURLAction.Result {
        guard let slug = NoteLinks.slug(url) else { return .systemAction }
        if let target = gardens.linked(slug, from: note) {
            // Beside a conversation, the next note takes this one's place there.
            if beside, target.isNote { Task { await chat.openBeside(target, following: true) } } else { gardens.open(target) }
        }
        else { notice = session.localized("note.link_missing") }
        return .handled
    }

    // MARK: What Maurice changed

    private var latest: ServerNoteState.Latest? {
        guard beside, let about = chat.aboutNote, about.isAbout(note) else { return nil }
        return about.latest
    }
    /// A change that waits for the member's word: others read this note.
    private var proposal: ServerNoteState.Latest? { latest?.state == "proposed" ? latest : nil }
    /// The change to mark in the text: a proposal, or what has just been done —
    /// once the note has been read again with it in.
    private var marked: ServerNoteState.Latest? {
        if let proposal { return proposal }
        guard let latest, latest.id == chat.freshNoteChange, latest.text_after == loaded?.note.text else { return nil }
        return latest
    }

    private func proposalBand(_ p: ServerNoteState.Latest) -> some View {
        HStack(spacing: 10) {
            Text(session.localized("note.beside.proposal")).font(.scaled(size: 13.5)).foregroundStyle(theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(session.localized("note.change.refuse")) { Task { await chat.settleNote(p.id, "refuse") } }
                .buttonStyle(.plain).font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.ink)
                .frame(minHeight: 36).fixedSize()
            Button { Task { await chat.settleNote(p.id, "accept") } } label: {
                Text(session.localized("note.change.accept")).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(theme.bg)
                    .padding(.horizontal, 14).frame(minHeight: 34).background(theme.ink, in: Capsule())
            }
            .buttonStyle(.plain).fixedSize()
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(theme.surfaceAlt)
    }

    private var inSheet: Bool {
        #if os(iOS)
        hSize == .compact
        #else
        false
        #endif
    }

    // MARK: Writing

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(session.localized("gardens.new_note.title"), text: field(\.title), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.scaled(size: 25, weight: .semibold, design: .serif)).foregroundStyle(theme.ink)
                .submitLabel(.next)
                .onSubmit { writing = true }
                .onChange(of: draft?.title ?? "") { _, t in
                    guard t.contains("\n") else { return }
                    gardens.drafts[note.id]?.title = t.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                    writing = true
                }
                .padding(.horizontal, 20).padding(.top, 14)
            TextEditor(text: field(\.text))
                .font(.scaled(size: 17)).foregroundStyle(theme.ink)
                .scrollContentBackground(.hidden)
                .focused($writing)
                .padding(.horizontal, 15).padding(.top, 8)
        }
        .frame(maxWidth: 750)
        .frame(maxWidth: .infinity)
        .disabled(saving)
    }

    private func field(_ key: WritableKeyPath<NoteDraft, String>) -> Binding<String> {
        Binding(get: { gardens.drafts[note.id]?[keyPath: key] ?? "" },
                set: { gardens.drafts[note.id]?[keyPath: key] = $0 })
    }

    private func start() {
        guard let now = loaded?.note else { return }
        notice = nil
        chat.freshNoteChange = nil
        gardens.drafts[note.id] = NoteDraft(title: now.title, text: now.text, base: now.version)
    }
    private func stop() {
        gardens.drafts[note.id] = nil
        notice = nil
    }

    private func load() async {
        switch await gardens.read(note) {
        case .success(let r):
            loaded = r
            failure = nil
            if beside {
                chat.besideWritable = r.can_write
                if !r.can_write, r.is_owner == false { notice = session.localized("note.beside.not_yours") }
            }
        case .failure(let e):
            guard loaded == nil else { return }
            if case APIError.server(let status, _) = e, status == 404 || status == 403 {
                failure = session.localized(status == 404 ? "note.gone" : "note.encrypted")
            } else { failure = session.localized("note.load_failed") }
        }
    }

    private func save() {
        guard let draft, !saving else { return }
        saving = true
        notice = nil
        Task {
            defer { saving = false }
            do {
                loaded = try await gardens.save(note, draft: draft)
                stop()
                await gardens.load()
            } catch APIError.server(409, _) {
                if case .success(let now) = await gardens.read(note) { stale = now }
                else { notice = session.localized("gardens.new_note.failed") }
            } catch APIError.server(403, _) {
                // The right to write went while the text was being typed.
                notice = session.localized("note.read_only")
            } catch {
                notice = session.localized("gardens.new_note.failed")
            }
        }
    }
}

/// The system's bar: the pane's, or the part of the window's above the column
/// the note stands in.
struct PageBar<Leading: View, Trailing: View>: ViewModifier {
    let on: Bool
    /// In the column beside the conversation, whose left has no place of its
    /// own in the window's bar: what leads goes with the rest.
    let column: Bool
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    func body(content: Content) -> some View {
        if on {
            content
                .navigationTitle("")
                #if os(iOS)
                .toolbar(Platform.isPad ? .visible : .hidden, for: .navigationBar)
                .toolbar {
                    if Platform.isPad {
                        ToolbarItem(placement: .topBarLeading) { leading() }.plainGlass()
                        ToolbarItem(placement: .topBarTrailing) { trailing() }.plainGlass()
                    }
                }
                .toolbar(removing: .sidebarToggle)
                .navigationBarBackButtonHidden(Platform.isPad)
                #else
                .toolbar { windowBar }
                #endif
        } else { content }
    }

    #if os(macOS)
    private var actions: some View {
        HStack(spacing: 14) {
            if column { leading() }
            trailing()
        }
    }

    @ToolbarContentBuilder private var windowBar: some ToolbarContent {
        if #available(macOS 26.0, *) {
            if !column { ToolbarItem(placement: .navigation) { leading() }.sharedBackgroundVisibility(.hidden) }
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) { actions }.sharedBackgroundVisibility(.hidden)
        } else {
            if !column { ToolbarItem(placement: .navigation) { leading() } }
            ToolbarItem(placement: .primaryAction) { actions }
        }
    }
    #endif
}

private struct TrafficLightRoom: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.trafficLightInset() } else { content } }
}

/// The question asked before a note goes, wherever it was asked from.
struct NoteDeletion: ViewModifier {
    @Environment(SessionStore.self) private var session
    let gardens: GardensStore
    /// Not while a sheet over this view holds the note: the sheet asks instead,
    /// and a question asked under it would close it and never be seen.
    var on = true

    private func said(_ note: ServerGardenNote) -> String {
        let kept = gardens.trash != nil, shared = gardens.isShared(note)
        return session.localized(kept ? (shared ? "note.delete.shared.trash" : "note.delete.trash") : (shared ? "note.delete.shared" : "note.delete.final"))
    }

    func body(content: Content) -> some View {
        let typing = gardens.typing
        content
            .modifier(NoteTypeName(shown: Binding(get: { on && gardens.typing != nil }, set: { if !$0 { gardens.typing = nil } })) { t in
                if let typing { Task { await gardens.setType(t, of: typing) } }
            })
            .alert(session.localized("note.type.failed"),
                   isPresented: Binding(get: { on && gardens.typeFailed }, set: { gardens.typeFailed = $0 })) {
                Button("OK", role: .cancel) {}
            }
            .alert(session.localized("note.delete.confirm"),
                   isPresented: Binding(get: { on && gardens.deleting != nil }, set: { if !$0 { gardens.deleting = nil } }),
                   presenting: gardens.deleting) { note in
                Button(session.localized("sidebar.delete"), role: .destructive) { Task { await gardens.delete(note) } }
                Button(session.localized("common.cancel"), role: .cancel) {}
            } message: { note in
                Text(note.title + "\n" + said(note))
            }
            .alert(session.localized("note.delete.failed"),
                   isPresented: Binding(get: { on && gardens.deleteFailed }, set: { gardens.deleteFailed = $0 })) {
                Button("OK", role: .cancel) {}
            }
    }
}

// MARK: - The trash

struct TrashedNote: Decodable, Identifiable {
    let id: String
    let title: String
    let days_left: Int
    /// Others were reading it: they will again.
    let shared: Bool
}
struct TrashResponse: Decodable {
    let days: Int
    let notes: [TrashedNote]
}

/// The notes deleted in the last thirty days, to bring back or to let go.
struct NoteTrashSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var held: TrashResponse?
    @State private var busy = false
    @State private var failure: String?
    @State private var dropping: TrashedNote?
    @State private var emptying = false

    private var red: Color { Color(hex: "b3382c").legible(onDark: theme.isDark) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(session.localized("trash.hint", held?.days ?? 30))
                        .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).padding(.bottom, 14)
                    if let failure {
                        Text(failure).font(.scaled(size: 13)).foregroundStyle(red).padding(.bottom, 12)
                    }
                    if let held {
                        if held.notes.isEmpty {
                            Text(session.localized("trash.empty")).font(.scaled(size: 16)).foregroundStyle(theme.inkMute)
                                .frame(maxWidth: .infinity).padding(.top, 40)
                        }
                        ForEach(held.notes) { n in
                            Rectangle().fill(theme.rule).frame(height: 0.5)
                            row(n)
                        }
                        if !held.notes.isEmpty {
                            Rectangle().fill(theme.rule).frame(height: 0.5)
                            Button { emptying = true } label: {
                                Text(session.localized("trash.empty_all")).font(.scaled(size: 15, weight: .medium)).foregroundStyle(red)
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).padding(.top, 10)
                        }
                    } else if failure == nil {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                    }
                }
                .padding(20)
                .disabled(busy)
            }
            .background(theme.surface)
            .navigationTitle(session.localized("trash.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
        #if os(iOS)
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 440, minHeight: 420)
        #endif
        .task { await load() }
        .alert(session.localized("trash.drop.confirm"), isPresented: Binding(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), presenting: dropping) { n in
            Button(session.localized("sidebar.delete"), role: .destructive) { act { await gardens.empty(n) } }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { n in Text(n.title + "\n" + session.localized("note.delete.final")) }
        .alert(session.localized("trash.empty_all.confirm"), isPresented: $emptying) {
            Button(session.localized("trash.empty_all"), role: .destructive) { act { await gardens.empty(nil) } }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { Text(session.localized("trash.empty_all.body")) }
    }

    private func row(_ n: TrashedNote) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(n.title).font(.scaled(size: 16)).foregroundStyle(theme.ink).lineLimit(2)
                HStack(spacing: 5) {
                    if n.shared { Image(systemName: "person.2").font(.scaled(size: 11)) }
                    Text(n.days_left == 1 ? session.localized("trash.day_left") : session.localized("trash.days_left", n.days_left))
                }
                .font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
            }
            Spacer(minLength: 8)
            Button { act { await gardens.restore(n) } } label: {
                Text(session.localized("trash.restore")).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(theme.bg)
                    .padding(.horizontal, 13).frame(minHeight: 34)
                    .background(theme.ink, in: Capsule()).fixedSize()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(session.localized("trash.restore")), \(n.title)")
            Button { dropping = n } label: {
                Image(systemName: "xmark").font(.scaled(size: 13, weight: .medium)).foregroundStyle(theme.inkMute)
                    .frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(session.localized("trash.drop"))
            .accessibilityLabel("\(session.localized("trash.drop")), \(n.title)")
        }
        .frame(minHeight: 62)
    }

    private func load() async {
        if let now = await gardens.trashed() { held = now } else if held == nil { failure = session.localized("note.share.failed") }
    }
    private func act(_ work: @escaping () async -> Bool) {
        busy = true
        failure = nil
        Task {
            if !(await work()) { failure = session.localized("note.share.failed") }
            await load()
            busy = false
        }
    }
}

/// `[[slug|label]]`, the garden's way of naming another note, as a link the
/// app can follow.
enum NoteLinks {
    static let scheme = "maurice-note"
    static func marked(_ text: String) -> String {
        guard text.contains("[["), let re = try? NSRegularExpression(pattern: #"(!?)\[\[([^\]\|#\n]+)(?:#[^\]\|\n]*)?(?:\|([^\]\n]+))?\]\]"#) else { return text }
        var fenced = false
        return text.components(separatedBy: "\n").map { line in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle(); return line }
            if fenced { return line }
            var out = line
            for m in re.matches(in: line, range: NSRange(line.startIndex..., in: line)).reversed() {
                guard let all = Range(m.range, in: line), let name = Range(m.range(at: 2), in: line) else { continue }
                let slug = line[name].trimmingCharacters(in: .whitespaces)
                let label = Range(m.range(at: 3), in: line).map { String(line[$0]) } ?? slug
                guard let to = slug.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_"))) else { continue }
                out.replaceSubrange(all, with: "[\(label)](\(scheme)://\(to))")
            }
            return out
        }.joined(separator: "\n")
    }
    static func slug(_ url: URL) -> String? { url.scheme == scheme ? url.host(percentEncoded: false) : nil }
}

// MARK: - Its text and its pictures

/// A note's text, each picture that has a line to itself drawn where it stands.
struct NoteText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(Self.parts(of: text).enumerated()), id: \.offset) { _, part in
                switch part {
                case .text(let t):
                    ReplyText(markdown: NoteLinks.marked(t))
                        // A block of code that comes first draws its header above its text.
                        .padding(.top, Self.opensWithCode(t) ? TypeScale.scaled(26).rounded() : 0)
                case .picture(let alt, let source): NotePicture(alt: alt, source: source)
                }
            }
        }
    }

    enum Part: Equatable { case text(String), picture(alt: String, source: String) }

    private static func opensWithCode(_ text: String) -> Bool {
        let start = text.drop(while: \.isWhitespace)
        return start.hasPrefix("```") || start.hasPrefix("~~~")
    }

    /// Cut at the lines that hold a picture and nothing else. One in a code
    /// block, a list, a quote or a table stays with its text.
    static func parts(of text: String) -> [Part] {
        guard text.contains("![") else { return [.text(text)] }
        let picture = /^ {0,3}!\[(.*?)\]\(\s*<?([^\s<>]+?)>?(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)\s*$/
        var out: [Part] = [], held: [String] = [], fence: Character?
        func close() {
            if held.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { out.append(.text(held.joined(separator: "\n"))) }
            held = []
        }
        for line in text.components(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if bare.hasPrefix(String(repeating: open, count: 3)) { fence = nil }
            } else if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                fence = bare.first
            } else if let m = line.trimmingCharacters(in: .newlines).wholeMatch(of: picture) {
                close()
                out.append(.picture(alt: String(m.1), source: String(m.2)))
                continue
            }
            held.append(line)
        }
        close()
        return out
    }
}

/// A picture in a note: the household's own, or one at an address of the web.
/// At its size, or the column's when it is wider.
private struct NotePicture: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let alt: String
    let source: String

    private var url: URL? {
        if source.hasPrefix("/"), !source.hasPrefix("//") { return session.serverURL.flatMap { URL(string: $0 + source) } }
        return URL(string: source).flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
    }

    var body: some View {
        if let url {
            SessionImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    ViewThatFits(in: .horizontal) {
                        image
                        image.resizable().scaledToFit()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .accessibilityElement()
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel(alt)
                case .failure: missing
                default: ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
            }
        } else { missing }
    }

    private var missing: some View {
        Label(alt.isEmpty ? L("chat.image_failed") : alt, systemImage: "photo")
            .font(.scaled(size: 14)).foregroundStyle(theme.inkMute)
    }
}

// MARK: - Who reads it

/// Its owner says who reads the note and who may write in it too; the others
/// see who is there, and may leave.
struct NoteAccessSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let note: ServerGardenNote

    @State private var access: NoteAccessResponse?
    @State private var busy: String?
    @State private var failed = false
    @State private var confirmLeave = false

    private var mine: Bool { note.owner_id == session.activeUserId }
    private var ownerName: String { access?.members.first { $0.is_owner }?.display_name ?? note.owner_username }
    /// The owner chooses among the household; anyone else is shown who reads
    /// it, not who it is kept from.
    private var shown: [NoteAccessMember] {
        (access?.members ?? []).filter { mine ? !$0.is_self : $0.tends }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(note.title).font(.scaled(size: 21, weight: .semibold, design: .serif)).foregroundStyle(theme.ink)
                    Text(mine ? session.localized("note.share.hint") : session.localized("gardens.owner_shares_hint", ownerName))
                        .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                        .padding(.top, 6).padding(.bottom, 14)
                    if access == nil, !failed { ProgressView().frame(maxWidth: .infinity, minHeight: 80) }
                    ForEach(shown) { m in
                        Rectangle().fill(theme.rule).frame(height: 0.5)
                        row(m)
                    }
                    if failed {
                        Text(session.localized("note.share.failed")).font(.scaled(size: 13))
                            .foregroundStyle(Color(hex: "b3382c").legible(onDark: theme.isDark)).padding(.top, 12)
                    }
                    if !mine, access != nil {
                        Button { confirmLeave = true } label: {
                            Text(session.localized("gardens.remove_self")).font(.scaled(size: 15, weight: .medium))
                                .foregroundStyle(Color(hex: "b3382c").legible(onDark: theme.isDark))
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.top, 10)
                    }
                }
                .padding(20)
            }
            .background(theme.surface)
            .navigationTitle(session.localized(mine ? "note.share" : "gardens.note_access"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 400, minHeight: 380)
        #endif
        .task { await load() }
        .confirmationDialog(session.localized("gardens.remove_self"), isPresented: $confirmLeave) {
            Button(session.localized("gardens.remove_self_confirm"), role: .destructive) {
                Task {
                    await gardens.leave(note)
                    gardens.openNote = nil
                    dismiss()
                }
            }
        }
    }

    private func row(_ m: NoteAccessMember) -> some View {
        HStack(spacing: 12) {
            UserAvatar(avatarURL: m.avatar_url, serverURL: session.serverURL,
                       initial: String(m.display_name.prefix(1)), color: Color(hex: m.avatar_color), size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.is_self ? "\(m.display_name) (\(session.localized("gardens.you_tag")))" : m.display_name)
                    .font(.scaled(size: 16)).foregroundStyle(theme.ink).lineLimit(1)
                if m.tends {
                    if mine {
                        Menu {
                            Picker("", selection: Binding(get: { m.can_write == true }, set: { set(m, reads: true, writes: $0) })) {
                                Text(session.localized("note.can_read")).tag(false)
                                Text(session.localized("note.can_write")).tag(true)
                            }
                            .pickerStyle(.inline).labelsHidden()
                        } label: {
                            HStack(spacing: 4) {
                                Text(session.localized(m.can_write == true ? "note.can_write" : "note.can_read"))
                                Image(systemName: "chevron.up.chevron.down").font(.scaled(size: 9, weight: .semibold))
                            }
                            .font(.scaled(size: 14))
                            .foregroundStyle((session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark))
                            .frame(minHeight: 28).contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    } else {
                        Text(session.localized(m.can_write == true ? "note.can_write" : "note.can_read"))
                            .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                    }
                }
            }
            Spacer(minLength: 8)
            if mine {
                Toggle(m.display_name, isOn: Binding(get: { m.tends }, set: { set(m, reads: $0, writes: false) }))
                    .labelsHidden().toggleStyle(.switch).tint(Color(hex: "3d8b5a"))
            }
        }
        .frame(minHeight: 62)
        .disabled(busy != nil)
    }

    private func load() async {
        access = await gardens.noteAccess(note)
        failed = access == nil
    }

    private func set(_ m: NoteAccessMember, reads: Bool, writes: Bool) {
        busy = m.member_id
        Task {
            let ok = reads ? await gardens.share(note, with: m.member_id, writes: writes) : await gardens.unshare(note, from: m.member_id)
            // What the server holds is what shows, whether it took it or not.
            await load()
            if !ok { failed = true }
            busy = nil
        }
    }
}
