import Foundation

/// The address that opens the member's garden in the system browser, signed in.
///
/// The app asks the household for a one-time code (`POST /login/code`, the
/// garden token in the Authorization header) and opens `/login?code=…`: the
/// code works once and for a minute, so the browser's history never holds a
/// token that still opens anything. A household from before the code (404)
/// gets the old `/login?token=…` address.
enum WebLogin {
    private struct CodeResponse: Decodable { let code: String }

    /// `query` is the rest of the address, already encoded: `&to=…&theme=…`.
    /// Ask for it at the moment of the tap: the code lives one minute.
    static func url(server: String, token: String, query: String = "") async -> URL? {
        guard let endpoint = URL(string: server + "/login/code") else { return nil }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        // Not through APIClient: a refused garden token is not the member's
        // session, and must not sign them out.
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 {
            return URL(string: "\(server)/login?token=\(token)\(query)")
        }
        guard (200...299).contains(http.statusCode),
              let body = try? JSONDecoder().decode(CodeResponse.self, from: data),
              let code = body.code.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "\(server)/login?code=\(code)\(query)")
    }
}
