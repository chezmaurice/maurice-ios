import Foundation

/// Builds the outbound links a garden item can open: its page on the garden
/// website, and its markdown file in an editor holding the same git checkout —
/// Working Copy on iOS, Obsidian where the vault is synced.
enum GardenLinks {
    /// Written by the old Settings screen only; nothing reads it any more —
    /// the garden is served by the household's server itself.
    static let webURLKey = "carnet.garden.webURL"
    static let workingCopyRepoKey = "carnet.garden.workingCopyRepo"
    static let obsidianVaultKey = "carnet.garden.obsidianVault"

    private static var defaults: UserDefaults { CarnetAPI.defaults }

    /// The repo name as it appears in Working Copy. Empty = use the garden's
    /// username (the checkout is usually cloned under that name).
    static func workingCopyRepo(fallback: String) -> String {
        let stored = defaults.string(forKey: workingCopyRepoKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return stored.isEmpty ? fallback : stored
    }

    /// The Obsidian vault holding the garden checkout. Empty = the username.
    static func obsidianVault(fallback: String) -> String {
        let stored = defaults.string(forKey: obsidianVaultKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return stored.isEmpty ? fallback : stored
    }

    // MARK: - URL builders

    /// A page on the garden website (`web_path` is site-relative, /g/…),
    /// opened signed in: the garden is members-only, so the link goes through
    /// `/login?code=<one-time code>&to=<path>`. The code is asked for at the
    /// tap (`POST /login/code` with the member's `maur_` token) and works once,
    /// for a minute: the browser's history never holds a token that still
    /// opens anything. A household from before the code (404) gets the old
    /// `/login?token=` link. Without a code (offline, refused) it is the bare
    /// page, which asks to sign in.
    static func webURL(_ path: String) async -> URL? {
        let base = CarnetAPI.baseURL
        guard !base.isEmpty, path.hasPrefix("/") else { return nil }
        let bare = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let to = path.addingPercentEncoding(withAllowedCharacters: bare) ?? path
        let plain = URL(string: base + path)
        guard let key = webTokenKey(), let token = await webToken(key: key) else { return plain }
        switch await loginCode(server: base, token: token) {
        case .code(let code):
            let c = code.addingPercentEncoding(withAllowedCharacters: bare) ?? code
            return URL(string: "\(base)/login?code=\(c)&to=\(to)")
        case .notServed:
            let t = token.addingPercentEncoding(withAllowedCharacters: bare) ?? token
            return URL(string: "\(base)/login?token=\(t)&to=\(to)")
        case .refused:
            // The kept token was revoked (rotated in Maurice, say): forget it,
            // ask for the current one, and try once more.
            TokenVault.remove(key)
            guard let fresh = await webToken(key: key),
                  case .code(let code) = await loginCode(server: base, token: fresh) else { return plain }
            let c = code.addingPercentEncoding(withAllowedCharacters: bare) ?? code
            return URL(string: "\(base)/login?code=\(c)&to=\(to)")
        case .failed:
            return plain
        }
    }

    private enum LoginCode {
        case code(String)
        /// 404: the household's server predates one-time codes.
        case notServed
        /// 401: the `maur_` token is no longer good.
        case refused
        case failed
    }

    /// `POST /login/code` with the `maur_` token. Not through `CarnetAPI.fetch`:
    /// a refused garden token is not the member's session, and must not end it.
    private static func loginCode(server: String, token: String) async -> LoginCode {
        guard let url = URL(string: "\(server)/login/code") else { return .failed }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        if status == 404 { return .notServed }
        if status == 401 { return .refused }
        guard (200...299).contains(status),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = obj["code"] as? String, !code.isEmpty else { return .failed }
        return .code(code)
    }

    /// Where the active member's `maur_` token is kept.
    private static func webTokenKey() -> String? {
        guard let hid = defaults.string(forKey: "carnet.currentHouseholdId"),
              let mid = defaults.string(forKey: "carnet.activeMemberId") else { return nil }
        return CarnetSession.mcpKey(hid, mid)
    }

    /// The active member's `maur_` API token, fetched once and kept in the
    /// Keychain: the server hands back the same one unless asked to rotate.
    private static func webToken(key: String) async -> String? {
        if let cached = TokenVault.get(key) { return cached }
        guard let fresh = try? await CarnetAPI.mcpToken() else { return nil }
        TokenVault.set(fresh, key)
        return fresh
    }

    /// Open the file in Working Copy (x-callback scheme; `file` is repo-relative).
    static func workingCopyURL(file: String, username: String) -> URL? {
        var comps = URLComponents(string: "working-copy://x-callback-url/open")!
        comps.queryItems = [
            URLQueryItem(name: "repo", value: workingCopyRepo(fallback: username)),
            URLQueryItem(name: "path", value: file),
        ]
        return comps.url
    }

    /// Open the file in Obsidian. Obsidian addresses notes without the .md
    /// extension; other files keep theirs.
    static func obsidianURL(file: String, username: String) -> URL? {
        let noExt = file.hasSuffix(".md") ? String(file.dropLast(3)) : file
        var comps = URLComponents(string: "obsidian://open")!
        comps.queryItems = [
            URLQueryItem(name: "vault", value: obsidianVault(fallback: username)),
            URLQueryItem(name: "file", value: noExt),
        ]
        return comps.url
    }
}
