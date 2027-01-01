import SwiftUI

// What the actions of a project may call beyond it: functions of its owner's
// tools, switched on one by one (the server's services/actions/tools.ts).

struct ProjectTools: Decodable, Equatable {
    struct Function: Decodable, Equatable, Identifiable {
        let name: String; let description: String
        /// It changes something: it waits for a press in a view.
        var changes: Bool
        /// Of a server they added: it says it only reads, and may be believed.
        let says: Bool?
        var on: Bool
        /// The actions that say they use it.
        let used_by: [String]
        var id: String { name }
    }
    struct Tool: Decodable, Equatable, Identifiable { let id: String; let title: String; let icon: String; var functions: [Function] }
    /// Switched on or asked for, and not there now.
    struct Away: Decodable, Equatable, Identifiable { let name: String; let on: Bool; let used_by: [String]; var id: String { name } }
    struct Use: Decodable, Equatable { let action: String; let tool: String; let summary: String; let at: String }
    /// False when the tools could not be asked.
    let available: Bool
    let shared: Bool
    var tools: [Tool]
    let away: [Away]
    let uses: [Use]

    var on: [String] { tools.flatMap(\.functions).filter(\.on).map(\.name) + away.filter(\.on).map(\.name) }
}

extension SessionStore {
    /// A function by the name we give it, or else its own, made readable.
    func toolFunction(_ name: String) -> String {
        let key = "project.tools.fn.\(name)", said = localized(key)
        if said != key { return said }
        let own = (name.components(separatedBy: "__").last ?? name).replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return own.prefix(1).uppercased() + own.dropFirst()
    }
    func toolTitle(_ tool: ProjectTools.Tool) -> String {
        let key = "project.tools.of.\(tool.id)", said = localized(key)
        return said != key ? said : tool.title
    }
}

struct ProjectToolsView: View {
    @Environment(ProjectsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let project: String
    @Binding var tools: ProjectTools
    let accent: Color

    @State private var open: Set<String> = []
    @State private var failed = false
    /// One change at a time goes to the server, the last one said.
    @State private var saving: Task<Void, Never>?

    private var tint: Color { accent.legible(onDark: theme.isDark) }
    private var asked: [ProjectTools.Function] { tools.tools.flatMap(\.functions).filter { !$0.on && !$0.used_by.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                words("project.tools.what")
                if tools.shared { words("project.tools.shared") }
                if !tools.available { words("project.tools.unavailable") }
                if failed { Text(session.localized("project.failed")).font(.scaled(size: 12)).foregroundStyle(.red) }
            }
            if !asked.isEmpty || tools.away.contains(where: { !$0.used_by.isEmpty }) {
                part("project.tools.asked") {
                    ForEach(asked) { row($0) }
                    ForEach(tools.away.filter { !$0.used_by.isEmpty }) { a in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.toolFunction(a.name)).font(.scaled(size: 15)).foregroundStyle(theme.inkSoft)
                            Text(session.localized("project.tools.away", a.used_by.joined(separator: ", "))).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                        }
                        .padding(.vertical, 5).accessibilityElement(children: .combine)
                    }
                }
            }
            part("project.tools.all") { ForEach(tools.tools) { family($0) } }
            if !tools.uses.isEmpty {
                part("project.tools.uses") {
                    ForEach(Array(tools.uses.prefix(12).enumerated()), id: \.offset) { _, u in use(u) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ key: String) -> some View {
        Text(session.localized(key)).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).fixedSize(horizontal: false, vertical: true)
    }
    private func part<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.localized(key)).font(.scaled(size: 10, design: .monospaced)).tracking(1.1).textCase(.uppercase).foregroundStyle(theme.inkMute)
            content()
        }
    }

    @ViewBuilder private func family(_ t: ProjectTools.Tool) -> some View {
        let count = t.functions.filter(\.on).count, isOpen = open.contains(t.id)
        VStack(alignment: .leading, spacing: 0) {
            Button { if isOpen { open.remove(t.id) } else { open.insert(t.id) } } label: {
                HStack(spacing: 10) {
                    Image(systemName: t.icon).font(.scaled(size: 14)).foregroundStyle(count > 0 ? tint : theme.inkMute).frame(width: 22)
                    Text(session.toolTitle(t)).font(.scaled(size: 15)).foregroundStyle(theme.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(count == 0 ? session.localized("project.tools.none") : session.localized("project.tools.count", count, t.functions.count))
                        .font(.scaled(size: 12)).foregroundStyle(count > 0 ? tint : theme.inkMute)
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.scaled(size: 11)).foregroundStyle(theme.inkMute).frame(width: 12)
                }
                .padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityElement(children: .combine)
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    if t.functions.count > 1 {
                        let all = count == t.functions.count
                        Button { set(Set(t.functions.map(\.name)), to: !all) } label: {
                            Text(session.localized(all ? "project.tools.deselect" : "project.tools.select")).font(.scaled(size: 14)).foregroundStyle(tint)
                                .padding(.vertical, 5).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(t.functions) { row($0) }
                }
                .padding(.leading, 32).padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder private func row(_ f: ProjectTools.Function) -> some View {
        tick(f)
        if f.says == true, f.on {
            Button { believe(f) } label: {
                Text(session.localized(f.changes ? "project.tools.believe" : "project.tools.doubt")).font(.scaled(size: 13)).foregroundStyle(tint)
                    .multilineTextAlignment(.leading).padding(.leading, 26).padding(.bottom, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func tick(_ f: ProjectTools.Function) -> some View {
        Button { set([f.name], to: !f.on) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: f.on ? "checkmark.square.fill" : "square").font(.scaled(size: 16)).foregroundStyle(f.on ? tint : theme.inkMute)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.toolFunction(f.name)).font(.scaled(size: 15)).foregroundStyle(theme.ink)
                    Text(session.localized(f.name == "ask_model" ? "project.tools.asks" : f.name == "email__send" ? "project.tools.sends" : f.changes ? "project.tools.changes" : "project.tools.reads"))
                        .font(.scaled(size: 12)).foregroundStyle(f.changes ? Color(hex: "a65f00").legible(onDark: theme.isDark) : theme.inkSoft)
                    if !f.used_by.isEmpty {
                        Text(session.localized("project.tools.used_by", f.used_by.joined(separator: ", "))).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                    }
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(f.on ? .isSelected : [])
        #if os(macOS)
        .help(f.description)
        #endif
    }

    private func use(_ u: ProjectTools.Use) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(u.action) · \(session.toolFunction(u.tool))").font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                if let at = parseServerDate(u.at) {
                    Text(at.formatted(date: .abbreviated, time: .shortened)).font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
                }
            }
            Text(u.summary).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft).lineLimit(2)
        }
        .padding(.vertical, 3).accessibilityElement(children: .combine)
    }

    /// Ticked at once; the server has the last word.
    private func set(_ names: Set<String>, to on: Bool) {
        for t in tools.tools.indices { for f in tools.tools[t].functions.indices where names.contains(tools.tools[t].functions[f].name) { tools.tools[t].functions[f].on = on } }
        save()
    }
    private func believe(_ one: ProjectTools.Function) {
        for t in tools.tools.indices { for f in tools.tools[t].functions.indices where tools.tools[t].functions[f].name == one.name { tools.tools[t].functions[f].changes.toggle() } }
        save()
    }
    private func save() {
        failed = false
        let before = saving
        saving = Task {
            await before?.value
            if await !store.setTools(tools.on, believe: tools.tools.flatMap(\.functions).filter { $0.says == true && !$0.changes }.map(\.name), of: project) {
                failed = true
                if let now = await store.tools(of: project) { tools = now }
            }
        }
    }
}
