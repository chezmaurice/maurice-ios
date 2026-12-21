import SwiftUI
#if os(iOS)
import UIKit
#endif

// Entering a Maurice by mail (the server's docs/entry-by-mail.md).
//
// One mechanism: a link received by mail. The app asks the tower for one, the
// person opens it — here or on another device —, the tower hands the app a
// short attestation that the address answered, and the household it is for
// decides who comes in: nothing more when its member is alone, a PIN asked or
// chosen when there are several. The same wait serves a sign-up, an entry, a
// forgotten PIN and an invitation.

// MARK: - What is said to the tower and to the household

enum MailEntry {
    /// What this app runs on, as the tower shows it on the page "this device is waiting".
    struct Device: Encodable {
        let kind: String
        let label: String
        var install_id: String? = nil

        static var current: Device {
            #if os(macOS)
            return Device(kind: "desktop", label: "Mac")
            #else
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            return Device(kind: pad ? "tablet" : "phone", label: UIDevice.current.model)
            #endif
        }

        /// The same, with the install the household lists under "My devices".
        static var named: Device {
            var d = current
            d.install_id = DeviceReport.current().install_id
            return d
        }
    }

    struct Poll: Decodable {
        let poll: String
        /// The review instance's own address: the word is asked instead of a mail.
        let review: Review?
        struct Review: Decodable { let server: String }
    }

    struct Household: Decodable, Identifiable, Hashable {
        let server: String
        let name: String?
        let display_name: String?
        var id: String { server }
        var title: String { display_name?.isEmpty == false ? display_name! : (URL(string: server)?.host ?? server) }
    }

    /// GET /api/app/requests/<poll>.
    struct Request: Decodable {
        let state: String
        let households: [Household]?
    }

    /// POST /api/app/links/open.
    struct Opened: Decodable {
        let state: String?
        let page: String?
        let invite: Bool?
        /// The link of a mail to an address no Maurice knows: the request to
        /// go on with, towards making one.
        let create: Create?
        struct Create: Decodable, Equatable { let poll, email: String }
    }

    struct Entered: Decodable {
        let user_id: String
        let token: String
        let role: String?
    }

    /// A refusal of the household's, by its code.
    struct Refused: Error {
        let status: Int
        let code: String
        let wrong: Bool
        let retryAfter: Int?
    }

    static func tower(_ session: SessionStore) -> TowerClient {
        TowerClient(baseURL: Tower.baseURL, language: session.localeIdentifier ?? Locale.preferredLanguages.first)
    }

    static func language(_ session: SessionStore) -> String {
        String((session.localeIdentifier ?? Locale.preferredLanguages.first ?? "en").prefix(2)).lowercased()
    }

    /// POST /api/app/enter: a link to enter, or to choose a new PIN.
    static func ask(_ email: String, use: String, session: SessionStore) async throws -> Poll {
        // `speaks`: this app follows a request to `to_create`, so the mail
        // to an address no Maurice knows may offer to make one.
        struct Body: Encodable { let email, lang, use: String; let device: Device; var speaks = ["to_create"] }
        return try await tower(session).post("/api/app/enter",
            body: Body(email: email, lang: language(session), use: use, device: .current))
    }

    static func follow(_ poll: String, session: SessionStore) async throws -> Request {
        try await tower(session).get("/api/app/requests/" + poll)
    }

    /// The attestation for one household: its nonce first, then the tower's signature over it.
    static func attestation(poll: String, server: String, session: SessionStore) async throws -> String {
        struct Nonce: Decodable { let nonce: String }
        struct Body: Encodable { let server, nonce: String }
        struct Answer: Decodable { let attestation: String }
        let nonce: Nonce = try await APIClient(baseURL: server).post("/api/auth/nonce", body: [String: String]())
        let answer: Answer = try await tower(session).post("/api/app/requests/\(poll)/attest",
            body: Body(server: server, nonce: nonce.nonce))
        return answer.attestation
    }

    /// POST /api/auth/attested on the household. Throws `Refused` with the
    /// household's code: `pin_required`, `pin_to_choose`, `pin_weak`…
    static func present(_ attestation: String, to server: String, pin: String? = nil, newPin: String? = nil) async throws -> Entered {
        struct Body: Encodable { let attestation: String; let device: Device; let pin: String?; let new_pin: String? }
        struct Refusal: Decodable { let code: String?; let wrong: Bool?; let retry_after: Int? }
        let base = server.hasSuffix("/") ? String(server.dropLast()) : server
        guard let url = URL(string: base + "/api/auth/attested") else { throw APIError.requestFailed }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.timeoutInterval = 30
        r.httpBody = try JSONEncoder().encode(Body(attestation: attestation, device: .named, pin: pin, new_pin: newPin))
        let (data, response) = try await URLSession.shared.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw APIError.requestFailed }
        if (200...299).contains(http.statusCode) { return try JSONDecoder().decode(Entered.self, from: data) }
        let body = try? JSONDecoder().decode(Refusal.self, from: data)
        throw Refused(status: http.statusCode, code: body?.code ?? "http_\(http.statusCode)", wrong: body?.wrong ?? false,
                      retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
    }

    /// The token of `https://account.<tower>/e/<token>`, when the URL is one.
    static func linkToken(in url: URL) -> String? {
        guard let host = url.host?.lowercased(), host == URL(string: Tower.baseURL)?.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts[0] == "e", !parts[1].isEmpty else { return nil }
        return parts[1]
    }

    /// The link itself, for the browser.
    static func page(for token: String) -> URL? { URL(string: Tower.baseURL + "/e/" + token) }

    /// POST /api/app/links/open: the link is this app's to open (`state`),
    /// another device's (`page`, shown in the browser) or an invitation.
    static func open(link token: String, poll: String?, session: SessionStore) async throws -> Opened {
        struct Body: Encodable { let token: String; let poll: String? }
        return try await tower(session).post("/api/app/links/open", body: Body(token: token, poll: poll))
    }

    /// POST /api/app/invitations/exchange: the invitation becomes a request
    /// already approved for its one household.
    static func exchange(invitation token: String, session: SessionStore) async throws -> String {
        struct Body: Encodable { let token: String; let device: Device }
        let answer: Poll = try await tower(session).post("/api/app/invitations/exchange", body: Body(token: token, device: .current))
        return answer.poll
    }

    /// The member is in: the household is this device's, and they are signed in on it.
    @MainActor static func finish(_ entered: Entered, server: String, session: SessionStore) async throws {
        let api = APIClient(baseURL: server)
        let health: HealthResponse? = try? await api.get("/api/health")
        let me: ServerUser = try await api.get("/api/users/me", token: entered.token)
        session.pair(serverURL: server, name: health?.household, color: health?.household_color, icon: health?.household_icon)
        session.sessionEnded = false
        session.loginUser(entered.user_id, token: entered.token)
        var users = session.deviceUsers.filter { $0.id != entered.user_id }
        users.append(DeviceUser(from: me))
        session.updateDeviceUsers(users)
    }
}

/// An entry under way, kept on the device like a sign-up's: quitting the app
/// to read the mail loses nothing.
enum MailEntryPoll {
    private static let key = "maurice.entry.poll"
    static var saved: (poll: String, email: String, use: String)? {
        get {
            guard let raw = TokenVault.get(key) else { return nil }
            let parts = raw.split(separator: "\n", maxSplits: 2).map(String.init)
            return parts.count == 3 ? (parts[0], parts[1], parts[2]) : nil
        }
        set {
            if let v = newValue { TokenVault.set("\(v.poll)\n\(v.email)\n\(v.use)", key) } else { TokenVault.remove(key) }
        }
    }
}

// MARK: - « Entrer avec mon adresse mail »

/// The address, then the wait. `use` is "enter", or "pin" for a forgotten PIN.
struct MailEntrySheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    var use = "enter"
    var prefill = ""
    /// The household asked from, when there is one: chosen without asking
    /// among those that know the address.
    var preferred: String? = nil
    /// The address was given on the welcome screen: the mail leaves at once.
    var sendAtOnce = false
    let onEntered: () -> Void

    @State private var email = ""
    @State private var waiting: (poll: String, email: String)?
    /// The review instance's address was given: its word is asked, no mail leaves.
    @State private var review: (server: String, email: String)?
    @State private var word = ""
    @State private var busy = false
    @State private var error: String?
    /// The PIN was asked and is forgotten: the same address is mailed a link
    /// for a new one, without leaving the sheet.
    @State private var forgot = false
    private var asked: String { forgot ? "pin" : use }

    var body: some View {
        NavigationStack {
            Group {
                if let review {
                    reviewForm(review)
                } else if let waiting {
                    MailWaitView(poll: waiting.poll, email: waiting.email, use: asked, preferred: preferred,
                                 onEntered: { MailEntryPoll.saved = nil; onEntered() },
                                 startOver: { MailEntryPoll.saved = nil; forgot = false; self.waiting = nil },
                                 resend: { await send(waiting.email) },
                                 forgot: asked == "enter" ? { forgot = true; Task { await send(waiting.email) } } : nil)
                        // A new request is a new wait.
                        .id(waiting.poll)
                } else {
                    form
                }
            }
            .navigationTitle(session.localized(asked == "pin" ? "mailentry.pin_title" : "mailentry.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized(waiting == nil ? "common.cancel" : "common.close")) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 480)
        #endif
        .onAppear {
            if email.isEmpty { email = prefill }
            if waiting == nil, let saved = MailEntryPoll.saved, saved.use == use, !sendAtOnce || saved.email == prefill {
                waiting = (saved.poll, saved.email)
            } else if sendAtOnce, waiting == nil {
                Task { await send(prefill) }
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                TextField(session.localized("signup.email"), text: $email)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    #endif
                    .onSubmit { Task { await send(email) } }
            } footer: {
                Text(session.localized(use == "pin" ? "mailentry.pin_intro" : "mailentry.intro"))
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
            Section {
                Button { Task { await send(email) } } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView().controlSize(.small) } else { Text(session.localized("mailentry.send")) }
                        Spacer()
                    }
                }
                .disabled(busy || !email.contains("@"))
            }
        }
        .formStyle(.grouped)
    }

    // The people who test the app for a store cannot read a mailbox of
    // ours: on the review instance alone, a word stands in for the mail.
    private func reviewForm(_ review: (server: String, email: String)) -> some View {
        Form {
            Section {
                SecureField(session.localized("mailentry.review_word"), text: $word)
                    .textContentType(.password)
                    .onSubmit { Task { await enterReview(review) } }
            } header: {
                Text(review.email)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.localized("mailentry.review_intro"))
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            Section {
                Button { Task { await enterReview(review) } } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView().controlSize(.small) } else { Text(session.localized("mailentry.enter")) }
                        Spacer()
                    }
                }
                .disabled(busy || word.isEmpty)
            }
        }
        .formStyle(.grouped)
    }

    private func enterReview(_ review: (server: String, email: String)) async {
        guard !busy, !word.isEmpty else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let entered: MailEntry.Entered = try await APIClient(baseURL: review.server)
                .post("/api/auth/review", body: ["email": review.email, "word": word])
            try await MailEntry.finish(entered, server: review.server, session: session)
            onEntered()
        } catch APIError.server(let status, _) {
            error = session.localized(status == 429 ? "mailentry.error.limited" : "mailentry.review_wrong")
        } catch {
            self.error = session.localized("signup.error.unreachable")
        }
    }

    private func send(_ raw: String) async {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.contains("@"), !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let answer = try await MailEntry.ask(address, use: asked, session: session)
            if let instance = answer.review {
                review = (instance.server, address)
                return
            }
            MailEntryPoll.saved = (answer.poll, address, asked)
            waiting = (answer.poll, address)
        } catch let e as TowerError {
            error = e.status == 429 ? session.localized("mailentry.error.limited")
                : (e.message ?? session.localized("signup.error.generic"))
        } catch {
            self.error = session.localized("signup.error.unreachable")
        }
    }
}

// MARK: - The wait, and what the household asks next

/// Asks the tower every few seconds what became of the link, then presents
/// the attestation to the household. `use`: "signup", "enter", "pin" or "invite".
struct MailWaitView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.openURL) private var openURL
    let poll: String
    let email: String
    let use: String
    /// The household asked from, chosen without asking when it knows the address.
    var preferred: String? = nil
    let onEntered: () -> Void
    let startOver: () -> Void
    /// Sends the mail again; nil where there is nothing to send again.
    var resend: (() async -> Void)? = nil
    /// « PIN oublié ? » where the PIN is asked: asks for a new one by mail.
    var forgot: (() -> Void)? = nil

    @State private var state = "sent"
    @State private var households: [MailEntry.Household] = []
    @State private var chosen: MailEntry.Household?
    /// What the household asked: nil, "pin_required" or "pin_to_choose".
    @State private var question: String?
    @State private var pin = ""
    @State private var confirm = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var unanswered = false
    @State private var sentAgain = false
    /// The link opened here belonged to another request (the first of two
    /// mails, say): the tower gave this wait a new poll for that one.
    @State private var taken: MailEntry.Opened.Create?
    /// The sign-up left: an answer still in flight must not bring its form back.
    @State private var signedUp = false

    private var currentPoll: String { taken?.poll ?? poll }
    private var currentEmail: String { taken?.email ?? email }

    var body: some View {
        Group {
            if let chosen, let question {
                pinForm(chosen, question)
            } else if state == "approved", chosen == nil, households.count > 1 {
                chooser
            } else if state == "to_create" {
                // The address answered and no Maurice knows it: make one. The
                // same request goes on, so the wait takes over once it is sent.
                SignupForm(proved: (currentPoll, currentEmail)) { _, _ in signedUp = true; state = "building" }
                    .navigationTitle(session.localized("signup.title"))
            } else {
                status
            }
        }
        .task(id: currentPoll) { await follow() }
        .onAppear { session.entryWaits += 1 }
        .onDisappear { session.entryWaits -= 1 }
        // The link of the mail, opened on this very device: it is this
        // request's when the tower says so, and the wait goes on by itself.
        .task(id: session.pendingEntryLink) {
            guard let token = session.pendingEntryLink else { return }
            session.pendingEntryLink = nil
            // On its own: emptying the link above ends this task, and the
            // call to the tower must not end with it.
            Task { @MainActor in
                let opened: MailEntry.Opened
                do { opened = try await MailEntry.open(link: token, poll: currentPoll, session: session) }
                catch let e as TowerError where e.status == 404 {
                    // Not a link of the entry by mail: the browser's to show.
                    if let url = MailEntry.page(for: token) { openURL(url) }
                    return
                } catch { return }
                if let page = opened.page, let url = URL(string: page) { openURL(url) }
                else if let create = opened.create {
                    // The link is used up by this very answer: go on with the
                    // poll it gave, here, and keep it for a return to the app.
                    MailEntryPoll.saved = (create.poll, create.email, "enter")
                    signedUp = false
                    state = "to_create"
                    taken = create
                }
                // An invitation: the root takes it.
                else if opened.invite == true { session.pendingInviteLink = token }
            }
        }
    }

    // The mail, the making, or why it stopped.
    private var status: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: icon)
                .font(.scaled(size: 46, weight: .light))
                .foregroundStyle(.secondary)
                .symbolEffect(.pulse, isActive: !stopped)
            Text(headline)
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            if !stopped { ProgressView().controlSize(.small) }
            Spacer()
            if state == "sent", let resend {
                Button(session.localized(sentAgain ? "mailentry.sent_again" : "mailentry.resend")) {
                    Task { sentAgain = true; await resend() }
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                .disabled(sentAgain)
            }
            Button(session.localized(use == "signup" ? "signup.start_over" : "mailentry.change_address"),
                   role: stopped || use != "signup" ? nil : .destructive) { startOver() }
                .font(.footnote)
                .buttonStyle(.borderless)
        }
        .padding(28)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
    }

    private var stopped: Bool { ["undeliverable", "refused", "expired", "lost"].contains(state) }

    private var icon: String {
        switch state {
        case "undeliverable", "lost": return "exclamationmark.triangle"
        case "refused": return "hand.raised"
        case "expired": return "clock"
        case "building": return "sparkles"
        case "approved": return "checkmark.circle"
        default: return "envelope.badge"
        }
    }

    private var headline: String {
        switch state {
        case "undeliverable": return session.localized("mailentry.undeliverable", currentEmail)
        case "refused": return session.localized("mailentry.refused")
        case "expired": return session.localized("mailentry.expired")
        case "lost": return session.localized("signup.wait.lost")
        case "building": return session.localized("signup.wait.making")
        case "approved": return session.localized(unanswered ? "signup.wait.address" : "mailentry.entering")
        default: return session.localized("mailentry.look", currentEmail)
        }
    }

    private var detail: String {
        switch state {
        case "undeliverable": return session.localized("mailentry.undeliverable_detail")
        case "refused": return session.localized("mailentry.refused_detail")
        case "expired": return session.localized("mailentry.expired_detail")
        case "lost": return ""
        case "building": return session.localized("signup.wait.making_detail")
        case "approved": return unanswered ? session.localized("signup.wait.address_detail") : ""
        default: return session.localized(use == "signup" ? "mailentry.look_detail_signup" : "mailentry.look_detail")
        }
    }

    // The address is known to several Maurices: which one.
    private var chooser: some View {
        Form {
            Section {
                ForEach(households) { h in
                    Button {
                        chosen = h
                        Task { await enter(h) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.title).foregroundStyle(.primary)
                            Text(URL(string: h.server)?.host ?? h.server).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(session.localized("mailentry.which"))
            }
        }
        .formStyle(.grouped)
    }

    // The PIN: asked when the member has one, chosen when they have none.
    private func pinForm(_ household: MailEntry.Household, _ question: String) -> some View {
        Form {
            Section {
                SecureField(session.localized("pinsetup.placeholder"), text: $pin)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .textContentType(question == "pin_required" ? .password : .newPassword)
                if question == "pin_to_choose" {
                    SecureField(session.localized("pinsetup.confirm"), text: $confirm)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .textContentType(.newPassword)
                }
            } header: {
                Text(household.title)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.localized(question == "pin_required" ? "mailentry.pin_ask"
                                           : use == "pin" ? "mailentry.pin_new" : "mailentry.pin_choose"))
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
            }
            Section {
                Button { Task { await answer(household, question) } } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView().controlSize(.small) } else { Text(session.localized("mailentry.enter")) }
                        Spacer()
                    }
                }
                .disabled(busy || pin.count < 4 || (question == "pin_to_choose" && confirm.isEmpty))
            }
            if question == "pin_required", let forgot {
                Section {
                    Button(session.localized("mailentry.pin_forgot"), action: forgot)
                        .font(.footnote)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func answer(_ household: MailEntry.Household, _ question: String) async {
        let p = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        if question == "pin_to_choose" {
            guard p.count >= 4, p.count <= 6, p.allSatisfy(\.isNumber) else { problem = session.localized("pinsetup.invalid"); return }
            guard p == confirm.trimmingCharacters(in: .whitespacesAndNewlines) else { problem = session.localized("pinsetup.mismatch"); return }
            guard !PinRules.tooEasy(p) else { problem = session.localized("pinsetup.weak"); return }
        }
        await enter(household, pin: question == "pin_required" ? p : nil, newPin: question == "pin_to_choose" ? p : nil)
    }

    private func follow() async {
        while !Task.isCancelled {
            if state != "approved" || chosen == nil {
                do {
                    let asked = currentPoll
                    let r = try await MailEntry.follow(asked, session: session)
                    // Another request took over meanwhile: its own task follows it.
                    guard asked == currentPoll, !Task.isCancelled else { return }
                    if !(signedUp && r.state == "to_create") { state = r.state }
                    households = r.households ?? []
                    if r.state == "approved", chosen == nil,
                       let one = households.count == 1 ? households[0] : households.first(where: { same($0.server, preferred) }) {
                        chosen = one
                        await enter(one)
                    }
                    if stopped { return }
                } catch let e as TowerError where e.status == 404 {
                    if !Task.isCancelled { state = "lost" }
                    return
                } catch {
                    // Offline for a moment: ask again.
                }
            } else if unanswered, question == nil, let chosen {
                // Made, but its address does not answer from here yet.
                await enter(chosen)
            }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func same(_ a: String, _ b: String?) -> Bool {
        guard let b else { return false }
        let bare = { (s: String) in (s.hasSuffix("/") ? String(s.dropLast()) : s).lowercased() }
        return bare(a) == bare(b)
    }

    /// Present a fresh attestation to the household, with the PIN when there is one to give.
    private func enter(_ household: MailEntry.Household, pin: String? = nil, newPin: String? = nil) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        // A household just made answers the tower before it answers this
        // network: wait for it here rather than open on an error.
        let health: HealthResponse? = try? await APIClient(baseURL: household.server).get("/api/health")
        guard health?.status == "ok" else { unanswered = true; return }
        unanswered = false
        do {
            let attestation = try await MailEntry.attestation(poll: currentPoll, server: household.server, session: session)
            let entered = try await MailEntry.present(attestation, to: household.server, pin: pin, newPin: newPin)
            try await MailEntry.finish(entered, server: household.server, session: session)
            if taken != nil { MailEntryPoll.saved = nil }
            onEntered()
        } catch let r as MailEntry.Refused {
            switch r.code {
            case "pin_required":
                question = "pin_required"
                if r.wrong { problem = session.localized("mailentry.pin_wrong"); self.pin = "" }
            case "pin_to_choose":
                question = "pin_to_choose"
            case "pin_weak": problem = session.localized("pinsetup.weak")
            case "pin_format": problem = session.localized("pinsetup.invalid")
            case "unknown_member": problem = session.localized("mailentry.error.unknown_member")
            default:
                problem = session.localized(r.status == 429 ? "mailentry.error.limited" : "mailentry.error.refused")
            }
        } catch let e as TowerError {
            // The ten minutes for asking the tower again are over.
            if e.status == 410 || e.status == 409 { state = "expired" } else {
                problem = e.message ?? session.localized("signup.error.generic")
            }
        } catch {
            problem = session.localized("signup.error.unreachable")
        }
    }
}

// MARK: - A link opened with no wait on screen

/// At the root of the app: the link of a mail when no wait is there to take
/// it — the app was quit meanwhile, or the link is an invitation.
private struct MailLinks: ViewModifier {
    @Environment(SessionStore.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var waiting: Waiting?
    @State private var problem: String?

    struct Waiting: Identifiable {
        let poll: String
        let email: String
        let use: String
        var id: String { poll }
    }

    func body(content: Content) -> some View {
        content
            .task(id: session.pendingEntryLink) {
                guard session.pendingEntryLink != nil else { return }
                // A wait on screen takes it first.
                try? await Task.sleep(for: .milliseconds(400))
                guard session.entryWaits <= 0, let token = session.pendingEntryLink else { return }
                session.pendingEntryLink = nil
                // On its own: emptying the link above ends this task.
                Task { @MainActor in await open(token) }
            }
            // An invitation met by a wait that was for something else.
            .task(id: session.pendingInviteLink) {
                guard let token = session.pendingInviteLink else { return }
                session.pendingInviteLink = nil
                Task { @MainActor in await open(token) }
            }
            .sheet(item: $waiting) { w in
                NavigationStack {
                    MailWaitView(poll: w.poll, email: w.email, use: w.use,
                                 onEntered: { clear(w); waiting = nil },
                                 startOver: { clear(w); waiting = nil })
                        .navigationTitle(session.localized(w.use == "invite" ? "mailentry.invite_title" : "mailentry.title"))
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(session.localized("common.close")) { waiting = nil }
                            }
                        }
                }
                #if os(macOS)
                .frame(minWidth: 440, minHeight: 480)
                #endif
                .environment(session)
            }
            .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(session.localized("common.close")) { problem = nil }
            }
    }

    private func clear(_ w: Waiting) {
        if w.use == "signup" { SignupPoll.saved = nil } else if w.use != "invite" { MailEntryPoll.saved = nil }
    }

    private func open(_ token: String) async {
        // The request this install asked for, if one is under way.
        let mine: Waiting? = MailEntryPoll.saved.map { Waiting(poll: $0.poll, email: $0.email, use: $0.use) }
            ?? SignupPoll.saved.map { Waiting(poll: $0, email: SignupPoll.email ?? "", use: "signup") }
        do {
            let opened = try await MailEntry.open(link: token, poll: mine?.poll, session: session)
            if opened.invite == true {
                let poll = try await MailEntry.exchange(invitation: token, session: session)
                waiting = Waiting(poll: poll, email: "", use: "invite")
            } else if let create = opened.create {
                // No Maurice knows the address: the request the link belongs
                // to is this install's from here on.
                MailEntryPoll.saved = (create.poll, create.email, "enter")
                waiting = Waiting(poll: create.poll, email: create.email, use: "enter")
            } else if let page = opened.page, let url = URL(string: page) {
                openURL(url)
            } else if let mine {
                waiting = mine
            }
        } catch let e as TowerError where e.status == 404 {
            // A token the entry by mail does not know: another kind of link
            // the tower mails under the same path. The browser shows it.
            if let url = MailEntry.page(for: token) { openURL(url) }
        } catch let e as TowerError {
            problem = e.message ?? session.localized(e.status == 410 ? "mailentry.link_over" : "signup.error.generic")
        } catch {
            problem = session.localized("signup.error.unreachable")
        }
    }
}

extension View {
    /// Takes the links of Maurice's mails the app is opened with.
    func mailLinks() -> some View { modifier(MailLinks()) }
}
