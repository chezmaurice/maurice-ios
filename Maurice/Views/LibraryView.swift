import QuickLook
import SwiftUI
import UniformTypeIdentifiers

// The member's files and folders, and those others share with them (Settings →
// Library). On the server they are real folders and files; the rules — who may
// do what with a shared item — are the server's, and a refusal is said in words.

struct LibraryFolder: Codable, Identifiable, Equatable {
    let id: String; let parent_id: String?; let name: String
    /// 1 for a folder that is one thing — a program's own, a code repository:
    /// nothing in it is listed, and nothing goes into it.
    var whole: Int? = nil
    /// 1 for a folder Maurice does not read. Nil from a server that reads none.
    var `private`: Int? = nil
    /// Set on what someone else shares.
    var owner_id: String? = nil
    var added_by: String? = nil
}
struct LibraryFile: Codable, Identifiable, Equatable {
    let id: String; let folder_id: String?; let name: String; let kind: String
    let size_bytes: Int; let token_estimate: Int?
    var version: Int? = nil
    var owner_id: String? = nil
    var added_by: String? = nil
}
/// What others share with the member, a share's root having no parent.
struct LibraryShared: Codable, Equatable { var folders: [LibraryFolder]; var files: [LibraryFile] }
struct LibrarySummary: Codable, Equatable { let count: Int; let size_bytes: Int; let quota_bytes: Int }
/// What is attached to conversations, apart from what the member files: a
/// folder with one per conversation, and the files that are provisional there.
struct LibraryAttachments: Codable, Equatable {
    struct Attached: Codable, Equatable { let conversation_id: String? }
    let folder_id: String; let folders: [String: String]; let files: [String: Attached]
}
struct LibraryResponse: Codable, Equatable {
    var folders: [LibraryFolder]; var files: [LibraryFile]; var summary: LibrarySummary
    /// An item's id to the members it is shared with. Nil from a server from
    /// before sharing: neither that nor the trash and the former versions is
    /// offered then.
    var shares: [String: [String]]?
    var shared: LibraryShared?
    var attachments: LibraryAttachments?
    var knowsSharing: Bool { shares != nil }
}

/// A folder or a file, for what is done the same way with both.
struct LibraryItem: Identifiable, Equatable {
    let id: String
    let name: String
    let isFolder: Bool
    /// The folder it is in, as this member sees it.
    let up: String?
    let ownerId: String?
    let addedBy: String?
    var whole = false
    /// Closed to Maurice, itself; nil where that is not on offer.
    var closed: Bool?
    var mine: Bool { ownerId == nil }
    /// Shared as such, not by being in a shared folder.
    var isShareRoot: Bool { !mine && up == nil }

    init(_ f: LibraryFolder) { id = f.id; name = f.name; isFolder = true; up = f.parent_id; ownerId = f.owner_id; addedBy = f.added_by; whole = f.whole == 1; closed = f.private.map { $0 == 1 } }
    init(_ f: LibraryFile) { id = f.id; name = f.name; isFolder = false; up = f.folder_id; ownerId = f.owner_id; addedBy = f.added_by }
    var path: String { isFolder ? "/api/files/folder/\(id)" : "/api/files/\(id)" }
}

private struct NewFolderBody: Encodable { let parent_id: String?; let name: String }
private struct RenameBody: Encodable { let name: String }
private struct MemberBody: Encodable { let member_id: String }
private struct NoBody: Encodable {}
private struct PrivateBody: Encodable { let `private`: Bool }
private struct ReadingBody: Encodable { let on: Bool }
/// Maurice reads the member's documents, or does not (services/documents/reading.ts).
private struct LibraryReading: Decodable, Equatable { let on: Bool; let read: Int; let waiting: Int; var unread: Int? = nil; let paused: String?; let provider: String? }
private struct Done: Decodable { let ok: Bool? }
/// Where to: null is the top of the member's own library, and must be said.
private struct MoveBody: Encodable {
    let key: String; let to: String?
    private struct K: CodingKey { let stringValue: String; init(stringValue: String) { self.stringValue = stringValue }; var intValue: Int? { nil }; init?(intValue: Int) { nil } }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(to, forKey: K(stringValue: key))
    }
}

func formatBytes(_ bytes: Int) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]; var v = Double(bytes); var i = 0
    while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
    return i == 0 ? "\(bytes) B" : String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[i])
}

private enum LibRowKind { case header(String); case note(String); case folder(LibraryFolder, count: Int); case file(LibraryFile) }
private struct LibRow: Identifiable { let id: String; let kind: LibRowKind; let depth: Int }

/// The household's members, for the library's screens. Asked of the server:
/// the device itself only knows those who use it.
private struct LibraryPeopleKey: EnvironmentKey { static let defaultValue: [DeviceUser] = [] }
extension EnvironmentValues {
    var libraryPeople: [DeviceUser] { get { self[LibraryPeopleKey.self] } set { self[LibraryPeopleKey.self] = newValue } }
}

@MainActor
extension SessionStore {
    /// Those a member can share with: everyone but oneself, and of the guests
    /// those the server says are within reach (an older one shares with none).
    func libraryOthers(_ people: [DeviceUser]) -> [DeviceUser] {
        people.filter { $0.id != activeUserId && ($0.reachable ?? ($0.role != "guest")) }
    }
    func libraryName(_ id: String?, _ people: [DeviceUser]) -> String {
        guard let id else { return "" }
        return people.first { $0.id == id }?.displayName ?? localized("library.someone")
    }
    /// A refusal, in words: the server's own are for its log.
    func libraryWords(_ error: Error) -> String {
        guard case APIError.server(let code, _) = error else { return localized("library.error.network") }
        switch code {
        case 404: return localized("library.error.refused")
        case 409: return localized("library.error.disk")
        case 413: return localized("library.error.full")
        case 503: return localized("library.error.unavailable")
        default: return localized("library.error.network")
        }
    }
}

struct FilesLibraryView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let accent: Color
    @Binding var library: LibraryResponse?

    /// Folders are folded until opened: a library can hold thousands of files.
    /// Which ones are open is this member's, and kept on this device.
    @State private var expanded: Set<String> = []
    @State private var unreachable = false     // the first listing did not come
    @State private var showNewFolder = false
    @State private var newFolderIn: String?
    @State private var newFolderName = ""
    @State private var renameTarget: LibraryItem?
    @State private var renameText = ""
    @State private var showImporter = false
    @State private var importInto: String?
    @State private var opening: String?         // the file being fetched
    @State private var preview: URL?
    @State private var sharing: LibraryItem?
    @State private var moving: LibraryItem?
    @State private var versionsOf: LibraryFile?
    @State private var showPast = false
    @State private var showCopies = false
    /// Nil until the server has compared, and with one that does not.
    @State private var copies: LibraryCopies?
    @State private var notice: String?
    @State private var people: [DeviceUser] = []
    /// Nil until the server has answered, and with one that reads nothing.
    @State private var reading: LibraryReading?
    @State private var askReading = false
    @State private var switching = false
    @State private var uploading = false
    @State private var panelTargeted = false   // macOS: file dragged over the panel
    @State private var dropFolderId: String?    // macOS: folder row highlighted as drop target

    private var api: APIClient? { session.serverURL.map { APIClient(baseURL: $0) } }
    private var token: String? { session.tokenForActiveUser }
    private var openKey: String? { session.activeUserId.map { "maurice.prefs.\($0).libraryOpen" } }

    var body: some View {
        let rows = self.rows
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                // Add files — the standing upload affordance (accent). The tap path
                // on every platform; on macOS the panel is also a drop target.
                toolbarButton(icon: "arrow.up.doc", label: session.localized("settings.files.addfiles"),
                              accent: true) { importInto = nil; showImporter = true }
                toolbarButton(icon: "folder.badge.plus", label: session.localized("settings.files.newfolder"),
                              accent: false) { newFolderIn = nil; newFolderName = ""; showNewFolder = true }
                Spacer(minLength: 6)
                if uploading {
                    Text(session.localized("settings.files.uploading"))
                        .font(.scaled(size: 9.5, design: .monospaced)).foregroundStyle(theme.inkMute)
                } else if let s = library?.summary, s.count > 0 {
                    Text("\(s.count) · \(formatBytes(s.size_bytes)) / \(formatBytes(s.quota_bytes))")
                        .font(.scaled(size: 9.5, design: .monospaced)).foregroundStyle(theme.inkMute)
                        .lineLimit(1)
                }
            }

            if let notice {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(notice).font(.scaled(size: 12)).foregroundStyle(Color(hex: "b3382c").legible(onDark: theme.isDark))
                    Spacer(minLength: 4)
                    Button { self.notice = nil } label: { Image(systemName: "xmark").font(.scaled(size: 10)) }
                        .buttonStyle(.plain).foregroundStyle(theme.inkMute).accessibilityLabel(L("common.close"))
                }
            }

            if library == nil {
                loadingZone
            } else if rows.isEmpty {
                emptyZone
            } else {
                // Lazy, in the pane's own scroll view: one more around it would
                // have every row built at once.
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in treeRow(row) }
                }
                .padding(5)
                .background(theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(panelTargeted ? accent : theme.rule, lineWidth: panelTargeted ? 1.2 : 0.5))
                #if os(macOS)
                // The whole panel is a standing drop target; dropping on empty space
                // files at the top level (folder rows capture their own drops).
                .dropDestination(for: URL.self) { urls, _ in
                    Task { await upload(urls, into: nil) }; return true
                } isTargeted: { panelTargeted = $0 }
                #endif

                SetCaption(session.localized("settings.files.caption"))
            }
            if let reading, reading.on || reading.provider != nil { readingRow(reading) }
            if let copies, !copies.groups.isEmpty {
                let n = copies.spareCount
                linkRow("square.on.square", session.localized("library.copies") + (n > 0 ? " · \(n)" : "")) { showCopies = true }
            }
            if library?.knowsSharing == true {
                linkRow("clock.arrow.circlepath", session.localized("library.past")) { showPast = true }
            }
        }
        // The detail pane already insets content (.horizontal 18); don't double it.
        // Others work in the shared folders, and the disk itself may be worked
        // in: what is on screen follows. A listing that has not moved costs the
        // server a comparison.
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { was, now in
            if now == nil, let was { try? FileManager.default.removeItem(at: was.deletingLastPathComponent()) }
        }
        .onAppear { if let key = openKey { expanded = Set(UserDefaults.standard.stringArray(forKey: key) ?? []) } }
        .onChange(of: expanded) { _, now in if let key = openKey { UserDefaults.standard.set(now.sorted(), forKey: key) } }
        .sheet(item: $sharing) { item in
            LibraryAccessSheet(item: item, with: library?.shares?[item.id] ?? [], accent: accent) { await load() }
        }
        .sheet(item: $moving) { item in
            LibraryMoveSheet(item: item, library: library, accent: accent, keeping: isProvisional(item)) { to in await move(item, to: to) }
        }
        .sheet(item: $versionsOf) { file in LibraryVersionsSheet(file: file) { await load() } }
        .sheet(isPresented: $showCopies) { LibraryCopiesSheet(library: library, copies: $copies, accent: accent) { await load() } }
        .sheet(isPresented: $showPast) { LibraryPastSheet { await load() } }
        .environment(\.libraryPeople, people)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await upload(urls, into: importInto) }
        }
        .alert(session.localized("settings.files.newfolder"), isPresented: $showNewFolder) {
            TextField(session.localized("settings.files.folder_name"), text: $newFolderName)
            Button(L("common.cancel"), role: .cancel) {}
            Button(L("common.create")) { Task { await createFolder() } }
        }
        .alert(session.localized("settings.files.rename"),
               isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField(session.localized("settings.files.folder_name"), text: $renameText)
            Button(L("common.cancel"), role: .cancel) { renameTarget = nil }
            // Taken now: the alert forgets its item as it closes.
            Button(L("common.save")) { if let item = renameTarget { let name = renameText; Task { await rename(item, to: name) } } }
        }
    }

    // MARK: toolbar + empty state

    private func linkRow(_ icon: String, _ words: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.scaled(size: 12)).frame(width: 16)
                Text(words).font(.scaled(size: 12.5))
            }
            .foregroundStyle(theme.inkSoft).frame(minHeight: TypeScale.scaled(32)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toolbarButton(icon: String, label: String, accent: Bool, action: @escaping () -> Void) -> some View {
        let tint = accent ? self.accent : theme.inkSoft
        return Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.scaled(size: 13))
                Text(label).font(.scaled(size: 11.5, weight: accent ? .medium : .regular))
            }
            .foregroundStyle(tint)
            .padding(.leading, 9).padding(.trailing, 11).padding(.vertical, 5)
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(tint.opacity(accent ? 1 : 0.55), style: StrokeStyle(lineWidth: 0.5, dash: [3])))
        }
        .buttonStyle(.plain)
        .disabled(uploading)
    }

    /// Before the first listing: not the empty library's invitation.
    private var loadingZone: some View {
        Group {
            if unreachable {
                Text(session.localized("library.error.network"))
                    .font(.scaled(size: 12)).foregroundStyle(theme.inkSoft).multilineTextAlignment(.center)
            } else {
                ProgressView()
            }
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, minHeight: 300)
        .background(theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // Empty: the panel itself is one full-width drop zone — no separate card.
    private var emptyZone: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(theme.surfaceAlt).frame(width: 44, height: 44)
                Image(systemName: "arrow.up.doc").font(.scaled(size: 18)).foregroundStyle(theme.inkSoft)
            }
            Text(session.localized("settings.files.empty.title"))
                .font(.scaled(size: 13.5, weight: .medium)).foregroundStyle(theme.ink)
            accentCaption(emptyPrompt)
                .font(.scaled(size: 11.5)).foregroundStyle(theme.inkSoft)
                .multilineTextAlignment(.center)
            Text(session.localized("settings.files.empty.hint"))
                .font(.scaled(size: 9.5, design: .monospaced)).foregroundStyle(theme.inkMute)
                .multilineTextAlignment(.center).lineSpacing(2)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 300)
        .background(theme.surfaceAlt.opacity(panelTargeted ? 0.5 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(panelTargeted ? accent : theme.ruleHard,
                          style: StrokeStyle(lineWidth: panelTargeted ? 1.4 : 1.2, dash: [4])))
        .contentShape(Rectangle())
        .onTapGesture { importInto = nil; showImporter = true }
        #if os(macOS)
        .dropDestination(for: URL.self) { urls, _ in
            Task { await upload(urls, into: nil) }; return true
        } isTargeted: { panelTargeted = $0 }
        #endif
    }

    // iOS is tap-only (no external drag); macOS invites a drop.
    private var emptyPrompt: String {
        #if os(macOS)
        return session.localized("settings.files.empty.drop")
        #else
        return session.localized("settings.files.empty.tap")
        #endif
    }

    /// Render a localized markdown string, tinting **bold** runs with the accent.
    private func accentCaption(_ markdown: String) -> Text {
        guard var s = try? AttributedString(markdown: markdown) else { return Text(markdown) }
        for run in s.runs where run.inlinePresentationIntent == .stronglyEmphasized {
            s[run.range].foregroundColor = accent
        }
        return Text(s)
    }

    // MARK: rows

    private var rows: [LibRow] {
        guard let lib = library else { return [] }
        let theirs = lib.shared ?? LibraryShared(folders: [], files: [])
        let folders = Dictionary(grouping: lib.folders + theirs.folders) { $0.parent_id }
        let files = Dictionary(grouping: lib.files + theirs.files) { $0.folder_id }
        var out: [LibRow] = []
        func walk(_ up: String?, _ depth: Int, owner: String?) {
            // Sorted here: only what is open needs it.
            for f in (folders[up] ?? []).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) where f.owner_id == owner {
                let count = (folders[f.id]?.count ?? 0) + (files[f.id]?.count ?? 0)
                out.append(LibRow(id: f.id, kind: .folder(f, count: count), depth: depth))
                if expanded.contains(f.id) {
                    if f.id == lib.attachments?.folder_id { out.append(LibRow(id: "note-\(f.id)", kind: .note(session.localized("library.attachments.note")), depth: depth + 1)) }
                    walk(f.id, depth + 1, owner: owner)
                }
            }
            for f in (files[up] ?? []).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) where f.owner_id == owner { out.append(LibRow(id: f.id, kind: .file(f), depth: depth)) }
        }
        walk(nil, 0, owner: nil)
        let owners = Set(theirs.folders.compactMap(\.owner_id) + theirs.files.compactMap(\.owner_id))
        for owner in owners.sorted(by: { session.libraryName($0, people) < session.libraryName($1, people) }) {
            out.append(LibRow(id: "from-\(owner)", kind: .header(session.localized("library.shared_by", session.libraryName(owner, people))), depth: 0))
            walk(nil, 0, owner: owner)
        }
        return out
    }

    @ViewBuilder private func treeRow(_ row: LibRow) -> some View {
        switch row.kind {
        case .header(let title):
            Text(title)
                .font(.scaled(size: 9.5, design: .monospaced)).tracking(1).textCase(.uppercase)
                .foregroundStyle(theme.inkMute)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6).padding(.top, 14).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        case .note(let words):
            Text(words)
                .font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, CGFloat(row.depth) * 16).padding(.horizontal, 6).padding(.bottom, 6)
        case .folder(let f, let count):
            let item = LibraryItem(f)
            let targeted = dropFolderId == f.id
            HStack(spacing: 7) {
                Button { toggle(f.id) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: expanded.contains(f.id) ? "chevron.down" : "chevron.right")
                            .font(.scaled(size: 9, weight: .semibold)).foregroundStyle(theme.inkMute).frame(width: 12)
                            .opacity(count == 0 ? 0 : 1)
                        Image(systemName: item.whole ? "shippingbox" : item.closed == true ? "lock" : f.id == library?.attachments?.folder_id ? "paperclip" : "folder").font(.scaled(size: 12)).foregroundStyle(targeted ? accent : theme.inkSoft)
                        Text(f.name).font(.scaled(size: 13, weight: .medium)).foregroundStyle(theme.ink).lineLimit(1)
                            .accessibilityHint(item.closed == true ? session.localized("library.closed") : "")
                        Spacer(minLength: 4)
                    }
                    .frame(minHeight: TypeScale.scaled(34)).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if targeted {
                    Text(session.localized("settings.files.dropHere"))
                        .font(.scaled(size: 9.5, design: .monospaced)).foregroundStyle(accent.legible(onDark: theme.isDark))
                } else {
                    faces(item)
                    if !item.whole { Text("\(count)").font(.scaled(size: 9.5, design: .monospaced)).foregroundStyle(theme.inkMute) }
                }
                actionsButton(item)
            }
            .padding(.leading, CGFloat(row.depth) * 16).padding(.horizontal, 4)
            .background(targeted ? accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(targeted ? RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(accent, lineWidth: 1.2) : nil)
            .contentShape(Rectangle())
            #if os(macOS)
            // Dropping a file on a folder row files it there (filing-at-birth).
            .dropDestination(for: URL.self) { urls, _ in
                guard !item.whole else { return false }
                Task { await upload(urls, into: f.id) }; return true
            } isTargeted: { dropFolderId = $0 && !item.whole ? f.id : (dropFolderId == f.id ? nil : dropFolderId) }
            #endif
            .contextMenu { actions(item) }
        case .file(let file):
            let item = LibraryItem(file)
            HStack(spacing: 7) {
                Button { Task { await open(file) } } label: {
                    HStack(spacing: 7) {
                        Spacer().frame(width: 12)
                        Image(systemName: "doc").font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                        Text(file.name).font(.scaled(size: 11, design: .monospaced)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
                        extTag(file)
                        Spacer(minLength: 4)
                    }
                    .frame(minHeight: TypeScale.scaled(34)).contentShape(Rectangle())
                }.buttonStyle(.plain)
                faces(item)
                if opening == file.id { ProgressView().controlSize(.mini) }
                else { Text(formatBytes(file.size_bytes)).font(.scaled(size: 9.5, design: .monospaced)).foregroundStyle(theme.inkMute).fixedSize() }
                actionsButton(item, file: file)
            }
            .padding(.leading, CGFloat(row.depth) * 16).padding(.horizontal, 4)
            .contentShape(Rectangle())
            .contextMenu { actions(item, file: file) }
        }
    }

    /// Who an item of one's own is shared with.
    @ViewBuilder private func faces(_ item: LibraryItem) -> some View {
        let ids = library?.shares?[item.id] ?? []
        if item.mine, !ids.isEmpty {
            let with = people.filter { ids.contains($0.id) }
            HStack(spacing: -5) {
                if with.isEmpty { Image(systemName: "person.2").font(.scaled(size: 11)).foregroundStyle(theme.inkSoft) }
                ForEach(with.prefix(3)) { p in
                    UserAvatar(avatarURL: p.avatarURL, serverURL: session.serverURL, initial: String(p.displayName.prefix(1)), color: Color(hex: p.avatarColor), size: 17)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(session.localized("library.shared_with", with.map(\.displayName).joined(separator: ", ")))
        }
    }

    private func actionsButton(_ item: LibraryItem, file: LibraryFile? = nil) -> some View {
        Menu { actions(item, file: file) } label: {
            Image(systemName: "ellipsis").font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
                .frame(width: TypeScale.scaled(30), height: TypeScale.scaled(34)).contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
        .menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(session.localized("library.actions", item.name))
    }

    /// What this member may do with it. The server has the last word.
    @ViewBuilder private func actions(_ item: LibraryItem, file: LibraryFile? = nil) -> some View {
        let sharing = library?.knowsSharing == true
        if let file {
            Button { Task { await open(file) } } label: { Label(session.localized("library.open"), systemImage: "eye") }
        } else if !item.whole {
            Button { importInto = item.id; showImporter = true } label: { Label(session.localized("library.add_here"), systemImage: "arrow.up.doc") }
            Button { newFolderIn = item.id; newFolderName = ""; showNewFolder = true } label: { Label(session.localized("library.new_here"), systemImage: "folder.badge.plus") }
        }
        if isProvisional(item) {
            Button { moving = item } label: { Label(session.localized("library.keep"), systemImage: "tray.and.arrow.down") }
        }
        if sharing, item.mine || item.isShareRoot {
            Button { self.sharing = item; Task { await loadPeople() } } label: { Label(session.localized("library.share"), systemImage: "person.2") }
        }
        if !item.isShareRoot {
            Button { startRename(item) } label: { Label(session.localized("settings.files.rename"), systemImage: "pencil") }
            if !isProvisional(item) { Button { moving = item } label: { Label(session.localized("library.move"), systemImage: "folder") } }
        }
        if item.mine, !item.whole, let closed = item.closed {
            Button { Task { await close(item, !closed) } } label: {
                Label(session.localized(closed ? "library.reopen" : "library.close"), systemImage: closed ? "lock.open" : "lock")
            }
        }
        if sharing, let file {
            Button { versionsOf = file } label: { Label(session.localized("library.versions"), systemImage: "clock.arrow.circlepath") }
        }
        if item.mine || (!item.isFolder && !item.isShareRoot && item.addedBy == session.activeUserId) {
            Divider()
            Button(role: .destructive) { Task { await remove(item) } } label: { Label(session.localized(sharing ? "library.to_trash" : "sidebar.delete"), systemImage: "trash") }
        }
    }

    /// Attached to a conversation, itself or the folder of one, and not kept yet.
    private func isProvisional(_ item: LibraryItem) -> Bool {
        guard item.mine, let a = library?.attachments else { return false }
        return item.isFolder ? a.folders[item.id] != nil && item.up == a.folder_id : a.files[item.id] != nil
    }

    private func extTag(_ file: LibraryFile) -> some View {
        let ext = (file.name as NSString).pathExtension
        return Text(ext.isEmpty ? file.kind : ext)
            .font(.scaled(size: 8.5, design: .monospaced)).foregroundStyle(theme.inkMute)
            .padding(.horizontal, 4).frame(height: TypeScale.scaled(13))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(theme.rule, lineWidth: 0.5))
    }

    // MARK: actions

    private func toggle(_ id: String) { if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) } }
    /// Open a folder and those it is in, to show what has just been put there.
    private func reveal(_ id: String?) {
        let up = Dictionary(((library?.folders ?? []) + (library?.shared?.folders ?? [])).map { ($0.id, $0.parent_id) }, uniquingKeysWith: { a, _ in a })
        var next = id
        while let f = next { expanded.insert(f); next = up[f] ?? nil }
    }
    private func startRename(_ item: LibraryItem) { renameText = item.name; renameTarget = item }

    private func load() async {
        guard let api, let resp: LibraryResponse = try? await api.get("/api/files", token: token) else {
            // Leaving the screen cancels the request: that is no failure.
            if library == nil, !Task.isCancelled { unreachable = true }
            return
        }
        // Unmoved, it is left alone: an open menu is not redrawn under a finger.
        let moved = library != resp
        if moved { library = resp }
        // Again when someone unknown shares something: they have just joined.
        let known = Set(people.map(\.id)), owners = Set((resp.shared?.folders.compactMap(\.owner_id) ?? []) + (resp.shared?.files.compactMap(\.owner_id) ?? []))
        if resp.folders.isEmpty || resp.folders.contains(where: { $0.private != nil }) { reading = try? await api.get("/api/files/reading", token: token) }
        if resp.knowsSharing, people.isEmpty || !owners.isSubset(of: known) { await loadPeople() }
        // Last: the first time, the server reads the files to compare them.
        if moved || copies == nil || copies!.pending > 0 { if let c: LibraryCopies = try? await api.get("/api/files/copies", token: token) { copies = c } }
    }
    private func loadPeople() async {
        if let api, let all: [ServerUser] = try? await api.get("/api/users", token: token) { people = all.map { DeviceUser(from: $0) } }
    }

    /// Upload one or more picked/dropped documents into `folderId` (nil = root).
    private func upload(_ urls: [URL], into folderId: String?) async {
        guard let api, !urls.isEmpty else { return }
        uploading = true
        defer { uploading = false }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { continue }
            var fields = ["name": url.lastPathComponent]
            if let folderId { fields["folder_id"] = folderId }
            await attempt { let _: LibraryFile = try await api.upload(
                "/api/files/upload", fileName: url.lastPathComponent, fileData: data, fields: fields, token: token) }
        }
        reveal(folderId)
        await load()
    }
    private func createFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let api else { return }
        let up = newFolderIn
        await attempt { let _: LibraryFolder = try await api.post("/api/files/folder", body: NewFolderBody(parent_id: up, name: name), token: token) }
        reveal(up)
        await load()
    }
    /// Say why when the server will not.
    private func attempt(_ f: () async throws -> Void) async {
        do { try await f() } catch { notice = session.libraryWords(error) }
    }
    private func remove(_ item: LibraryItem) async {
        guard let api else { return }
        await attempt { try await api.delete(item.path, token: token) }
        await load()
    }
    private func rename(_ item: LibraryItem, to typed: String) async {
        guard let api else { return }
        let name = typed.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != item.name else { return }
        await attempt { let _: Named = try await api.patch(item.path, body: RenameBody(name: name), token: token) }
        await load()
    }
    private func close(_ item: LibraryItem, _ closed: Bool) async {
        guard let api else { return }
        await attempt { let _: Named = try await api.put(item.path + "/private", body: PrivateBody(private: closed), token: token) }
        if closed { expanded.remove(item.id) }
        await load()
    }
    private func setReading(_ on: Bool) async {
        guard let api, !switching else { return }
        switching = true
        defer { switching = false }
        do { reading = try await api.put("/api/files/reading", body: ReadingBody(on: on), token: token) }
        catch APIError.server(409, _) { notice = session.localized("library.reading.consent") }
        catch { notice = session.libraryWords(error) }
    }

    private func goOnReading() async {
        guard let api, !switching else { return }
        switching = true
        defer { switching = false }
        do { reading = try await api.post("/api/files/reading/go-on", body: [String: String](), token: token) }
        catch { notice = session.libraryWords(error) }
    }

    /// The switch, and where the reading stands. It is turned on after its
    /// terms are said: what leaves, to whom, and how to keep a folder out.
    private func readingRow(_ r: LibraryReading) -> some View {
        let state = !r.on ? session.localized("library.reading.off")
            : r.paused == "budget" ? session.localized("library.reading.budget")
            : r.paused == "spending" ? session.localized("library.reading.spending")
            : r.paused == "credits" ? session.localized("library.reading.credits")
            : r.paused == "tomorrow" ? session.localized("library.reading.tomorrow", r.read, r.waiting)
            : r.paused == "consent" ? session.localized("library.reading.consent")
            : r.waiting > 0 ? session.localized("library.reading.going", r.read, r.waiting) : session.localized("library.reading.done", r.read)
        let missed = r.on ? (r.unread ?? 0) : 0
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { r.on }, set: { on in if on { askReading = true } else { Task { await setReading(false) } } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.localized("library.reading")).font(.scaled(size: 13, weight: .medium)).foregroundStyle(theme.ink)
                Text(missed > 0 ? "\(state) \(session.localized("library.reading.unread", missed))" : state).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute).fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch).tint(accent).disabled(switching)
            // Stopped by the server because it cost too much: an admin may say to go on.
            if r.on, r.paused == "spending", session.activeDeviceUser?.role == "admin" {
                Button(session.localized("library.reading.goon")) { Task { await goOnReading() } }
                    .font(.scaled(size: 12, weight: .medium)).buttonStyle(.plain).foregroundStyle(accent).disabled(switching)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
        .alert(session.localized("library.reading.ask"), isPresented: $askReading) {
            Button(L("common.cancel"), role: .cancel) {}
            Button(session.localized("library.reading.yes")) { Task { await setReading(true) } }
        } message: { Text(session.localized("library.reading.terms", r.provider ?? "")) }
    }

    private func move(_ item: LibraryItem, to folder: String?) async {
        guard let api else { return }
        await attempt { let _: Named = try await api.patch(item.path, body: MoveBody(key: item.isFolder ? "parent_id" : "folder_id", to: folder), token: token) }
        reveal(folder)
        await load()
    }
    private func open(_ file: LibraryFile) async {
        guard let api, opening == nil else { return }
        opening = file.id
        defer { opening = nil }
        await attempt { preview = try await api.downloadToShow("/api/files/\(file.id)/raw?download=1", token: token, fallbackName: file.name) }
    }
}
private struct Named: Decodable { let id: String }

// MARK: - In a conversation

/// Files Maurice hands over (`show_file`): each opens where it is touched.
struct FilesCard: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let data: JSONValue
    @State private var opening: String?
    @State private var preview: URL?
    @State private var error: String?

    var body: some View {
        let files = data["files"]?.arrayValue ?? []
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(files.enumerated()), id: \.offset) { i, f in
                if i > 0 { Rectangle().fill(theme.rule).frame(height: 0.5).padding(.leading, 60) }
                row(f)
            }
            if let error {
                Text(error).font(.scaled(size: 12)).foregroundStyle(Color(hex: "b3382c").legible(onDark: theme.isDark)).padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
        .quickLookPreview($preview)
        .onChange(of: preview) { was, now in
            if now == nil, let was { try? FileManager.default.removeItem(at: was.deletingLastPathComponent()) }
        }
    }

    private func row(_ f: JSONValue) -> some View {
        let id = f.string("id"), name = f.string("name"), folder = f.string("folder")
        return Button { Task { await open(id, name) } } label: {
            HStack(spacing: 12) {
                Image(systemName: f.string("kind") == "img" ? "photo" : "doc.text")
                    .font(.scaled(size: 18)).foregroundStyle(theme.inkSoft)
                    .frame(width: 36, height: 44)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.surfaceAlt))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(theme.ink)
                        .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                    Text([folder.isEmpty ? session.localized("library.top") : folder, formatBytes(f.int("size_bytes"))].joined(separator: " · "))
                        .font(.scaled(size: 12)).foregroundStyle(theme.inkMute).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 8)
                if opening == id { ProgressView().controlSize(.small) }
                else { Image(systemName: "eye").font(.scaled(size: 12, weight: .semibold)).foregroundStyle(theme.inkMute) }
            }
            .padding(12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(session.localized("library.open")) \(name)")
    }

    private func open(_ id: String, _ name: String) async {
        guard let url = session.serverURL, opening == nil else { return }
        opening = id; error = nil
        defer { opening = nil }
        do { preview = try await APIClient(baseURL: url).downloadToShow("/api/files/\(id)/raw?download=1", token: session.tokenForActiveUser, fallbackName: name) }
        catch { self.error = session.localized("library.gone") }
    }
}

// MARK: - Sharing

/// Who a folder or a file is shared with. Its owner brings people in and takes
/// them out; the others may take themselves out.
private struct LibraryAccessSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.libraryPeople) private var everyone
    let item: LibraryItem
    @State var with: [String]
    let accent: Color
    let changed: () async -> Void
    @State private var busy: String?
    @State private var removing: DeviceUser?
    @State private var leaving = false
    @State private var error: String?

    init(item: LibraryItem, with: [String], accent: Color, changed: @escaping () async -> Void) {
        self.item = item; _with = State(initialValue: with); self.accent = accent; self.changed = changed
    }
    private var red: Color { Color(hex: "b3382c").legible(onDark: theme.isDark) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(session.localized("library.share_title"))
                            .font(.scaled(size: 9.5, design: .monospaced)).tracking(1.4).textCase(.uppercase).foregroundStyle(theme.inkMute)
                        Text(item.name).font(.scaled(size: 21, design: .serif)).foregroundStyle(theme.ink)
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Text("OK").font(.scaled(size: 14, weight: .semibold)).foregroundStyle(accent.legible(onDark: theme.isDark))
                            .frame(minWidth: 44, minHeight: 32).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if item.mine { people } else { theirs }
                if let error { Text(error).font(.scaled(size: 12)).foregroundStyle(red) }
            }
            .padding(20)
        }
        .frame(minWidth: 340, idealWidth: 400, minHeight: 320, idealHeight: 420, alignment: .topLeading)
        .background(theme.surface).presentationBackground(theme.surface)
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .confirmationDialog(session.localized("library.remove_confirm", removing?.displayName ?? "", item.name),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(session.localized("gardens.remove_member"), role: .destructive) {
                if let m = removing { removing = nil; Task { await set(m.id, in: false) } }
            }
        }
        .confirmationDialog(session.localized("library.leave_confirm", item.name), isPresented: $leaving, titleVisibility: .visible) {
            Button(session.localized("library.leave"), role: .destructive) {
                Task { if let me = session.activeUserId, await set(me, in: false) { dismiss() } }
            }
        }
    }

    @ViewBuilder private var people: some View {
        let all = session.libraryOthers(everyone)
        if all.isEmpty {
            Text(session.localized("library.no_one")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
        } else {
            VStack(spacing: 0) {
                ForEach(all) { m in
                    row(m)
                    if m.id != all.last?.id { Rectangle().fill(theme.rule).frame(height: 0.5).padding(.leading, 13) }
                }
            }
            .background(theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
            hint(session.localized(item.isFolder ? "library.share_hint_folder" : "library.share_hint_file"))
        }
    }
    @ViewBuilder private var theirs: some View {
        hint(session.localized("library.owner_hint", session.libraryName(item.ownerId, everyone)))
        Button { leaving = true } label: {
            Text(session.localized("library.leave")).font(.scaled(size: 13, weight: .medium)).foregroundStyle(red)
                .frame(minHeight: TypeScale.scaled(40)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func hint(_ s: String) -> some View {
        Text(s).font(.scaled(size: 12)).lineSpacing(3).foregroundStyle(theme.inkMute).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ m: DeviceUser) -> some View {
        let isIn = with.contains(m.id)
        return HStack(spacing: 11) {
            UserAvatar(avatarURL: m.avatarURL, serverURL: session.serverURL, initial: String(m.displayName.prefix(1)), color: Color(hex: m.avatarColor), size: 26)
            Text(m.displayName).font(.scaled(size: 13)).foregroundStyle(theme.ink)
            if m.role == "guest" {
                Text(session.localized("settings.user.guest"))
                    .font(.scaled(size: 9, design: .monospaced)).tracking(1).foregroundStyle(theme.inkMute)
            }
            Spacer(minLength: 8)
            if busy == m.id { ProgressView().controlSize(.small) }
            else {
                let tint = isIn ? red : accent.legible(onDark: theme.isDark)
                Button { if isIn { removing = m } else { Task { await set(m.id, in: true) } } } label: {
                    Text(session.localized(isIn ? "gardens.remove_member" : "gardens.share"))
                        .font(.scaled(size: 12, weight: .medium)).foregroundStyle(tint)
                        .padding(.horizontal, 11).padding(.vertical, 5)
                        .overlay(isIn ? nil : Capsule().strokeBorder(tint, lineWidth: 0.5))
                        .frame(minHeight: TypeScale.scaled(44)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(session.localized(isIn ? "gardens.remove_member" : "gardens.share")) \(m.displayName)")
            }
        }
        .padding(.horizontal, 13).frame(minHeight: TypeScale.scaled(46))
    }

    @discardableResult private func set(_ id: String, in isIn: Bool) async -> Bool {
        guard let url = session.serverURL else { return false }
        busy = id; error = nil
        defer { busy = nil }
        do {
            let _: Done = try await APIClient(baseURL: url).post("/api/files/\(item.id)/\(isIn ? "share" : "unshare")", body: MemberBody(member_id: id), token: session.tokenForActiveUser)
            with.removeAll { $0 == id }
            if isIn { with.append(id) }
            await changed()
            return true
        } catch { self.error = session.libraryWords(error); return false }
    }
}

// MARK: - Moving

private struct LibraryMoveSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.libraryPeople) private var everyone
    let item: LibraryItem
    let library: LibraryResponse?
    let accent: Color
    /// Taking an attachment out of where it would not stay: that folder is no place for it.
    var keeping = false
    let move: (String?) async -> Void

    private struct Place: Identifiable { let id: String; let name: String; let depth: Int }
    /// Not into itself, nor into a program's folder. What someone else shares
    /// stays within what they share.
    private func places(of owner: String?) -> [Place] {
        let all = (owner == nil ? library?.folders : library?.shared?.folders) ?? []
        let kids = Dictionary(grouping: all.filter { $0.owner_id == owner && $0.whole != 1 && $0.id != item.id && !(keeping && $0.id == library?.attachments?.folder_id) }) { $0.parent_id }
        var out: [Place] = []
        func walk(_ up: String?, _ depth: Int) {
            for f in (kids[up] ?? []).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                out.append(Place(id: f.id, name: f.name, depth: depth)); walk(f.id, depth + 1)
            }
        }
        walk(nil, 0)
        return out
    }
    private var others: [String] {
        item.mine ? Set((library?.shared?.folders ?? []).compactMap(\.owner_id)).sorted { session.libraryName($0, everyone) < session.libraryName($1, everyone) } : []
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if item.mine { place(nil, session.localized("library.top"), "tray.full", 0) }
                    ForEach(places(of: item.ownerId)) { p in place(p.id, p.name, "folder", p.depth) }
                } header: { if keeping { Text(session.localized("library.keep_note")).textCase(nil) } else if !item.mine { Text(session.localized("library.shared_by", session.libraryName(item.ownerId, everyone))) } }
                ForEach(others, id: \.self) { owner in
                    Section {
                        ForEach(places(of: owner)) { p in place(p.id, p.name, "folder", p.depth) }
                    } header: { Text(session.localized("library.shared_by", session.libraryName(owner, everyone))) }
                    footer: { Text(session.localized("library.move_note", session.libraryName(owner, everyone))) }
                }
            }
            .navigationTitle(session.localized(keeping ? "library.keep_title" : "library.move_title", item.name))
            .scrollContentBackground(.hidden).background(theme.surface)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.cancel")) { dismiss() } } }
        }
        .presentationBackground(theme.surface)
        .frame(minWidth: 340, idealWidth: 420, minHeight: 360, idealHeight: 480)
    }

    private func place(_ id: String?, _ name: String, _ icon: String, _ depth: Int) -> some View {
        let here = id == item.up
        return Button { dismiss(); Task { await move(id) } } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(theme.inkSoft)
                Text(name).foregroundStyle(here ? theme.inkMute : theme.ink)
                Spacer(minLength: 4)
                if here { Text(session.localized("library.here")).font(.scaled(size: 11)).foregroundStyle(theme.inkMute) }
            }
            .font(.scaled(size: 14)).padding(.leading, CGFloat(depth) * 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(here)
    }
}

// MARK: - Spare copies

/// Files that are the same byte for byte (services/copies.ts): of each set,
/// the one that stays and those that may go.
struct LibraryCopies: Decodable, Equatable {
    struct Group: Decodable, Equatable, Identifiable {
        let hash: String; let size_bytes: Int; let keep: String; let spare: [String]; let all: Bool; let files: [String]
        /// Among the spare, those whose name bears another number: the document
        /// they should hold may be missing.
        var doubt: [String]? = nil
        var id: String { hash }
    }
    struct Folder: Decodable, Equatable, Identifiable { let id: String; let files: [String] }
    let groups: [Group]; let folders: [Folder]; let pending: Int
    /// The name of the Finder tag the spare ones carry, where they do.
    let label: String?
    struct Place: Decodable, Equatable { let host: String; let root: String }
    /// Where the library is on its Mac, when it is worked in there.
    var place: Place? = nil
    var spareCount: Int { groups.reduce(0) { $0 + $1.spare.count } }
}
private struct CopyChoice: Encodable { var keep: String? = nil; var all = false }
private struct CopiesToTrash: Encodable { let files: [String] }
private struct CopiesTrashed: Decodable { let trashed: Int; let left: Int }

private struct LibraryCopiesSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let library: LibraryResponse?
    @Binding var copies: LibraryCopies?
    let accent: Color
    let changed: () async -> Void

    @State private var spared: Set<String> = []   // files the member unticked
    @State private var ticked: Set<String> = []   // files in doubt the member ticked
    @State private var opening: String?
    @State private var preview: URL?
    @State private var asking = false
    @State private var busy = false
    @State private var notice: String?
    private var api: APIClient? { session.serverURL.map { APIClient(baseURL: $0) } }
    private var token: String? { session.tokenForActiveUser }

    var body: some View {
        let files = Dictionary((library?.files ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let folders = Dictionary((library?.folders ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let whole = copies?.folders ?? []
        let inWhole = Set(whole.flatMap(\.files))
        let sets = (copies?.groups ?? []).filter { !$0.all && !$0.spare.allSatisfy(inWhole.contains) }
        let doubtful = sets.filter { !($0.doubt ?? []).isEmpty }
        let kept = (copies?.groups ?? []).filter(\.all)
        let going = (copies?.groups ?? []).flatMap { g in g.spare.filter(goes).map { (id: $0, size: g.size_bytes) } }
        NavigationStack {
            List {
                if let notice { Text(notice).font(.scaled(size: 13)).foregroundStyle(theme.ink) }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.localized("library.copies.what"))
                        if let label = copies?.label { Text(session.localized("library.copies.finder", label)) }
                        if let n = copies?.pending, n > 0 { Text(session.localized("library.copies.pending", n)) }
                    }
                    .font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(doubtful) { g in
                    group(g, session.localized("library.copies.check"), files, folders, inWhole)
                }
                if !whole.isEmpty {
                    Section(session.localized("library.copies.folders")) {
                        ForEach(whole) { f in
                            row(f.files, icon: "folder", name: folders[f.id]?.name ?? "", place: place(folders[f.id]?.parent_id, folders),
                                note: session.localized("library.copies.folder_note", f.files.count), file: nil, hasMenu: finderRoot != nil) {
                                finderButton(folders[f.id]?.name, folders[f.id]?.parent_id, folders)
                            }
                        }
                    }
                }
                ForEach(sets.filter { ($0.doubt ?? []).isEmpty }) { g in
                    group(g, formatBytes(g.size_bytes), files, folders, inWhole)
                }
                if !kept.isEmpty {
                    Section(session.localized("library.copies.all")) {
                        ForEach(kept) { g in
                            HStack {
                                Text("\(files[g.keep]?.name ?? "") · \(g.files.count)").font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 6)
                                Button(session.localized("library.copies.again")) { choose(g, CopyChoice()) }.font(.scaled(size: 13)).buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .overlay { if busy { ProgressView() } }
            .disabled(busy)
            .safeAreaInset(edge: .bottom) {
                if !going.isEmpty {
                    Button { asking = true } label: {
                        Text(session.localized("library.copies.trash", going.count, formatBytes(going.reduce(0) { $0 + $1.size })))
                            .font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.surface)
                            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(44))
                            .background(theme.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain).disabled(busy).padding(.horizontal, 16).padding(.vertical, 10).background(theme.surface)
                }
            }
            .navigationTitle(session.localized("library.copies"))
            .scrollContentBackground(.hidden).background(theme.surface)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close")) { dismiss() } } }
        }
        .quickLookPreview($preview)
        .onChange(of: preview) { was, now in
            if now == nil, let was { try? FileManager.default.removeItem(at: was.deletingLastPathComponent()) }
        }
        .presentationBackground(theme.surface)
        .frame(minWidth: 340, idealWidth: 520, minHeight: 360, idealHeight: 620)
        .confirmationDialog(session.localized("library.copies.confirm", going.count), isPresented: $asking, titleVisibility: .visible) {
            Button(session.localized("library.to_trash"), role: .destructive) { trash(going.map(\.id)) }
        }
    }

    /// One set: the one that stays, then those that may go.
    private func group(_ g: LibraryCopies.Group, _ title: String, _ files: [String: LibraryFile], _ folders: [String: LibraryFolder], _ inWhole: Set<String>) -> some View {
        Section {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal").foregroundStyle(accent.legible(onDark: theme.isDark)).frame(width: 22)
                words(files[g.keep]?.name ?? "", place(files[g.keep]?.folder_id, folders), session.localized("library.copies.stays"))
                    .accessibilityElement(children: .combine)
                if let f = files[g.keep] { eye(f) }
                #if os(macOS)
                if finderRoot != nil { more(files[g.keep]?.name ?? "") { finderButton(files[g.keep]?.name, files[g.keep]?.folder_id, folders) } }
                #endif
            }
            ForEach(g.spare.filter { !inWhole.contains($0) }, id: \.self) { id in
                row([id], icon: "doc", name: files[id]?.name ?? "", place: place(files[id]?.folder_id, folders), note: (g.doubt ?? []).contains(id) ? session.localized("library.copies.doubt", files[g.keep]?.name ?? "") : nil, file: files[id], hasMenu: true) {
                    finderButton(files[id]?.name, files[id]?.folder_id, folders)
                    Button { choose(g, CopyChoice(keep: id)) } label: { Label(session.localized("library.copies.keep_this"), systemImage: "checkmark.seal") }
                    Button { choose(g, CopyChoice(all: true)) } label: { Label(session.localized("library.copies.keep_all"), systemImage: "square.on.square") }
                }
            }
        } header: { Text(title) }
    }

    private var doubts: Set<String> { Set((copies?.groups ?? []).flatMap { $0.doubt ?? [] }) }
    /// What is in doubt goes only when ticked; the rest, unless unticked.
    private func goes(_ id: String) -> Bool { doubts.contains(id) ? ticked.contains(id) : !spared.contains(id) }

    /// The names of the folders down to this one.
    private func trail(_ folder: String?, _ folders: [String: LibraryFolder]) -> [String] {
        var out: [String] = [], at = folder
        while let id = at, let f = folders[id], out.count < 100 { out.insert(f.name, at: 0); at = f.parent_id }
        return out
    }
    private func place(_ folder: String?, _ folders: [String: LibraryFolder]) -> String {
        let out = trail(folder, folders)
        return out.isEmpty ? session.localized("library.top") : out.joined(separator: " › ")
    }

    private func words(_ name: String, _ place: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
            Text(place).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute).lineLimit(2).truncationMode(.head)
            if let note { Text(note).font(.scaled(size: 11.5)).foregroundStyle(theme.inkSoft) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One that may go, ticked until the member unticks it.
    private func row(_ ids: [String], icon: String, name: String, place: String, note: String?, file: LibraryFile?, hasMenu: Bool, @ViewBuilder menu: () -> some View) -> some View {
        let on = ids.allSatisfy(goes)
        return HStack(spacing: 10) {
            Button { if on { spared.formUnion(ids); ticked.subtract(ids) } else { spared.subtract(ids); ticked.formUnion(ids) } } label: {
                HStack(spacing: 10) {
                    Image(systemName: on ? "trash.circle.fill" : "circle").font(.scaled(size: 17)).foregroundStyle(on ? theme.inkSoft : theme.inkMute).frame(width: 22)
                    words(name, place, note)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            if let file { eye(file) }
            if hasMenu { more(name, menu) }
        }
    }

    private func more(_ name: String, @ViewBuilder _ menu: () -> some View) -> some View {
        Menu(content: menu) { Image(systemName: "ellipsis").font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).frame(width: TypeScale.scaled(30), height: TypeScale.scaled(34)).contentShape(Rectangle()) }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            #endif
            .menuIndicator(.hidden).fixedSize().accessibilityLabel(session.localized("library.actions", name))
    }

    /// Quick Look, as the space bar gives it in the Finder.
    private func eye(_ file: LibraryFile) -> some View {
        Button { Task { await look(at: file) } } label: {
            Group { if opening == file.id { ProgressView().controlSize(.mini) } else { Image(systemName: "eye").font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) } }
                .frame(width: TypeScale.scaled(30), height: TypeScale.scaled(34)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(session.localized("library.copies.look")).accessibilityLabel(session.localized("library.copies.look"))
    }
    private func look(at file: LibraryFile) async {
        guard let api, opening == nil else { return }
        opening = file.id
        defer { opening = nil }
        do { preview = try await api.downloadToShow("/api/files/\(file.id)/raw?download=1", token: token, fallbackName: file.name) }
        catch { notice = session.libraryWords(error) }
    }

    /// The library's folder, when this app runs on the very Mac that holds it.
    private var finderRoot: URL? {
        #if os(macOS)
        guard let place = copies?.place else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        guard gethostname(&name, name.count - 1) == 0, String(cString: name) == place.host else { return nil }
        return URL(fileURLWithPath: place.root, isDirectory: true)
        #else
        return nil
        #endif
    }
    @ViewBuilder private func finderButton(_ name: String?, _ up: String?, _ folders: [String: LibraryFolder]) -> some View {
        #if os(macOS)
        if let root = finderRoot, let name {
            Button {
                let at = trail(up, folders).reduce(root) { $0.appendingPathComponent($1) }.appendingPathComponent(name)
                // Moved a moment ago: the Finder would open on nothing.
                if FileManager.default.fileExists(atPath: at.path) { NSWorkspace.shared.activateFileViewerSelecting([at]) }
                else { notice = session.localized("library.error.refused") }
            } label: { Label(session.localized("library.copies.in_finder"), systemImage: "folder") }
        }
        #endif
    }

    private func choose(_ g: LibraryCopies.Group, _ what: CopyChoice) {
        act { copies = try await $0.put("/api/files/copies/\(g.hash)", body: what, token: token) }
    }
    private func trash(_ ids: [String]) {
        act {
            let did: CopiesTrashed = try await $0.post("/api/files/copies/trash", body: CopiesToTrash(files: ids), token: token)
            notice = did.left > 0 ? session.localized("library.copies.left", did.trashed, did.left) : session.localized("library.copies.done", did.trashed)
            await changed()
        }
    }
    private func act(_ f: @escaping (APIClient) async throws -> Void) {
        guard let api, !busy else { return }
        notice = nil; busy = true
        Task {
            do { try await f(api) } catch { notice = session.libraryWords(error) }
            busy = false
        }
    }
}

// MARK: - Former versions

private struct LibraryVersion: Decodable, Identifiable {
    let version: Int; let size_bytes: Int; let author_id: String?; let written_at: String
    var id: Int { version }
}

@MainActor private func libraryDay(_ s: String, _ session: SessionStore) -> String {
    guard let d = parseServerDate(String(s.prefix(19))) else { return s }
    return d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: session.localeIdentifier ?? Locale.preferredLanguages.first ?? "en")))
}

private struct LibraryVersionsSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.libraryPeople) private var everyone
    let file: LibraryFile
    let changed: () async -> Void
    @State private var versions: [LibraryVersion]?
    @State private var preview: URL?
    @State private var error: String?
    private struct Answer: Decodable { let versions: [LibraryVersion] }
    private var api: APIClient? { session.serverURL.map { APIClient(baseURL: $0) } }

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
                Section {
                    ForEach(versions ?? []) { v in
                        HStack {
                            Button { Task { await look(v) } } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(libraryDay(v.written_at, session)).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                                    Text([v.author_id == session.activeUserId ? "" : session.libraryName(v.author_id, everyone), formatBytes(v.size_bytes)].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button(session.localized("library.restore")) { Task { await restore(v) } }.font(.scaled(size: 13)).buttonStyle(.borderless)
                        }
                    }
                    if versions?.isEmpty == true { Text(session.localized("library.versions_none")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
                } footer: { Text(session.localized("library.versions_hint")) }
            }
            .overlay { if versions == nil, error == nil { ProgressView() } }
            .navigationTitle(file.name)
            .scrollContentBackground(.hidden).background(theme.surface)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close")) { dismiss() } } }
        }
        .presentationBackground(theme.surface)
        .frame(minWidth: 340, idealWidth: 420, minHeight: 320, idealHeight: 420)
        .quickLookPreview($preview)
        .task {
            do { let a: Answer? = try await api?.get("/api/files/\(file.id)/versions", token: session.tokenForActiveUser); versions = a?.versions }
            catch { self.error = session.libraryWords(error) }
        }
    }
    private func look(_ v: LibraryVersion) async {
        do { preview = try await api?.downloadToShow("/api/files/\(file.id)/raw?download=1&version=\(v.version)", token: session.tokenForActiveUser, fallbackName: file.name) }
        catch { self.error = session.libraryWords(error) }
    }
    private func restore(_ v: LibraryVersion) async {
        guard let api else { return }
        do {
            let _: Named = try await api.post("/api/files/\(file.id)/versions/\(v.version)/restore", body: NoBody(), token: session.tokenForActiveUser)
            await changed(); dismiss()
        } catch { self.error = session.libraryWords(error) }
    }
}

// MARK: - The trash, and what Maurice arranged

private struct LibraryPastSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.libraryPeople) private var everyone
    let changed: () async -> Void

    private struct Trashed: Decodable, Identifiable { let kind: String; let id: String; let name: String; let size_bytes: Int; let goes_at: String }
    private struct Trash: Decodable { let trash: [Trashed] }
    private struct Arrangement: Decodable, Identifiable { let id: String; let created_at: String; let undone_at: String?; let items: Int }
    private struct Arrangements: Decodable { let arrangements: [Arrangement] }
    private struct Undone: Decodable { let undone: Int; let left: [String] }

    @State private var trash: [Trashed]?
    @State private var arrangements: [Arrangement] = []
    @State private var emptying = false
    @State private var undoing: Arrangement?
    @State private var notice: String?
    private var api: APIClient? { session.serverURL.map { APIClient(baseURL: $0) } }
    private var token: String? { session.tokenForActiveUser }

    var body: some View {
        NavigationStack {
            List {
                if let notice { Text(notice).font(.scaled(size: 13)).foregroundStyle(theme.ink) }
                Section(session.localized("library.trash")) {
                    ForEach(trash ?? []) { t in
                        HStack {
                            Image(systemName: t.kind == "folder" ? "folder" : "doc").foregroundStyle(theme.inkMute)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.name).font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(1).truncationMode(.middle)
                                Text(session.localized("library.goes_on", libraryDay(t.goes_at, session))).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute)
                            }
                            Spacer(minLength: 6)
                            Button(session.localized("library.restore")) {
                                Task { await act { let _: Done = try await $0.post("/api/files/trash/\(t.id)/restore", body: NoBody(), token: token) } }
                            }.font(.scaled(size: 13)).buttonStyle(.borderless)
                        }
                    }
                    if trash?.isEmpty == true { Text(session.localized("library.trash_none")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft) }
                    else if trash != nil { Button(session.localized("library.trash_empty"), role: .destructive) { emptying = true }.font(.scaled(size: 13)) }
                }
                if !arrangements.isEmpty {
                    Section {
                        ForEach(arrangements) { a in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(libraryDay(a.created_at, session)).font(.scaled(size: 14)).foregroundStyle(theme.ink)
                                    Text(session.localized("library.arranged_items", a.items)).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute)
                                }
                                Spacer(minLength: 6)
                                if a.undone_at != nil { Text(session.localized("library.undone")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute) }
                                else { Button(session.localized("library.undo")) { undoing = a }.font(.scaled(size: 13)).buttonStyle(.borderless) }
                            }
                        }
                    } header: { Text(session.localized("library.arranged")) } footer: { Text(session.localized("library.arranged_hint")) }
                }
            }
            .overlay { if trash == nil, notice == nil { ProgressView() } }
            .navigationTitle(session.localized("library.past"))
            .scrollContentBackground(.hidden).background(theme.surface)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("common.close")) { dismiss() } } }
        }
        .presentationBackground(theme.surface)
        .frame(minWidth: 340, idealWidth: 440, minHeight: 360, idealHeight: 520)
        .task { await load() }
        .confirmationDialog(session.localized("library.trash_confirm"), isPresented: $emptying, titleVisibility: .visible) {
            Button(session.localized("library.trash_empty"), role: .destructive) { Task { await act { try await $0.delete("/api/files/trash", token: token) } } }
        }
        .confirmationDialog(session.localized("library.undo_confirm"), isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }), titleVisibility: .visible) {
            Button(session.localized("library.undo")) {
                guard let a = undoing else { return }
                undoing = nil
                Task {
                    await act {
                        let r: Undone = try await $0.post("/api/files/arrangements/\(a.id)/undo", body: NoBody(), token: token)
                        if !r.left.isEmpty { notice = session.localized("library.undo_left", r.left.prefix(8).joined(separator: ", ")) }
                    }
                }
            }
        }
    }

    private func load() async {
        guard let api else { return }
        do {
            let t: Trash = try await api.get("/api/files/trash", token: token)
            trash = t.trash
            let a: Arrangements = try await api.get("/api/files/arrangements", token: token)
            arrangements = a.arrangements
        } catch { notice = session.libraryWords(error) }
    }
    private func act(_ f: (APIClient) async throws -> Void) async {
        guard let api else { return }
        notice = nil
        do { try await f(api) } catch { notice = session.libraryWords(error) }
        await load(); await changed()
    }
}
