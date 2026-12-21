import SwiftUI

/// The sign-up under way, kept on the device: the secret the tower gave for
/// asking after it (POST /api/app/signup). Quitting the app between the form
/// and the confirmation mail loses nothing; it is forgotten once the Maurice
/// is joined, or once the tower no longer knows it.
enum SignupPoll {
    private static let key = "maurice.signup.poll"
    /// Kept in the Keychain, beside the session tokens (TokenVault). A value
    /// an earlier version left in UserDefaults moves there on the first read.
    static var saved: String? {
        get {
            if let old = UserDefaults.standard.string(forKey: key) {
                if TokenVault.get(key) == nil { TokenVault.set(old, key) }
                UserDefaults.standard.removeObject(forKey: key)
            }
            return TokenVault.get(key)
        }
        set {
            UserDefaults.standard.removeObject(forKey: key)
            if let newValue { TokenVault.set(newValue, key) } else { TokenVault.remove(key); email = nil }
        }
    }
    /// The address the confirmation went to, to name it on the wait.
    static var email: String? {
        get { UserDefaults.standard.string(forKey: key + ".email") }
        set { UserDefaults.standard.set(newValue, forKey: key + ".email") }
    }
}

/// « Créer mon Maurice »: the form, then the wait while the tower makes it,
/// then the household joined as a scanned invitation is — its first member,
/// its admin. Opened from the welcome screen.
struct SignupSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    let onJoined: () -> Void
    /// An access code already in hand (typed where an invitation's goes, or
    /// read off a tower link), and the address wished for, to start the form with.
    var code = ""
    var name = ""
    @State private var poll: String? = SignupPoll.saved

    var body: some View {
        NavigationStack {
            Group {
                if let poll {
                    // The same wait as every entry by mail: the click on the
                    // link is enough, wherever it is made.
                    MailWaitView(poll: poll, email: SignupPoll.email ?? "", use: "signup",
                                 onEntered: { SignupPoll.saved = nil; onJoined() },
                                 startOver: {
                                     SignupPoll.saved = nil
                                     self.poll = nil
                                 })
                } else {
                    SignupForm(name: name) { secret, email in
                        SignupPoll.email = email
                        SignupPoll.saved = secret
                        poll = secret
                    }
                }
            }
            .navigationTitle(session.localized("signup.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized(poll == nil ? "common.cancel" : "common.close")) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 520)
        #endif
    }
}

// MARK: - The form

/// GET /api/names/<name> on the tower.
private struct NameCheck: Decodable {
    let ok: Bool
    let name: String?
    let reason: String?
}

/// GET /api/suggest?q=… on the tower.
private struct SuggestResponse: Decodable {
    struct Suggestion: Decodable { let name: String; let ok: Bool }
    let suggestions: [Suggestion]
}

struct SignupForm: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    /// An address that already answered a mail, with the request that proves
    /// it: shown, not asked, and no confirmation mail follows.
    var proved: (poll: String, email: String)? = nil
    let onSent: (String, String) -> Void

    @State private var firstName = ""
    @State private var name: String
    @State private var email = ""
    @State private var terms = false

    /// The address as the tower last judged it: nil while unasked.
    @State private var check: NameCheck?
    @State private var checking = false
    @State private var suggestions: [String] = []
    @State private var busy = false
    @State private var error: String?

    init(name: String = "", proved: (poll: String, email: String)? = nil, onSent: @escaping (String, String) -> Void) {
        self.onSent = onSent
        self.proved = proved
        _name = State(initialValue: name)
    }

    private var tower: TowerClient {
        TowerClient(baseURL: Tower.baseURL, language: session.localeIdentifier ?? Locale.preferredLanguages.first)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces).lowercased() }

    private var canSend: Bool {
        !busy && terms && check?.ok == true
            && !firstName.trimmingCharacters(in: .whitespaces).isEmpty
            && (proved != nil || email.contains("@"))
    }

    var body: some View {
        Form {
            Section {
                TextField(session.localized("signup.first_name"), text: $firstName)
                    #if os(iOS)
                    .textContentType(.givenName)
                    #endif
            } footer: {
                Text(session.localized("signup.intro"))
            }

            Section {
                HStack(spacing: 2) {
                    TextField(session.localized("signup.name_placeholder"), text: $name)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    Text(".\(Tower.zone)").foregroundStyle(.secondary)
                }
                if !suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(suggestions, id: \.self) { s in
                                Button(s) { name = s }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            } header: {
                Text(session.localized("signup.name"))
            } footer: {
                nameStatus
            }

            Section {
                if let proved {
                    Text(proved.email).foregroundStyle(.secondary)
                } else {
                    TextField(session.localized("signup.email"), text: $email)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        #endif
                }
            } footer: {
                Text(session.localized("signup.email_caption"))
            }

            Section {
                Toggle(isOn: $terms) {
                    Text(termsText).font(.footnote)
                }
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button { Task { await send() } } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView().controlSize(.small) } else { Text(session.localized("signup.submit")) }
                        Spacer()
                    }
                }
                .disabled(!canSend)
            }
        }
        .formStyle(.grouped)
        // The address, asked about as it is typed.
        .task(id: trimmedName) {
            check = nil
            guard !trimmedName.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            checking = true
            defer { checking = false }
            let path = "/api/names/" + (trimmedName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trimmedName)
            if let answer: NameCheck = try? await tower.get(path), !Task.isCancelled { check = answer }
        }
        // Addresses to choose from, from the first name.
        .task(id: firstName.trimmingCharacters(in: .whitespaces)) {
            let q = firstName.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { suggestions = []; return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let path = "/api/suggest?q=" + (q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q)
            if let answer: SuggestResponse = try? await tower.get(path), !Task.isCancelled {
                suggestions = Array(answer.suggestions.filter(\.ok).map(\.name).prefix(4))
            }
        }
    }

    @ViewBuilder private var nameStatus: some View {
        if checking {
            Text(session.localized("signup.name.checking"))
        } else if let check, !trimmedName.isEmpty {
            if check.ok {
                Label(session.localized("signup.name.ok", "\(check.name ?? trimmedName).\(Tower.zone)"), systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            } else {
                Label(session.localized(check.reason == "taken" ? "signup.name.taken"
                                        : check.reason == "reserved" ? "signup.name.reserved" : "signup.name.shape"),
                      systemImage: "xmark.circle")
                    .foregroundStyle(.red)
            }
        } else {
            Text(session.localized("signup.name_caption"))
        }
    }

    private var termsText: AttributedString {
        let raw = session.localized("signup.terms", SafetyLinks.terms.absoluteString, SafetyLinks.privacy.absoluteString)
        return (try? AttributedString(markdown: raw)) ?? AttributedString(raw)
    }

    private func send() async {
        guard canSend else { return }
        error = nil
        busy = true
        defer { busy = false }
        // The `device` is what tells the tower this app enters by mail: no
        // code, no provider, and the terms shown above taken as accepted.
        struct Body: Encodable {
            let first_name, name: String
            let email, poll: String?
            let lang: String
            let device: MailEntry.Device
        }
        struct Answer: Decodable { let poll: String }
        let address = proved?.email ?? email.trimmingCharacters(in: .whitespaces)
        do {
            let answer: Answer = try await tower.post("/api/app/signup", body: Body(
                first_name: firstName.trimmingCharacters(in: .whitespaces),
                name: check?.name ?? trimmedName,
                email: proved == nil ? address : nil,
                poll: proved?.poll,
                lang: MailEntry.language(session),
                device: .current))
            onSent(answer.poll, address)
        } catch let e as TowerError {
            if ["taken", "reserved", "shape"].contains(e.code) { check = NameCheck(ok: false, name: nil, reason: e.code) }
            error = e.message ?? session.localized("signup.error.generic")
        } catch {
            self.error = session.localized("signup.error.unreachable")
        }
    }
}
