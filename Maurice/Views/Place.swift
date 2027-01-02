import SwiftUI

/// Where a turn went: one sign and one word per place, whatever the number of
/// calls and of things found there. The line under a reply is made of these;
/// the drawer behind it has the detail.
enum Place: String, CaseIterable {
    case notes, books, conversations, web, mail, messages, files, calendar
    case people, tasks, project, themes, document, help, other

    var symbol: String {
        switch self {
        case .notes: return "pencil.line"
        case .books: return "book"
        case .conversations: return "bubble.left"
        case .web: return "globe"
        case .mail: return "envelope"
        case .messages: return "ellipsis.message"
        case .files: return "folder"
        case .calendar: return "calendar"
        case .people: return "person.2"
        case .tasks: return "checklist"
        case .project: return "bolt"
        case .themes: return "circle.hexagongrid"
        case .document: return "doc.text"
        case .help: return "questionmark.circle"
        case .other: return "wrench.adjustable"
        }
    }

    /// The place a tool works in. MCP tools are namespaced "server__tool".
    static func of(tool: String) -> Place {
        switch tool {
        case "web_search", "read_web_page": return .web
        case "edit_note": return .notes
        case "write_document", "edit_document": return .document
        case "domain_brief", "remember_fact": return .themes
        case "maurice_docs": return .help
        default: break
        }
        let parts = tool.components(separatedBy: "__")
        guard parts.count > 1 else { return tool.hasSuffix("_file") || tool.hasSuffix("_files") ? .files : .other }
        switch parts[0] {
        case "corpus", "garden", "thoughts": return .notes
        case "calibre", "readwise": return .books
        case "email", "mail": return .mail
        case "messages": return .messages
        case "calendar": return .calendar
        case "contacts": return .people
        case "tasks": return .tasks
        case "action": return .project
        case "domains": return .themes
        default: return .other
        }
    }

    /// The place of something the memory search found.
    static func of(sourceKind kind: String) -> Place {
        switch kind {
        case "book": return .books
        case "conversation": return .conversations
        case "web": return .web
        default: return .notes
        }
    }

    /// The places of a turn, in the order it first went there. From the steps
    /// when the turn was watched: they know every call, those that returned
    /// nothing to draw included. A thread reloaded from scratch has only the
    /// blocks; a purpose-built card among them is drawn under the reply.
    static func visited(steps: [ToolStep], blocks: [DataBlock]) -> [Place] {
        var out: [Place] = []
        func add(_ p: Place) { if !out.contains(p) { out.append(p) } }
        func found(_ block: DataBlock) {
            for item in block.data["results"]?.arrayValue ?? [] { add(of(sourceKind: item.string("kind"))) }
        }
        if steps.isEmpty {
            for block in blocks {
                switch block.data.cardKind {
                case "sources": block.data.string("origin") == "web" ? add(.web) : found(block)
                case nil: add(of(tool: block.tool))
                default: break
                }
            }
            return out
        }
        for step in steps {
            guard step.tool == "corpus__search" else { add(of(tool: step.tool)); continue }
            let hits = blocks.filter { $0.data.cardKind == "sources" && $0.data.string("origin") != "web" }
            hits.forEach(found)
            // Nothing found yet, or at all: it looked there all the same.
            if step.running || hits.isEmpty { add(.notes) }
        }
        return out
    }

    var name: String { L("chat.place.\(rawValue)") }

    /// "Notes, web, courrier".
    static func line(_ places: [Place]) -> String {
        let all = places.map(\.name).joined(separator: ", ")
        return all.prefix(1).uppercased() + all.dropFirst()
    }

    /// What Maurice says he is doing while a tool runs.
    static func doing(_ tool: String) -> String {
        if tool == "corpus__search" { return L("chat.doing.memory") }
        if tool == "read_web_page" { return L("chat.doing.page") }
        let place = of(tool: tool)
        let verb = tool.components(separatedBy: "__").last ?? tool
        let changes = ["create", "update", "edit", "add", "write", "delete", "move", "archive", "mark", "send",
                       "arrange", "duplicate", "rename", "restore"].contains { verb.hasPrefix($0) }
        let apart: Set<Place> = [.notes, .mail, .files, .calendar]
        return L("chat.doing.\(place.rawValue)" + (changes && apart.contains(place) ? ".write" : ""))
    }
}

/// The signs that lead the line: thin, unframed; the one at work in full ink.
struct PlaceMarks: View {
    @Environment(\.mauriceTheme) private var theme
    let places: [Place]
    var now: Set<Place> = []

    var body: some View {
        HStack(spacing: 9) {
            ForEach(places, id: \.self) { place in
                let busy = now.contains(place)
                Image(systemName: place.symbol)
                    .font(.scaled(size: 14, weight: busy ? .medium : .light))
                    .foregroundStyle(busy ? theme.ink : theme.inkMute)
                    .transition(.opacity)
            }
        }
        .fixedSize()
        // The words beside them say it.
        .accessibilityHidden(true)
    }
}
