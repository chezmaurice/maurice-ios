import SwiftUI

// MARK: - Projects
//
// What the member works towards (25 December 2026): a name, the result they
// want, instructions for Maurice and documents, which every conversation of
// the project carries. Not a theme — Maurice recognises those by himself and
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
                       lastActivity: d["last_activity"] as? String)
    }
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
