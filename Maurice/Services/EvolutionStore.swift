import SwiftUI

// MARK: - How the themes moved
//
// The member's whole history on two levels of themes, by quarter
// (25 December 2026). Beside the themes they adopted: here everything is
// placed by Maurice, again from time to time, and a theme keeps its name and
// its colour for as long as its content does. The server owns it
// (/api/themes/evolution); an older household answers 404 and the tab is not
// shown.

struct EvolutionHistory: Decodable {
    struct Needs: Decodable { let span_days: Int; let items: Int }
    let enough: Bool
    let first: String?
    let last: String?
    let span_days: Int
    let counts: [String: Int]
    let needs: Needs
}

struct EvolutionQuarter: Decodable, Equatable { let year: Int; let quarter: Int }

struct EvolutionSub: Decodable, Identifiable {
    let id: String
    var name: String
    let text: String
    /// Per quarter: the attention conversations received, how many there
    /// were, what was read and what mail came in.
    let asked: [Double]
    let conversations: [Int]
    let read: [Int]
    let received: [Int]
}

struct EvolutionTheme: Decodable, Identifiable {
    let id: String
    var name: String
    let text: String
    let color: Int
    var subs: [EvolutionSub]
}

struct EvolutionMap: Decodable {
    struct Topic: Decodable { let name: String; let region: Int; let x: Double; let y: Double }
    let regions: [String]
    let topics: [Topic]
    /// x, y, quarter, theme, weight, kind (0 conversation, 1 article, 2 book, 3 mail)
    let points: [[Double]]
}

struct EvolutionChange: Decodable {
    let type: String
    let id: String
    let name: String
    let other: String?
    let other_name: String?
}

struct EvolutionRun: Decodable { let at: String; let next_at: String }

struct Evolution: Decodable {
    let state: String
    let history: EvolutionHistory?
    let quarters: [EvolutionQuarter]?
    /// What makes the groups: `conversation`, or `mail` for a member who has
    /// hardly any conversation.
    let lead: String?
    let counts: [String: Int]?
    var themes: [EvolutionTheme]?
    let map: EvolutionMap?
    let changes: [EvolutionChange]?
    let run: EvolutionRun?
    /// Whether Maurice writes when the themes moved. Nil from a server that does not ask.
    var letters: Bool?
}

struct EvolutionItem: Decodable, Identifiable {
    let kind: String
    let id: String
    let at: String
    let title: String
}

struct EvolutionItems: Decodable { let total: Int; let items: [EvolutionItem] }

/// What a page of items is asked by.
struct EvolutionQuery: Hashable {
    var title: String
    var node: String?
    var topic: Int?
    var year: Int?
    var quarter: Int?
}

@Observable @MainActor
final class EvolutionStore {
    private let session: SessionStore
    var evolution: Evolution?
    /// Asked and answered, whatever the answer.
    var loaded = false

    init(session: SessionStore) { self.session = session }

    /// An older household has no such page, and a child or a guest no such view.
    var available: Bool { evolution != nil && evolution?.state != "unavailable" }
    var tooLittle: Bool { evolution?.state == "too_little" }

    func load() async {
        let (status, data) = await request("GET", "/api/themes/evolution")
        if status == 200, let data { evolution = try? JSONDecoder().decode(Evolution.self, from: data) }
        loaded = true
    }

    /// The first calculation, without waiting for the night; then look again
    /// until it is there, for as long as the tab is on screen.
    func start() async {
        _ = await request("POST", "/api/themes/evolution")
        await load()
    }

    func follow() async {
        while !Task.isCancelled, evolution?.state == "running" {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { await load() }
        }
    }

    func items(_ q: EvolutionQuery) async -> EvolutionItems? {
        var c = URLComponents()
        c.queryItems = [("node", q.node), ("topic", q.topic.map(String.init)), ("year", q.year.map(String.init)), ("quarter", q.quarter.map(String.init))]
            .compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        let (status, data) = await request("GET", "/api/themes/evolution/items?" + (c.percentEncodedQuery ?? ""))
        guard status == 200, let data else { return nil }
        return try? JSONDecoder().decode(EvolutionItems.self, from: data)
    }

    func rename(_ id: String, to name: String) async {
        let (status, _) = await request("PATCH", "/api/themes/\(id)", body: ["name": name])
        if status == 200 { await load() }
    }

    func setLetters(_ on: Bool) async {
        let was = evolution?.letters
        evolution?.letters = on
        let (status, _) = await request("PUT", "/api/themes/evolution/letters", body: ["on": on])
        if status != 200 { evolution?.letters = was }
    }

    private func request(_ method: String, _ path: String, body: [String: Any]? = nil) async -> (Int, Data?) {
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
        return (http.statusCode, data)
    }
}
