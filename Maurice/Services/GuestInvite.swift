import Foundation

/// A friend from another household, invited here as a guest by a member
/// (specs/cross-household-share.md, section A): a single-use code whose
/// redeemer becomes a guest who sees only the inviter, and whom only the
/// inviter can share with.
///
/// The one place the app speaks to the route — `POST /api/me/guest-invite`
/// → `{ code, link?, expires_at }`, the shape of `/api/me/device-code`.
enum GuestInvite {
    struct Code: Decodable, Identifiable {
        let code: String
        /// The page to send; built from the server and the code when absent.
        let link: String?
        let expires_at: String
        var id: String { code }

        func invitation(server: String) -> Invitation {
            link.flatMap(Invitation.init) ?? Invitation(server: server, code: code)
        }
    }

    enum Outcome {
        case code(Code)
        /// The server says this member may not (a guest, a child the admin
        /// has not allowed, an API token) or does not know the route yet.
        case notAllowed
        case failed(String)
    }

    @MainActor static func create(server: String, token: String) async -> Outcome {
        do {
            let code: Code = try await APIClient(baseURL: server)
                .post("/api/me/guest-invite", body: [String: String](), token: token)
            return .code(code)
        } catch APIError.server(let status, _) where status == 403 || status == 404 {
            return .notAllowed
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Whether this member may invite a guest, as the server says it. True
    /// when it cannot be reached: the refusal then comes with the code.
    @MainActor static func isAllowed(session: SessionStore) async -> Bool {
        guard let server = session.serverURL, let token = session.tokenForActiveUser else { return true }
        struct Standing: Decodable { let allowed: Bool }
        do {
            let standing: Standing = try await APIClient(baseURL: server).get("/api/me/guest-invites", token: token)
            return standing.allowed
        } catch APIError.server(let status, _) where status == 403 || status == 404 {
            return false
        } catch {
            return true
        }
    }
}
