import Foundation

/// Signing out ends a member's session on their household, and takes this
/// device off the household's push list: a copy of the token (a backup,
/// another device) must not outlive the sign-out, and a device nobody is
/// signed in on must not go on receiving their notifications.
///
/// What is due is written down first, in the Keychain beside the tokens, and
/// crossed off once the household has answered. Offline, it waits: the next
/// launch sends it before anything else.
enum PendingLogouts {
    struct Due: Codable, Equatable {
        let server: String
        let token: String
        /// This device's APNs token (hex), when it had one.
        let deviceToken: String?
    }

    private static let key = "maurice.pending-logouts"

    private static func load() -> [Due] {
        guard let raw = TokenVault.get(key), let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([Due].self, from: data) else { return [] }
        return list
    }

    private static func save(_ list: [Due]) {
        if list.isEmpty { TokenVault.remove(key); return }
        guard let data = try? JSONEncoder().encode(list),
              let raw = String(data: data, encoding: .utf8) else { return }
        TokenVault.set(raw, key)
    }

    /// Note the sign-outs as due, then send everything that is.
    @MainActor static func signOut(server: String, tokens: [String]) {
        let device = NotificationManager.shared.deviceToken
        var list = load()
        for token in tokens where !list.contains(where: { $0.token == token }) {
            list.append(Due(server: server, token: token, deviceToken: device))
        }
        save(list)
        Task { await flush() }
    }

    private static var flushing = false

    /// Send every sign-out still due; keep those the household could not be
    /// reached for.
    @MainActor static func flush() async {
        guard !flushing else { return }
        flushing = true
        defer { flushing = false }
        for due in load() {
            if await send(due) {
                save(load().filter { $0 != due })
            }
        }
    }

    /// True once the household has answered: the session is closed, or was
    /// already (401). False when it could not be reached.
    private static func send(_ due: Due) async -> Bool {
        // Not through APIClient: a 401 here is the expected answer for a
        // session already closed, not news for SessionStore.
        if let device = due.deviceToken,
           let url = URL(string: "\(due.server)/api/users/me/device-token/\(device)") {
            var request = URLRequest(url: url)
            request.httpMethod = "DELETE"
            request.setValue("Bearer \(due.token)", forHTTPHeaderField: "Authorization")
            request.timeoutInterval = 15
            guard (try? await URLSession.shared.data(for: request)) != nil else { return false }
        }
        guard let url = URL(string: "\(due.server)/api/auth/logout") else { return true }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(due.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        request.timeoutInterval = 15
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        // 2xx: closed now; 4xx: the household will not take it (already closed,
        // member removed) and asking again would change nothing. A 5xx is
        // asked again at the next launch.
        return http.statusCode < 500
    }
}
