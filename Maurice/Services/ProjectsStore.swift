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
    /// Its notes, by slug: the member's own. Nil for a server that files none,
    /// and for someone else's project.
    var notes: [String]?
    /// Its place in the member's library. `knowsFolder` is false for a server
    /// from before projects had one: nothing of it is shown then.
    var folder: ProjectFolder?
    var knowsFolder = false
    /// Its actions are Maurice's in every conversation alone with him, not in
    /// its own only. Nil for a server that knows no such choice.
    var actionsEverywhere: Bool?
    /// Whose it is, when somebody else shares it: used by the member, and
    /// changed by its owner alone.
    var owner: String?
    /// The others it is shared with. Nil for a server that shares no project.
    var people: [ProjectPerson]?
    var mine: Bool { owner == nil }
    /// Someone else's, whose latest version waits for the member's yes: none
    /// of its actions runs for them until then.
    var waiting = false
    /// Its owner's own turns run its files as they are, until then (UTC).
    var developingUntil: String?
    /// The proposal those turns try, and how many wait for its owner's answer.
    var trying: String?
    var proposals = 0
    /// Server time (UTC), parsed with `parseServerDate`.
    var lastActivity: String?

    var id: String { rawId ?? "__new__" }

    static func parse(_ d: [String: Any]) -> Project? {
        guard let id = d["id"] as? String, let name = d["name"] as? String,
              let state = State(rawValue: d["state"] as? String ?? "") else { return nil }
        return Project(rawId: id, name: name, goal: d["goal"] as? String ?? "",
                       instructions: d["instructions"] as? String ?? "", state: state,
                       contextItems: (d["context"] as? [[String: Any]] ?? []).compactMap { ComposerStore.itemFromSpec($0) },
                       conversations: d["conversations"] as? Int ?? 0, notes: d["notes"] as? [String],
                       folder: (d["folder"] as? [String: Any]).flatMap(ProjectFolder.init), knowsFolder: d.keys.contains("folder"),
                       actionsEverywhere: d["actions_everywhere"] as? Bool,
                       owner: d["mine"] as? Bool == false ? (d["owner"] as? [String: Any])?["name"] as? String ?? "?" : nil,
                       people: (d["people"] as? [[String: Any]])?.compactMap { x in
                           guard let id = x["id"] as? String, let name = x["name"] as? String, let state = x["state"] as? String else { return nil }
                           return ProjectPerson(id: id, name: name, state: state)
                       },
                       waiting: d["waiting"] as? Bool ?? false, developingUntil: d["developing_until"] as? String,
                       trying: d["trying"] as? String, proposals: d["proposals"] as? Int ?? 0,
                       lastActivity: d["last_activity"] as? String)
    }
}

struct ProjectPerson: Decodable, Equatable, Identifiable {
    let id: String; let name: String; let state: String
    var isIn: Bool { state == "in" }
}
/// A project someone shares with the member, who has not answered yet.
struct ProjectInvitation: Decodable, Equatable, Identifiable { let id: String; let name: String; let from: String; let files: Int; let version: ProjectNews? }

/// What a version of a project brings, for whoever is to say yes to it: the
/// owner's words (`notes`), and what the server itself sees has changed.
struct ProjectNews: Decodable, Equatable {
    struct Note: Decodable, Equatable { let number: Int; let note: String }
    let number: Int; let first: Bool
    let added: [String]; let changed: [String]; let removed: [String]; let instructions: Bool; let renamed: Bool?
    let notes: [Note]
    let name: String?; let goal: String; let instructions_text: String
    let actions: [ProjectAction]
    var words: String { [goal, instructions_text].filter { !$0.isEmpty }.joined(separator: "\n\n") }
}
/// Where a project is with its versions. `pending` and `gone` are its owner's
/// to see, `waiting` everybody else's.
struct ProjectVersion: Decodable, Equatable {
    struct Published: Decodable, Equatable { let number: Int; let published_at: String }
    struct Pending: Decodable, Equatable { let hash: String; let added: [String]; let changed: [String]; let removed: [String]; let instructions: Bool; let renamed: Bool? }
    /// Someone who left, or whose account is erased, and whose notes are there
    /// still: in `together` rows with those of others.
    struct Gone: Decodable, Equatable, Identifiable { let id: String; let name: String; let agreed: Bool; let erased: Bool?; let alone: Int?; let together: Int? }
    let version: Published?; let pending: Pending?; let waiting: ProjectNews?; let shared: Bool; let gone: [Gone]
}
/// A change to its actions that someone made elsewhere, from a terminal, and
/// asks the project's owner to take. Nothing of it runs until they say so.
struct ProjectProposal: Decodable, Equatable, Identifiable {
    struct Author: Decodable, Equatable { let id: String; let name: String }
    let id: String; let by: Author; let note: String; let state: String; let answer: String; let actions: [String]
}
/// One, with all it changes.
struct ProjectProposalSeen: Decodable, Equatable {
    struct Line: Decodable, Equatable {
        let sign: String; let text: String
        init(from decoder: Decoder) throws { var c = try decoder.unkeyedContainer(); sign = try c.decode(String.self); text = try c.decode(String.self) }
    }
    struct File: Decodable, Equatable, Identifiable { let name: String; let plus: Int; let minus: Int; let lines: [Line]; var id: String { name } }
    struct Change: Decodable, Equatable, Identifiable {
        let folder: String; let title: String; let kind: String; let stale: Bool
        let notes: [String]; let notes_new: [String]; let schedule: String?; let files: [File]
        var id: String { folder }
    }
    let id: String; let by: ProjectProposal.Author; let note: String
    let changes: [Change]
    /// What the owner has not published yet, and would be with it.
    let also: [String]; let also_hash: String
}
/// Who had an action of a shared project keep or write something.
struct ProjectChange: Decodable, Equatable { let who: String; let action: String; let at: String }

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

/// Something the project's folder teaches Maurice to do. It runs as it was
/// published; `hash` is what it holds, as it is shown here.
struct ProjectAction: Decodable, Equatable, Identifiable {
    struct File: Decodable, Equatable, Identifiable { let name: String; let text: String; var id: String { name } }
    let id: String; let name: String; let description: String; let hash: String
    /// yes, changed or new.
    let approved: String
    /// What it reads of the notes among the sources; "body" is their text.
    let notes: [String]?
    /// The functions it uses beyond its project, and those not switched on.
    var tools: [String]? = nil
    var missing: [String]? = nil
    let files: [File]
    var waits: Bool { approved != "yes" }
}

/// When an action runs by itself. `at` is the household's hour.
struct ProjectSchedule: Decodable, Equatable, Identifiable {
    struct Plan: Codable, Equatable {
        enum Every: String, Codable, CaseIterable { case day, week, month }
        var every: Every
        /// Of the week, 1 being Monday; or one day of the month, 31 its last.
        var days: [Int]
        var at: String
    }
    let action: String
    /// What its owner chose, kept while it is off; and what its author suggests.
    let plan: Plan?; let on: Bool; let suggested: Plan?
    let next_at: String?; let last_at: String?; let last_ok: Bool?; let last_said: String
    var id: String { action }
}

/// What the member has Maurice asked again by itself, in their words. Theirs
/// alone, in a shared project too.
struct ProjectRequest: Decodable, Equatable, Identifiable {
    let id: String; let text: String; let plan: ProjectSchedule.Plan; let on: Bool
    /// Turned off by Maurice: nobody opened his answers.
    let paused: Bool
    let next_at: String?; let last_at: String?; let last_ok: Bool?; let last_said: String
    let conversation_id: String?
}

/// A page the project shows by itself: one of its actions says it is one.
struct ProjectScreen: Decodable, Equatable, Identifiable {
    let slug: String; let title: String; let badges: [ScreenBadge]
    /// Its badges are those of a former state, or it has not run yet.
    let stale: Bool
    var id: String { slug }
}
struct ScreenBadge: Decodable, Equatable { let text: String; let tone: String }

struct ProjectConversation: Identifiable, Equatable {
    let id: String
    let title: String?
    let updatedAt: String
}

@Observable @MainActor
final class ProjectsStore {
    private let session: SessionStore

    var projects: [Project] = []
    var invitations: [ProjectInvitation] = []
    /// False until a server that has projects answered: an older household
    /// shows nothing of them.
    var available = false

    // Which sheet is open.
    var showList = false
    var page: Project?
    var draft: Project?

    /// Asked for by a notification: opened once the app shows its household.
    struct Asked: Equatable { let project: String; let screen: String?; var id = UUID() }
    var asked: Asked?

    // MARK: Screens

    struct OpenScreen: Equatable, Identifiable { let project: String; let slug: String; let title: String; var id: String { project + "/" + slug } }
    struct ScreenAnswer: Decodable {
        let title: String; let view: String; let result: JSONValue
        /// What the action says of itself, when it fails.
        var words: String {
            guard case .array(let all)? = result["content"] else { return "" }
            return all.map { $0.string("text") }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }
    /// The one in the main pane; the chat is there when nil.
    var openScreen: OpenScreen?
    /// By project. Empty for a server that knows none.
    private(set) var screens: [String: [ProjectScreen]] = [:]
    private var working: Set<String> = []
    /// Those that failed are not run again by themselves.
    private var failing: Set<String> = []
    private var soon: Task<Void, Never>?

    /// The titles and the badges as they are known, then those out of date
    /// worked out again, one after the other. To the end, even when the view
    /// that asked for it is gone: an answer cut short is not a failure.
    func loadScreens(of project: String) async {
        await Task { await workOutScreens(of: project) }.value
    }
    private func workOutScreens(of project: String) async {
        guard !working.contains(project) else { return }
        working.insert(project)
        defer { working.remove(project) }
        guard let now = await listScreens(of: project) else { return }
        let old = now.filter { $0.stale && !failing.contains(project + "/" + $0.slug) }
        for s in old { _ = await run(project, s.slug) }
        if !old.isEmpty { _ = await listScreens(of: project) }
    }
    private func listScreens(of project: String) async -> [ProjectScreen]? {
        struct Answer: Decodable { let screens: [ProjectScreen] }
        let member = session.activeUserId
        let a: Answer? = await read("/api/projects/\(project)/screens")
        guard let a, member == session.activeUserId else { return nil }
        if screens[project] != a.screens { screens[project] = a.screens }
        return a.screens
    }
    func title(of screen: String, in project: String) async -> String? {
        await listScreens(of: project)?.first { $0.slug == screen }?.title
    }
    func open(_ s: OpenScreen) async -> ScreenAnswer? {
        let a = await run(s.project, s.slug)
        _ = await listScreens(of: s.project)
        return a
    }
    private func run(_ project: String, _ slug: String) async -> ScreenAnswer? {
        let (status, json) = await request("POST", "/api/projects/\(project)/screens/\(slug)", body: [:])
        let a = (200..<300).contains(status) ? json.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.flatMap { try? JSONDecoder().decode(ScreenAnswer.self, from: $0) } : nil
        guard status != 0 else { return nil }
        if a == nil || a?.words.isEmpty == true || a?.result["isError"] != nil { failing.insert(project + "/" + slug) } else { failing.remove(project + "/" + slug) }
        return a
    }
    /// A view just ran something: once it has settled, not at each press.
    func screensMayHaveChanged(in project: String) {
        soon?.cancel()
        soon = Task { try? await Task.sleep(for: .seconds(1.5)); if !Task.isCancelled { await loadScreens(of: project) } }
    }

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
            struct Answer: Decodable { let invitations: [ProjectInvitation] }
            let asked: Answer? = await read("/api/projects/invitations")
            guard member == session.activeUserId else { return }
            invitations = asked?.invitations ?? []
        } else if status != 0 {
            projects = []
            available = false
        }
    }

    /// The household and the member these are of. The column asks each time it
    /// comes back, on a phone: only another member's are put away first.
    private var holder: String?
    func load(for who: String) async {
        if who != holder { reset(); holder = who }
        await load()
    }

    /// Nothing of the previous member's stays on screen while theirs loads.
    private func reset() {
        projects = []; invitations = []; available = false
        showList = false; page = nil; draft = nil
        openScreen = nil; screens = [:]; failing = []; soon?.cancel()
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

    /// A new conversation in the project; the one on screen when it is that
    /// already and has not begun. False when it could not be made.
    func begin(in p: Project, chat: ChatService) async -> Bool {
        let now = chat.conversations.first { $0.id == chat.activeConversationId }
        if chat.activeConversationIsEmpty, let now, now.project_id == p.rawId { return true }
        guard await chat.createConversation(projectId: p.rawId, force: true) else { return false }
        await load()
        return true
    }

    /// Nil for a server that does not ask for the member's yes.
    func actions(of id: String) async -> [ProjectAction]? {
        struct Answer: Decodable { let actions: [ProjectAction] }
        let (status, json) = await request("GET", "/api/projects/\(id)/actions")
        guard (200..<300).contains(status), let json, let d = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(Answer.self, from: d).actions
    }

    /// Of the published actions that can run by themselves; none for a server
    /// that runs none so, nor to someone else than the owner.
    /// Nil for a server that has none to offer.
    func tools(of id: String) async -> ProjectTools? { await read("/api/projects/\(id)/tools") }
    func setTools(_ on: [String], believe: [String], of id: String) async -> Bool {
        (200..<300).contains(await request("PUT", "/api/projects/\(id)/tools", body: ["on": on, "believe": believe]).0)
    }

    func schedules(of id: String) async -> [ProjectSchedule] {
        struct Answer: Decodable { let schedules: [ProjectSchedule] }
        let a: Answer? = await read("/api/projects/\(id)/schedules")
        return a?.schedules ?? []
    }
    func setSchedule(_ plan: ProjectSchedule.Plan, on: Bool, action: String, of id: String) async -> ProjectSchedule? {
        await schedule(request("PUT", "/api/projects/\(id)/schedules/\(action)", body: ["every": plan.every.rawValue, "days": plan.days, "at": plan.at, "on": on]))
    }
    func runNow(_ action: String, of id: String) async -> ProjectSchedule? {
        let s = await schedule(request("POST", "/api/projects/\(id)/schedules/\(action)/run"))
        screensMayHaveChanged(in: id)
        return s
    }
    private func schedule(_ answer: (Int, Any?)) -> ProjectSchedule? {
        guard (200..<300).contains(answer.0), let json = answer.1, let d = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(ProjectSchedule.self, from: d)
    }

    /// Nil for a server that asks nothing by itself.
    func requests(of id: String) async -> [ProjectRequest]? {
        struct Answer: Decodable { let requests: [ProjectRequest] }
        let a: Answer? = await read("/api/projects/\(id)/requests")
        return a?.requests
    }
    /// `request`: the one changed; nil writes a new one.
    func saveRequest(_ text: String, _ plan: ProjectSchedule.Plan, on: Bool, request: String?, of id: String) async -> ProjectRequest? {
        let (status, json) = await self.request(request == nil ? "POST" : "PUT", "/api/projects/\(id)/requests" + (request.map { "/\($0)" } ?? ""),
                                                body: ["text": text, "every": plan.every.rawValue, "days": plan.days, "at": plan.at, "on": on])
        guard (200..<300).contains(status), let json, let d = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(ProjectRequest.self, from: d)
    }
    func deleteRequest(_ request: String, of id: String) async -> Bool {
        (200..<300).contains(await self.request("DELETE", "/api/projects/\(id)/requests/\(request)").0)
    }
    /// The conversation where Maurice is answering it.
    func askNow(_ request: String, of id: String) async -> String? {
        let (status, json) = await self.request("POST", "/api/projects/\(id)/requests/\(request)/run")
        guard (200..<300).contains(status) else { return nil }
        return (json as? [String: Any])?["conversation_id"] as? String
    }

    /// Nil for a server whose projects have no versions.
    func version(of id: String) async -> ProjectVersion? { await read("/api/projects/\(id)/version") }

    enum Said { case done, changed, failed }
    /// The project as it was shown to its owner, whole, and nothing else.
    func publish(_ hash: String, note: String, of id: String) async -> Said {
        await said(request("POST", "/api/projects/\(id)/version", body: ["hash": hash, "note": note]))
    }
    /// The member's yes to the version they were shown.
    func accept(_ number: Int, of id: String) async -> Said {
        await said(request("POST", "/api/projects/\(id)/version/accept", body: ["number": number]))
    }
    private func said(_ answer: (Int, Any?)) -> Said { (200..<300).contains(answer.0) ? .done : answer.0 == 409 ? .changed : .failed }

    // MARK: What others propose

    /// To its owner those that wait for them, to the others what became of their own.
    func proposals(of id: String) async -> [ProjectProposal] {
        struct Answer: Decodable { let proposals: [ProjectProposal] }
        let a: Answer? = await read("/api/projects/\(id)/proposals")
        return a?.proposals ?? []
    }
    func proposal(_ proposal: String, of id: String) async -> ProjectProposalSeen? { await read("/api/projects/\(id)/proposals/\(proposal)") }
    /// Its owner's own turns run it, on a copy of the data.
    func tryProposal(_ proposal: String, _ on: Bool, of id: String) async -> Project? {
        let (status, json) = await request("POST", "/api/projects/\(id)/proposals/\(proposal)/try", body: ["on": on])
        let saved = await settled(status, json)
        if saved != nil { screensMayHaveChanged(in: id) }
        return saved
    }
    /// `also`: what else they were shown would be published with it.
    func publishProposal(_ proposal: String, also: String, note: String, of id: String) async -> Said {
        let did = said(await request("POST", "/api/projects/\(id)/proposals/\(proposal)/publish", body: ["also_hash": also, "note": note]))
        await load()
        screensMayHaveChanged(in: id)
        return did
    }
    func refuseProposal(_ proposal: String, why: String, of id: String) async -> Bool {
        let (status, json) = await request("POST", "/api/projects/\(id)/proposals/\(proposal)/refuse", body: ["why": why])
        return await settled(status, json) != nil
    }

    /// `hash`: what will run without having been published, as it was shown.
    func setDeveloping(_ on: Bool, hash: String? = nil, of p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("PUT", "/api/projects/\(id)/developing", body: ["on": on, "hash": hash ?? ""])
        return await settled(status, json)
    }
    /// The notes of someone who left, out of the project and its copies; and what
    /// becomes of the rows they wrote with others (nil: these wait).
    enum Together: String { case keep, erase }
    func eraseNotes(of member: String, in id: String, together: Together? = nil) async -> Bool {
        (200..<300).contains(await request("DELETE", "/api/projects/\(id)/people/\(member)/notes" + (together.map { "?together=\($0.rawValue)" } ?? "")).0)
    }

    /// Create or save. Nil when the server refused it or could not be reached.
    /// `context` nil: its sources are left as they are.
    func save(_ p: Project, context: [TrayItem]?) async -> Project? {
        var body: [String: Any] = ["name": p.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                   "goal": p.goal, "instructions": p.instructions]
        if let context { body["context"] = context.map { $0.payload() } }
        let (status, json) = await request(p.rawId == nil ? "POST" : "PATCH",
                                           "/api/projects" + (p.rawId.map { "/\($0)" } ?? ""), body: body)
        return await settled(status, json)
    }

    /// The member takes the project's sources as they are now, with the notes
    /// that were too long to come in by themselves.
    func takeSources(of p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("PATCH", "/api/projects/\(id)", body: ["context": p.contextItems.map { $0.payload() }])
        return await settled(status, json)
    }

    @discardableResult
    func setState(_ state: Project.State, of p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("PATCH", "/api/projects/\(id)", body: ["state": state.rawValue])
        return await settled(status, json)
    }

    /// A note filed in the project, or taken out of it.
    @discardableResult
    func file(_ slug: String, in p: Project, _ on: Bool) async -> Bool {
        guard let id = p.rawId, let slug = slug.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))) else { return false }
        let (status, json) = await request(on ? "PUT" : "DELETE", "/api/projects/\(id)/notes/\(slug)")
        return await settled(status, json) != nil
    }

    func setActionsEverywhere(_ on: Bool, of p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("PATCH", "/api/projects/\(id)", body: ["actions_everywhere": on])
        return await settled(status, json)
    }

    // MARK: Shared with others

    /// The project as it is once they are asked in, or taken out.
    func invite(_ member: String, to p: Project) async -> Project? {
        guard let id = p.rawId else { return nil }
        let (status, json) = await request("POST", "/api/projects/\(id)/people", body: ["member_id": member])
        return await settled(status, json)
    }
    /// The owner takes someone out, or the member leaves.
    func takeOut(_ member: String, of p: Project) async -> Bool {
        guard let id = p.rawId else { return false }
        let (status, _) = await request("DELETE", "/api/projects/\(id)/people/\(member)")
        await load()
        return (200..<300).contains(status)
    }
    enum Answered { case done(Project?), provider, failed }
    func answer(_ i: ProjectInvitation, accept: Bool) async -> Answered {
        let (status, json) = await request("POST", "/api/projects/invitations/\(i.id)", body: accept ? ["accept": true, "version": i.version?.number ?? 0] : ["accept": false])
        await load()
        if status == 409 { return .provider }
        guard (200..<300).contains(status) else { return .failed }
        return .done(((json as? [String: Any])?["project"] as? [String: Any]).flatMap(Project.parse))
    }
    func changes(of id: String) async -> [ProjectChange] {
        struct Answer: Decodable { let changes: [ProjectChange] }
        let a: Answer? = await read("/api/projects/\(id)/changes")
        return a?.changes ?? []
    }

    private func read<T: Decodable>(_ path: String) async -> T? {
        let (status, json) = await request("GET", path)
        guard (200..<300).contains(status), let json, let d = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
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
