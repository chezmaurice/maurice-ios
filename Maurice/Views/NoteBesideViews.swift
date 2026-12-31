import SwiftUI

// ── A note beside the conversation ──────────────────────────────
//
// A note opens next to the thread, like a document: a column on iPad and Mac,
// a sheet on iPhone. Asked for a change, Maurice makes it there (server:
// services/conversationNotes.ts); what changed is marked, and can be undone.
// A note others read is not changed before the member agrees. The page itself
// is `NotePageView`; here is what the conversation adds to it.

/// The note a conversation is about, and what became of the changes made there.
struct ServerNoteState: Decodable, Equatable {
    struct Note: Decodable, Equatable {
        let owner_id: String
        let slug: String
        let title: String
        let locale: String
    }
    struct Change: Decodable, Equatable {
        let id: String
        /// applied | proposed | undone | refused | replaced | outdated
        let state: String
        let can_undo: Bool
    }
    struct Latest: Decodable, Equatable {
        let id: String
        let state: String
        let title_before: String
        let text_before: String
        let title_after: String
        let text_after: String
    }
    let note: Note?
    let changes: [Change]
    let latest: Latest?

    func isAbout(_ n: ServerGardenNote) -> Bool { note?.owner_id == n.owner_id && note?.slug == n.slug }
}

// MARK: What changed

/// Two states of a note's text, side by side: its paragraphs — a list's items
/// one by one — kept, added or taken out.
enum NoteDiff {
    enum Kind { case same, added, removed }
    struct Run: Identifiable {
        let id: Int
        let kind: Kind
        let text: String
    }
    private struct Block: Hashable {
        let text: String
        /// Follows the one before it without a blank line: an item of a list.
        let tight: Bool
        static func == (a: Block, b: Block) -> Bool { a.text == b.text }
        func hash(into h: inout Hasher) { h.combine(text) }
    }

    static func runs(from before: String, to after: String) -> [Run] {
        let old = blocks(before), new = blocks(after)
        let changes = new.difference(from: old)
        var gone: [Int: Block] = [:], fresh = Set<Int>()
        for c in changes {
            switch c {
            case .remove(let i, let b, _): gone[i] = b
            case .insert(let i, _, _): fresh.insert(i)
            }
        }
        var marked: [(Kind, Block)] = []
        var o = 0, n = 0
        while o < old.count || n < new.count {
            if o < old.count, let b = gone[o] { marked.append((.removed, b)); o += 1 }
            else if n < new.count, fresh.contains(n) { marked.append((.added, new[n])); n += 1 }
            else if n < new.count { marked.append((.same, new[n])); o += 1; n += 1 }
            else { break }
        }
        var out: [Run] = []
        for (kind, block) in marked {
            if let last = out.last, last.kind == kind {
                out[out.count - 1] = Run(id: last.id, kind: kind, text: last.text + (block.tight ? "\n" : "\n\n") + block.text)
            } else {
                out.append(Run(id: out.count, kind: kind, text: block.text))
            }
        }
        return out
    }

    private static func blocks(_ text: String) -> [Block] {
        var out: [Block] = [], held: [String] = [], fenced = false
        func close() {
            guard !held.isEmpty else { return }
            out += items(held)
            held = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle() }
            if !fenced, line.trimmingCharacters(in: .whitespaces).isEmpty { close() } else { held.append(line) }
        }
        close()
        return out
    }

    /// A list of points, item by item. A numbered one stays whole: cut in two,
    /// it would count from one again.
    private static func items(_ lines: [String]) -> [Block] {
        func isItem(_ l: String) -> Bool { l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix("+ ") }
        guard let first = lines.first, isItem(first),
              lines.allSatisfy({ isItem($0) || $0.hasPrefix(" ") || $0.hasPrefix("\t") }) else {
            return [Block(text: lines.joined(separator: "\n"), tight: false)]
        }
        var out: [[String]] = []
        for l in lines { if isItem(l) { out.append([l]) } else { out[out.count - 1].append(l) } }
        return out.enumerated().map { Block(text: $1.joined(separator: "\n"), tight: $0 > 0) }
    }
}

/// The note's text with what changed marked in it.
struct NoteChangesText: View {
    @Environment(\.mauriceTheme) private var theme
    let before: String
    let after: String
    /// What was taken out is shown struck through: while a change is only
    /// proposed, the member has to see all of it.
    let showsRemoved: Bool
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(NoteDiff.runs(from: before, to: after).filter { showsRemoved || $0.kind != .removed }) { run in
                switch run.kind {
                case .same:
                    ReplyText(markdown: NoteLinks.marked(run.text))
                case .added:
                    ReplyText(markdown: NoteLinks.marked(run.text))
                        .modifier(Mark(color: accent))
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(L("note.beside.added"))
                case .removed:
                    Text(run.text)
                        .font(.scaled(size: 15)).strikethrough().foregroundStyle(theme.inkMute)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(Mark(color: theme.inkMute, faint: true))
                        .accessibilityLabel(L("note.beside.removed") + " " + run.text)
                }
            }
        }
    }

    private struct Mark: ViewModifier {
        let color: Color
        var faint = false
        func body(content: Content) -> some View {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5).padding(.horizontal, 10)
                .background(color.opacity(faint ? 0.06 : 0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .leading) { Capsule().fill(color.opacity(faint ? 0.3 : 0.8)).frame(width: 3).padding(.vertical, 3) }
                .padding(.horizontal, -10)
        }
    }
}

// MARK: In the thread

/// The line a reply leaves when Maurice changed the note, or proposes to.
struct NoteChangeCard: View {
    @Environment(ChatService.self) private var chat
    @Environment(\.mauriceTheme) private var theme
    let data: JSONValue
    @State private var busy = false

    private var id: String { data["change"]?.string("id") ?? "" }
    private var now: ServerNoteState.Change? { chat.aboutNote?.changes.first { $0.id == id } }
    private var state: String { now?.state ?? data["change"]?.string("state") ?? "" }

    private var words: String {
        switch state {
        case "proposed": return L("note.change.proposed")
        case "undone": return L("note.change.undone")
        case "refused": return L("note.change.refused")
        case "replaced": return L("note.change.replaced")
        case "outdated": return L("note.change.outdated")
        default: return L("note.change.applied")
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state == "undone" || state == "refused" ? "arrow.uturn.backward" : "pencil.line")
                .font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
            Text(words).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
            if now?.can_undo == true {
                dot
                action("note.change.undo") { await chat.settleNote(id, "undo") }
            } else if now?.state == "proposed" {
                dot
                action("note.change.accept") { await chat.settleNote(id, "accept") }
                dot
                action("note.change.refuse") { await chat.settleNote(id, "refuse") }
            }
        }
        .disabled(busy)
        .opacity(busy ? 0.5 : 1)
    }

    private var dot: some View { Text("·").foregroundStyle(theme.inkMute).accessibilityHidden(true) }
    private func action(_ key: String, _ run: @escaping () async -> Void) -> some View {
        Button {
            busy = true
            Task { await run(); busy = false }
        } label: {
            Text(L(key)).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(theme.ink)
                .frame(minHeight: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Above the composer once the note is closed: the conversation is still about
/// it. Opens it again, or lets go of it.
struct NoteJoinedLine: View {
    @Environment(ChatService.self) private var chat
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme

    var body: some View {
        if let n = chat.aboutNote?.note, chat.besideNote == nil {
            HStack(spacing: 8) {
                Button {
                    if let found = gardens.note(n.owner_id, n.slug) { Task { await chat.openBeside(found) } }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "note.text").font(.scaled(size: 13))
                        Text(L("note.beside.joined", n.title)).lineLimit(1)
                        Text("·").foregroundStyle(theme.inkMute)
                        Text(L("note.beside.reopen")).fontWeight(.semibold).foregroundStyle(theme.ink).fixedSize()
                    }
                    .font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                    .frame(minHeight: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(gardens.note(n.owner_id, n.slug) == nil)
                Button { Task { await chat.partFromNote() } } label: {
                    Image(systemName: "xmark").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(theme.inkMute)
                        .frame(width: 32, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("note.beside.part")).accessibilityLabel(L("note.beside.part"))
            }
            .padding(.leading, 14).padding(.trailing, 4)
            .background(theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.rule, lineWidth: 0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#if os(iOS)
/// iPhone: the note as a sheet over the conversation, with a field of its own
/// at the foot. Whole to read; half once a change is asked for, so that the
/// answer is read above it while the note changes below.
struct NoteBesideSheet: View {
    @Environment(ChatService.self) private var chat
    @Environment(AIConsentStore.self) private var aiConsent
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    let note: ServerGardenNote
    let onAsk: (String) async -> Bool
    @Binding var detent: PresentationDetent
    @State private var wish = ""
    @FocusState private var asking: Bool

    private var ready: Bool { !wish.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !chat.isStreaming }

    var body: some View {
        NotePageView(note: note, beside: true)
            .id(note.id)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if chat.besideWritable, gardens.drafts[note.id] == nil, aiConsent.mayUseAI, !chat.isRoom { field }
            }
            .background(theme.bg)
            // Changed by hand: the whole height, above the keyboard.
            .onChange(of: gardens.drafts[note.id] != nil) { _, writing in if writing { detent = .large } }
        // Asked from in here: under the sheet, nobody would see the question.
        .modifier(NoteDeletion(gardens: gardens))
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(L("note.beside.ask"), text: $wish, axis: .vertical)
                .lineLimit(1...4)
                .font(.scaled(size: 16)).foregroundStyle(theme.ink)
                .focused($asking)
                .accessibilityLabel(L("note.beside.ask"))
                .padding(.vertical, 11)
            if chat.isStreaming {
                Button { chat.stop() } label: { disc("stop.fill") }
                    .buttonStyle(.plain).accessibilityLabel(L("note.beside.stop"))
            } else {
                Button(action: send) { disc("arrow.up") }
                    .buttonStyle(.plain).disabled(!ready).opacity(ready ? 1 : 0.35)
                    .accessibilityLabel(L("note.beside.send"))
            }
        }
        .padding(.leading, 16).padding(.trailing, 6)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(theme.bg)
    }

    private func disc(_ icon: String) -> some View {
        Image(systemName: icon).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(theme.bg)
            .frame(width: 32, height: 32).background(theme.ink, in: Circle())
            .padding(6).contentShape(Rectangle())
    }

    private func send() {
        guard ready else { return }
        let said = wish.trimmingCharacters(in: .whitespacesAndNewlines), typed = wish
        wish = ""
        asking = false
        withAnimation { detent = .medium }
        Task { if await !onAsk(said), wish.isEmpty { wish = typed } }
    }
}
#endif
