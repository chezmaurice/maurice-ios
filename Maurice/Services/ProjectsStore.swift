import SwiftUI

// MARK: - Projects
//
// What the member works towards (25 December 2026): a name, what
// Maurice should know and documents, which every conversation of the project
// carries (`goal`: the result wanted, once a field of its own). Not a theme — Maurice recognises those by himself and
// they never end; a project is opened by the member and can be finished. A
// conversation may have one of each. The server owns them (/api/projects); it
// may also suggest some (`proposed`), which change nothing until accepted.

struct Project: Identifiable, Equatable {
    enum State: String { case proposed, active, done, dismissed }

    var rawId: String?
    var name = ""
    var goal = ""
    var instructions = ""
    var state: State = .active
    var contextItems: [TrayItem] = []
    var conversations = 0
    /// Its place in the member's library. `knowsFolder` is false for a server
    /// from before projects had one: nothing of it is shown then.
    var folder: ProjectFolder?
    var knowsFolder = false
    /// Its actions are Maurice's in every conversation alone with him, not in
    /// its own only. Nil for a server that knows no such choice.
    var actionsEverywhere: Bool?
    /// Server time (UTC), parsed with `parseServerDate`.
    var lastActivity: String?

    var id: String { rawId ?? "__new__" }

    static func parse(_ d: [String: Any]) -> Project? {
        guard let id = d["id"] as? String, let name = d["name"] as? String,
              let state = State(rawValue: d["state"] as? String ?? "") else { return nil }
        return Project(rawId: id, name: name, goal: d["goal"] as? String ?? "",
                       instructions: d["instructions"] as? String ?? "", state: state,
                       contextItems: (d["context"] as? [[String: Any]] ?? []).compactMap { ComposerStore.itemFromSpec($0) },
                       conversations: d["conversations"] as? Int ?? 0,
                       folder: (d["folder"] as? [String: Any]).flatMap(ProjectFolder.init), knowsFolder: d.keys.contains("folder"),
                       actionsEverywhere: d["actions_everywhere"] as? Bool,
                       lastActivity: d["last_activity"] as? String)
    }
}

struct ProjectFolder: Equatable {
    let id: String
    let name: String
    let path: [String]
    let files: Int
    let sharedWith: [String]
    /// Where it is, and on which Mac, when it is worked in there.
    let host: String?
    let place: String?

    init?(_ d: [String: Any]) {
        guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
        self.id = id; self.name = name
        path = d["path"] as? [String] ?? []
        files = d["files"] as? Int ?? 0
        sharedWith = d["shared_with"] as? [String] ?? []
        let at = d["place"] as? [String: Any]
        host = at?["host"] as? String; place = at?["path"] as? String
    }

    /// On the disk of this very Mac; nil on any other device.
    var here: URL? {
        #if os(macOS)
        guard let host, let place else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        guard gethostname(&name, name.count - 1) == 0, String(cString: name) == host else { return nil }
        return URL(fileURLWithPath: place, isDirectory: true)
        #else
        return nil
        #endif
    }
}

/// What of the library belongs in the project's folder, by the kinds of
/// document chosen: whole folders, and single files elsewhere.
struct ProjectGathering: Decodable, Equatable {
    struct Kind: Decodable, Equatable, Identifiable { let kind: String; let name: String; let count: Int; let on: Bool; let accounting: Bool; var id: String { kind } }
    struct Other: Decodable, Equatable { let name: String; let count: Int }
    struct Item: Decodable, Equatable, Identifiable {
        let id: String; let `is`: String; let name: String; let path: [String]; let what: String
        let files: Int; let matching: Int; let others: [Other]; let unread: Int; let skipped: Bool; let copy: Bool
        var isFolder: Bool { `is` == "folder" }
    }
    let reading: Bool
    let kinds: [Kind]
    let items: [Item]
}
struct ProjectGathered: Decodable { let moved: Int; let files: Int; let left: [String]; let batch: String? }

/// Something the project's folder teaches Maurice to do. It runs only as the
/// member approved it; `hash` is what it holds, as it is shown here.
struct ProjectAction: Decodable, Equatable, Identifiable {
    struct File: Decodable, Equatable, Identifiable { let name: String; let text: String; var id: String { name } }
    let id: String; let name: String; let description: String; let hash: String
    /// yes, changed or new.
    let approved: String
    let files: [File]
    var waits: Bool { approved != "yes" }
}

struct ProjectConversation: Identifiable, Equatable {
    let id: String
    let title: String?
    let updatedAt: String
}

@Observable @MainActor
final class ProjectsStore {
    private let session: SessionStore

    var projects: [Project] = []
    /// False until a server that has projects answered: an older household
    /// shows nothing of them.
    var available = false

    // Which sheet is open.
    var showList = false
    var page: Project?
    var draft: Project?

    init(session: SessionStore) { self.session = session }

    var active: [Project] { projects.filter { $0.state == .active } }
    var suggested: [Project] { projects.filter { $0.state == .proposed } }
    var finished: [Project] { projects.filter { $0.state == .done } }

    func project(_ id: String?) -> Project? {
        guard let id else { return nil }
        return projects.first { $0.rawId == id }
    }

    func load() async {
        let member = session.activeUserId
        let (status, json) = await request("GET", "/api/projects")
        // Another member took the device while the answer was on its way.
        guard member == session.activeUserId else { return }
        if (200..<300).contains(status), let rows = json as? [[String: Any]] {
            projects = rows.compactMap(Project.parse)
            available = true
        } else if status != 0 {
            projects = []
            available = false
        }
    }

    /// Nothing of the previous member's stays on screen while theirs loads.
    func reset() {
        projects = []; available = false
        showList = false; page = nil; draft = nil
    }

    func conversations(of id: String) async -> [ProjectConversation]? {
        let (status, json) = await request("GET", "/api/projects/\(id)")
        guard (200..<300).contains(status), let d = json as? [String: Any],
              let rows = d["items"] as? [[String: Any]] else { return nil }
        return rows.compactMap { r in
            guard let id = r["id"] as? String else { return nil }
            return ProjectConversation(id: id, title: r["title"] as? String, updatedAt: r["updated_at"] as? String ?? "")
        }
    }

    /// Nil for a server that does not ask for the member's yes.
    func actions(of id: String) async -> [ProjectAction]? {
        struct Answer: Decodable { let actions: [ProjectAction] }
        let (status, json) = await request("GET", "/api/projects/\(id)/actions")
        guard (200..<300).contains(status), let json, let d = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(Answer.self, from: d).actions
    }

    enum Approval { case done, changed, failed }
    /// The member's yes to the actions as they were shown to them, all at once, and to nothing else.
    func approve(_ shown: [ProjectAction], of id: String) async -> Approval {
        let (status, _) = await request("PUT", "/api/projects/\(id)/approvals", body: ["actions": shown.map { ["id": $0.id, "hash": $0.hash] }])
        return (200..<300).contains(status) ? .done : status == 409 ? .changed : .failed
    }

    /// Create or save. Nil when the server refused it or could not be reached.
    func save(_ p: Project, context: [TrayItem]) async -> Project? {
        let body: [String: Any] = ["name": p.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                   "goal": p.goal, "instructions": p.instructions,
                                   "context": context.map { $0.payload() }]
        let (status, json) = await request(p.rawId == nil ? "POST" : "PATCH",
                                           "/api/projects" + (p.rawId.map { "/\($0)" } ?? ""), body: body)
        return await settled(status, json)
    }

    @discardableResult
    func setState(_ state: Project.State, of p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("PATCH", "/api/projects/\(id)", body: ["state": state.rawValue])
        return await settled(status, json)
    }

    func setActionsEverywhere(_ on: Bool, of p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("PATCH", "/api/projects/\(id)", body: ["actions_everywhere": on])
        return await settled(status, json)
    }

    /// A folder that bears the project's name (`"new"`), or none (nil).
    func setFolder(_ folder: String?, of p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("PUT", "/api/projects/\(id)/folder", body: ["folder": folder ?? NSNull()])
        return await settled(status, json)
    }

    func delete(_ p: Project) async -> Bool {
        guard let id = p.rawId else { return false }
        let (status, _) = await request("DELETE", "/api/projects/\(id)")
        await load()
        return (200..<300).contains(status)
    }

    private func settled(_ status: Int, _ json: Any?) async -> Project? {
        guard (200..<300).contains(status), let d = json as? [String: Any], let saved = Project.parse(d) else { return nil }
        await load()
        return saved
    }

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil) async -> (Int, Any?) {
        guard let base = session.serverURL, let token = session.tokenForActiveUser,
              let url = URL(string: base + path) else { return (0, nil) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return (0, nil) }
        APIClient.note(http, for: req)
        return (http.statusCode, try? JSONSerialization.jsonObject(with: data))
    }
}
