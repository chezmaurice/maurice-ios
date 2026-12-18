import SwiftUI

// ── A conversation's documents ───────────────────────────────────
//
// A document is a text that Maurice writes and revises beside the thread,
// turn by turn, for everyone in the conversation (server:
// services/conversationDocuments.ts). Here: the button that opens it, the
// card a reply leaves when Maurice wrote in it, and the panel itself — read,
// changed by hand (one person at a time), its past states, a file of it, a
// copy in one's notes.

// MARK: The button in the conversation's bar

/// Shown once the conversation has a document. One document opens at a tap;
/// several are offered in a menu.
struct DocumentsButton: View {
    @Environment(ChatService.self) private var chat
    @Environment(\.mauriceTheme) private var theme
    var inToolbar = false

    var body: some View {
        let docs = chat.documents ?? []
        if docs.count == 1, let only = docs.first {
            Button { toggle(only.id) } label: { label }
                .buttonStyle(.plain)
                .help(L("document.open_help"))
                .accessibilityLabel(L("document.open_help"))
        } else if docs.count > 1 {
            Menu {
                ForEach(docs) { d in
                    Button(d.title.isEmpty ? L("document.untitled") : d.title) { chat.shownDocumentId = d.id }
                }
            } label: { label }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("document.open_help"))
            .accessibilityLabel(L("document.open_help"))
        }
    }

    private func toggle(_ id: String) {
        chat.shownDocumentId = chat.shownDocumentId == id ? nil : id
    }

    @ViewBuilder private var label: some View {
        if inToolbar {
            Image(systemName: chat.shownDocumentId == nil ? "doc.text" : "doc.text.fill")
        } else {
            Image(systemName: chat.shownDocumentId == nil ? "doc.text" : "doc.text.fill")
                .font(.scaled(size: 16, weight: .medium))
                .foregroundStyle(theme.inkSoft)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }
}

// MARK: The card under a reply

/// What a reply leaves when Maurice wrote in a document: its title, what he
/// did, and a way to it.
struct DocumentCard: View {
    @Environment(ChatService.self) private var chat
    @Environment(\.mauriceTheme) private var theme
    let data: JSONValue

    private var id: String { data["document"]?.string("id") ?? "" }
    private var title: String { data["document"]?.string("title") ?? "" }
    private var version: Int { data["document"]?.int("version") ?? 0 }
    /// Taken away since: the card stays, and opens nothing.
    private var gone: Bool { chat.documents != nil && !(chat.documents ?? []).contains { $0.id == id } }

    private var what: String {
        switch data.string("action") {
        case "created": return L("document.card.created")
        case "rewritten": return L("document.card.rewritten")
        default: return L("document.card.edited")
        }
    }

    var body: some View {
        Button { if !gone { chat.shownDocumentId = id } } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text")
                    .font(.scaled(size: 20))
                    .foregroundStyle(theme.inkSoft)
                    .frame(width: 36, height: 44)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.surfaceAlt))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.isEmpty ? L("document.untitled") : title)
                        .font(.scaled(size: 14.5, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(gone ? L("document.card.gone") : "\(what) · " + L("document.version", version))
                        .font(.scaled(size: 12))
                        .foregroundStyle(theme.inkMute)
                }
                Spacer(minLength: 8)
                if !gone {
                    Image(systemName: "chevron.right")
                        .font(.scaled(size: 12, weight: .semibold))
                        .foregroundStyle(theme.inkMute)
                }
            }
            .padding(12)
            .frame(maxWidth: 420, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(gone)
    }
}

// MARK: The panel

/// The document beside the thread: a column on iPad and Mac, a sheet on
/// iPhone. It follows the socket — when Maurice or someone else changes the
/// document, the text here is read again, unless this member is in the middle
/// of changing it by hand.
struct DocumentPanel: View {
    @Environment(ChatService.self) private var chat
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let documentId: String

    @State private var doc: ServerDocument?
    @State private var loadError: String?
    @State private var notice: String?
    @State private var editing = false
    @State private var draftTitle = ""
    @State private var draft = ""
    @State private var saving = false
    @State private var showVersions = false
    @State private var confirmDelete = false
    @State private var exported: URL?
    @State private var showMover = false
    @State private var busy = false

    /// What the conversation's list says of it now (version, who holds it).
    private var listed: ServerDocument? { chat.documents?.first { $0.id == documentId } }
    private var holder: ServerDocument.Person? {
        guard let by = listed?.editing?.by, by.id != session.activeUserId else { return nil }
        return by
    }
    /// Whoever made the document or opened the conversation may delete it.
    private var mayDelete: Bool {
        doc?.created_by?.id == session.activeUserId
            || chat.participants.contains { $0.member_id == session.activeUserId && $0.role == "owner" }
    }
    /// A conversation received from another household is read, never changed.
    private var readOnly: Bool { chat.activeReceivedFrom != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(theme.rule)
            if let holder, !editing {
                banner(L("document.being_edited", holder.display_name), symbol: "pencil.line")
            }
            if let notice { banner(notice, symbol: "info.circle") }
            content
        }
        .background(theme.bg)
        .task(id: documentId) { await load() }
        // Maurice wrote in it, or someone saved: read it again.
        .onChange(of: listed?.version) { _, v in
            guard let v, v != doc?.version, !editing else { return }
            Task { await load() }
        }
        // Holding it is renewed while the editor is open; the server lets go
        // of a hold nobody renews.
        .task(id: editing) {
            guard editing else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(50))
                if Task.isCancelled { break }
                do { _ = try await chat.holdDocument(documentId) }
                catch {
                    // The hold was lost (someone else took it after it lapsed):
                    // said now, not at the save.
                    if case APIError.server(423, _) = error { notice = L("document.refused.hold_lost") }
                }
            }
        }
        .onDisappear { if editing { Task { await chat.releaseDocument(documentId) } } }
        .sheet(isPresented: $showVersions) {
            if let doc {
                DocumentVersionsSheet(document: doc, mayRestore: holder == nil && !readOnly) { restored in self.doc = restored }
                    #if os(macOS)
                    .frame(minWidth: 520, minHeight: 480)
                    #endif
            }
        }
        .confirmationDialog(L("document.delete.confirm"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("document.delete"), role: .destructive) { Task { await remove() } }
            Button(L("common.cancel"), role: .cancel) {}
        }
        .fileMover(isPresented: $showMover, file: exported) { _ in exported = nil }
    }

    // The title, and what can be done with the document.
    private var header: some View {
        HStack(spacing: 10) {
            if editing {
                TextField(L("document.title_field"), text: $draftTitle)
                    .textFieldStyle(.plain)
                    .font(.scaled(size: 16, weight: .semibold))
                    .foregroundStyle(theme.ink)
                Button(L("common.cancel")) { Task { await cancelEditing() } }
                    .disabled(saving)
                Button(L("common.save")) { Task { await save() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(saving || draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text((doc?.title ?? listed?.title).flatMap { $0.isEmpty ? nil : $0 } ?? L("document.untitled"))
                        .font(.scaled(size: 16, weight: .semibold))
                        .foregroundStyle(theme.ink)
                        .lineLimit(2)
                    if let doc { Text(byline(doc)).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if busy { ProgressView().controlSize(.small) }
                Menu {
                    if !readOnly {
                        Button { Task { await startEditing() } } label: { Label(L("document.edit"), systemImage: "pencil") }
                            .disabled(holder != nil)
                    }
                    Button { showVersions = true } label: { Label(L("document.versions"), systemImage: "clock.arrow.circlepath") }
                    Divider()
                    Button { Task { await export("docx") } } label: { Label(L("document.export.word"), systemImage: "doc.richtext") }
                    Button { Task { await export("pdf") } } label: { Label(L("document.export.pdf"), systemImage: "doc.viewfinder") }
                    Button { Task { await export("md") } } label: { Label(L("document.export.markdown"), systemImage: "doc.plaintext") }
                    Divider()
                    Button { Task { await keep() } } label: { Label(L("document.keep"), systemImage: "tray.and.arrow.down") }
                    if mayDelete && !readOnly {
                        Divider()
                        Button(role: .destructive) { confirmDelete = true } label: { Label(L("document.delete"), systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.scaled(size: 17))
                        .foregroundStyle(theme.inkSoft)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(doc == nil)
                Button { chat.shownDocumentId = nil } label: {
                    Image(systemName: "xmark")
                        .font(.scaled(size: 13, weight: .semibold))
                        .foregroundStyle(theme.inkSoft)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("common.close"))
            }
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 10)
    }

    @ViewBuilder private var content: some View {
        if editing {
            TextEditor(text: $draft)
                .font(.scaled(size: kBodyFont - 1, design: .monospaced))
                .foregroundStyle(theme.ink)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .disabled(saving)
        } else if let doc {
            ScrollView {
                ReplyText(markdown: doc.content ?? "")
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 22).padding(.vertical, 18)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } else if let loadError {
            VStack(spacing: 10) {
                Text(loadError).font(.scaled(size: 13)).foregroundStyle(theme.inkMute).multilineTextAlignment(.center)
                Button(L("document.retry")) { Task { await load() } }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func banner(_ text: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.scaled(size: 12))
            Text(text).font(.scaled(size: 12.5))
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.inkSoft)
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(theme.surfaceAlt)
    }

    /// "Version 4 · Maurice, for Anna" / "Version 5 · Anna".
    private func byline(_ d: ServerDocument) -> String {
        let v = L("document.version", d.version)
        let who = d.updated_by?.display_name ?? ""
        if d.updated_via == "maurice" {
            return who.isEmpty ? "\(v) · Maurice" : "\(v) · " + L("document.by_maurice_for", who)
        }
        return who.isEmpty ? v : "\(v) · \(who)"
    }

    // MARK: Actions

    private func load() async {
        do {
            doc = try await chat.document(documentId)
            loadError = nil
        } catch {
            if case APIError.server(404, _) = error { chat.shownDocumentId = nil; return }
            if doc == nil { loadError = error.localizedDescription }
        }
    }

    private func startEditing() async {
        notice = nil
        do {
            let held = try await chat.holdDocument(documentId)
            doc = held
            draftTitle = held.title
            draft = held.content ?? ""
            editing = true
        } catch {
            notice = words(for: error)
        }
    }

    private func cancelEditing() async {
        editing = false
        await chat.releaseDocument(documentId)
        await load()
    }

    private func save() async {
        guard let base = doc?.version else { return }
        saving = true
        defer { saving = false }
        do {
            doc = try await chat.saveDocument(documentId, title: draftTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                                              content: draft, base: base)
            editing = false
            notice = nil
        } catch {
            // What was typed stays in the editor: nothing is lost to a refusal.
            notice = words(for: error)
        }
    }

    private func export(_ format: String) async {
        guard let doc else { return }
        busy = true
        defer { busy = false }
        do {
            exported = try await chat.exportDocument(doc.id, format: format, title: doc.title)
            showMover = true
        } catch {
            notice = words(for: error)
        }
    }

    private func keep() async {
        busy = true
        defer { busy = false }
        do {
            let title = try await chat.keepDocument(documentId)
            notice = L("document.kept", title)
        } catch {
            notice = L("document.keep_failed")
        }
    }

    private func remove() async {
        do {
            try await chat.deleteDocument(documentId)
            chat.shownDocumentId = nil
        } catch {
            notice = words(for: error)
        }
    }

    /// The server's refusals, in the member's words.
    private func words(for error: Error) -> String {
        guard case APIError.server(let status, let code) = error else { return error.localizedDescription }
        switch (status, code) {
        case (423, _): return L("document.refused.being_edited")
        case (409, "stale"): return L("document.refused.stale")
        case (403, "ai_consent"): return L("document.refused.ai_consent")
        case (403, "read_only"): return L("document.refused.read_only")
        case (403, _): return L("document.refused.forbidden")
        case (413, _): return L("document.refused.too_long")
        default: return code
        }
    }
}

// MARK: Past states

/// The document's earlier states, newest first: who wrote each, and a way
/// back to it. Going back makes a new version; nothing is lost.
private struct DocumentVersionsSheet: View {
    @Environment(ChatService.self) private var chat
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let document: ServerDocument
    /// Not while someone else is changing it by hand, nor in a conversation
    /// that is only read.
    var mayRestore = true
    var onRestored: (ServerDocument) -> Void

    @State private var versions: [ServerDocumentVersion]?
    @State private var shown: ChatService.DocumentVersionText?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if let shown {
                    ScrollView {
                        ReplyText(markdown: shown.content)
                            .frame(maxWidth: 720, alignment: .leading)
                            .padding(20)
                            .frame(maxWidth: .infinity)
                    }
                } else if let versions {
                    List(versions) { v in
                        Button { Task { await open(v.version) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("document.version", v.version)).font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.ink)
                                    Text(author(v)).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                                }
                                Spacer()
                                if v.version == document.version {
                                    Text(L("document.versions.current")).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else if let error {
                    Text(error).foregroundStyle(theme.inkMute).padding(24)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(shown.map { L("document.version", $0.version) } ?? L("document.versions"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if shown != nil {
                        Button(L("document.versions.back")) { shown = nil }
                    } else {
                        Button(L("common.close")) { dismiss() }
                    }
                }
                if mayRestore, let shown, shown.version != document.version {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("document.versions.restore")) { Task { await restore(shown.version) } }
                    }
                }
            }
        }
        .task {
            do { versions = try await chat.documentVersions(document.id) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func author(_ v: ServerDocumentVersion) -> String {
        let who = v.author?.display_name ?? ""
        let day = String(v.created_at.prefix(16)).replacingOccurrences(of: "T", with: " ")
        let by = v.via == "maurice" ? (who.isEmpty ? "Maurice" : L("document.by_maurice_for", who)) : who
        return by.isEmpty ? day : "\(by) · \(day)"
    }

    private func open(_ version: Int) async {
        do { shown = try await chat.documentVersion(document.id, version) }
        catch { self.error = error.localizedDescription }
    }

    private func restore(_ version: Int) async {
        do {
            onRestored(try await chat.restoreDocument(document.id, version: version, base: document.version))
            dismiss()
        } catch {
            self.error = error.localizedDescription
            shown = nil
        }
    }
}
