import SwiftUI

// Members invited by mail (the server's docs/entry-by-mail.md, "Members").
// The owner gives a first name and an address; the household has the tower
// mail the invitation. Before the first one the owner chooses their own PIN,
// since a PIN is what stands between the members of a household.

private struct HouseholdRefusal: Decodable { let code: String? }

extension MailEntry {
    /// A call to the household that keeps the refusal's `code`, which the
    /// screens here answer one by one.
    static func household<T: Decodable>(_ method: String, _ path: String, body: (some Encodable)? = nil as String?,
                                        session: SessionStore) async throws -> T {
        guard let server = session.serverURL, let token = session.tokenForActiveUser,
              let url = URL(string: (server.hasSuffix("/") ? String(server.dropLast()) : server) + path) else { throw APIError.requestFailed }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 30
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw APIError.requestFailed }
        if (200...299).contains(http.statusCode) { return try JSONDecoder().decode(T.self, from: data) }
        let refusal = try? JSONDecoder().decode(HouseholdRefusal.self, from: data)
        throw Refused(status: http.statusCode, code: refusal?.code ?? "http_\(http.statusCode)", wrong: false,
                      retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init))
    }

    /// What a refused invitation says to the owner.
    static func words(for refusal: Refused, session: SessionStore) -> String {
        switch refusal.code {
        case "email_invalid": return session.localized("invitemail.error.invalid")
        case "email_taken": return session.localized("invitemail.error.taken")
        case "email_theirs": return session.localized("invitemail.error.theirs")
        case "invitations_limited": return session.localized("invitemail.error.limited")
        case "tower_unreachable": return session.localized("invitemail.error.unreachable")
        case "pin_weak": return session.localized("pinsetup.weak")
        case "pin_format": return session.localized("pinsetup.invalid")
        default: return session.localized("signup.error.generic")
        }
    }

    /// What became of a member's invitation, in a few words; nil once they are in.
    static func invitationLabel(_ state: String?, session: SessionStore) -> String? {
        switch state {
        case "sent": return session.localized("invitemail.state.sent")
        case "undeliverable": return session.localized("invitemail.state.undeliverable")
        case "expired": return session.localized("invitemail.state.expired")
        default: return nil
        }
    }
}

/// « Inviter quelqu'un » : a first name, an address — and, the first time,
/// the owner's own PIN.
struct InviteByMailSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    /// Who is here already: someone invited twice would be here twice.
    let members: [ServerUser]
    let onInvited: (ServerUser) -> Void

    private enum Step { case form, pin, sent }
    @State private var step = Step.form
    @State private var name = ""
    @State private var email = ""
    @State private var pin = ""
    @State private var confirm = ""
    @State private var busy = false
    @State private var error: String?
    /// The one already here under that first name, shown before going on.
    @State private var namesake: ServerUser?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .form: form
                case .pin: pinForm
                case .sent: sent
                }
            }
            .navigationTitle(session.localized(step == .pin ? "invitemail.pin_title" : "members.invite_someone"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized(step == .sent ? "common.close" : "common.cancel")) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }

    private var form: some View {
        Form {
            Section {
                TextField(session.localized("member.name"), text: $name)
                    #if os(iOS)
                    .textInputAutocapitalization(.words)
                    .textContentType(.givenName)
                    #endif
                TextField(session.localized("invitemail.email"), text: $email)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    #endif
                    .onSubmit { submit() }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.localized("invitemail.intro"))
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            Section {
                Button { submit() } label: { label("invitemail.send") }
                    .disabled(busy || trimmedName.isEmpty || !address.contains("@"))
            }
        }
        .formStyle(.grouped)
        .alert(namesake.map { session.localized($0.role == "guest" ? "invitemail.namesake.guest" : "invitemail.namesake", $0.display_name) } ?? "",
               isPresented: Binding(get: { namesake != nil }, set: { if !$0 { namesake = nil } })) {
            Button(session.localized("invitemail.namesake.go_on")) { Task { await invite() } }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: {
            Text(session.localized("invitemail.namesake.message"))
        }
    }

    private var pinForm: some View {
        Form {
            Section {
                SecureField(session.localized("pinsetup.placeholder"), text: $pin)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .textContentType(.newPassword)
                SecureField(session.localized("pinsetup.confirm"), text: $confirm)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .textContentType(.newPassword)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(session.localized("invitemail.pin_why", trimmedName))
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
            Section {
                Button { Task { await choosePin() } } label: { label("invitemail.pin_then_send") }
                    .disabled(busy || pin.isEmpty || confirm.isEmpty)
            }
        }
        .formStyle(.grouped)
    }

    private var sent: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "paperplane")
                .font(.scaled(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text(session.localized("invitemail.sent", trimmedName))
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
            Text(session.localized("invitemail.sent_detail", address))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button(session.localized("common.close")) { dismiss() }
                .controlSize(.large)
                .glassProminentButton()
        }
        .padding(28)
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
    }

    private func label(_ key: String) -> some View {
        HStack {
            Spacer()
            if busy { ProgressView().controlSize(.small) } else { Text(session.localized(key)) }
            Spacer()
        }
    }

    /// Someone here already has this first name: say so before anything is sent.
    private func submit() {
        guard !busy, !trimmedName.isEmpty, address.contains("@") else { return }
        if let known = members.first(where: { Self.firstName($0.display_name) == Self.firstName(trimmedName) }) {
            namesake = known
        } else {
            Task { await invite() }
        }
    }

    private static func firstName(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return folded.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? folded
    }

    private func invite() async {
        guard !busy, !trimmedName.isEmpty, address.contains("@") else { return }
        busy = true
        error = nil
        defer { busy = false }
        do {
            let member: ServerUser = try await MailEntry.household("POST", "/api/users",
                body: ["display_name": trimmedName, "email": address, "lang": MailEntry.language(session)], session: session)
            onInvited(member)
            step = .sent
        } catch let r as MailEntry.Refused {
            if r.code == "owner_pin_first" { step = .pin } else { error = MailEntry.words(for: r, session: session) }
        } catch {
            self.error = session.localized("signup.error.unreachable")
        }
    }

    private func choosePin() async {
        let p = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.count >= 4, p.count <= 6, p.allSatisfy(\.isNumber) else { error = session.localized("pinsetup.invalid"); return }
        guard p == confirm.trimmingCharacters(in: .whitespacesAndNewlines) else { error = session.localized("pinsetup.mismatch"); return }
        guard !PinRules.tooEasy(p) else { error = session.localized("pinsetup.weak"); return }
        busy = true
        error = nil
        do {
            let _: OkResponse = try await MailEntry.household("POST", "/api/auth/set-pin", body: ["pin": p], session: session)
            busy = false
            step = .form
            await invite()
        } catch let r as MailEntry.Refused {
            busy = false
            error = MailEntry.words(for: r, session: session)
        } catch {
            busy = false
            self.error = session.localized("signup.error.unreachable")
        }
    }
}

/// On the sheet of a member who has not come in yet: where the invitation
/// went, what became of it, and sending it again — to a corrected address
/// when the first was wrong.
struct MemberInvitationBlock: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let member: ServerUser
    let onChanged: (ServerUser) -> Void

    @State private var email = ""
    @State private var busy = false
    @State private var note: String?
    @State private var error: String?

    private var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 8) {
            if let state = MailEntry.invitationLabel(member.invitation, session: session) {
                Text(state)
                    .font(.scaled(size: 12, weight: .medium))
                    .foregroundStyle(member.invitation == "sent" ? theme.inkMute : .red)
            }
            TextField(session.localized("invitemail.email"), text: $email)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .autocorrectionDisabled()
                .frame(maxWidth: 280)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
                #endif
            Button { Task { await resend() } } label: {
                Label(session.localized("invitemail.resend"), systemImage: "paperplane")
            }
            .glassBorderedButton()
            .disabled(busy || !address.contains("@"))
            if let note { Text(note).font(.scaled(size: 12)).foregroundStyle(theme.inkMute) }
            if let error { Text(error).font(.scaled(size: 12)).foregroundStyle(.red).multilineTextAlignment(.center) }
        }
        .onAppear { email = member.email ?? "" }
    }

    private func resend() async {
        busy = true
        error = nil
        note = nil
        defer { busy = false }
        do {
            let updated: ServerUser
            if address.lowercased() != (member.email ?? "").lowercased() {
                updated = try await MailEntry.household("PATCH", "/api/users/\(member.id)", body: ["email": address], session: session)
            } else {
                updated = try await MailEntry.household("POST", "/api/users/\(member.id)/invitation", body: [String: String](), session: session)
            }
            onChanged(updated)
            note = session.localized("invitemail.resent")
        } catch let r as MailEntry.Refused {
            error = MailEntry.words(for: r, session: session)
        } catch {
            self.error = session.localized("signup.error.unreachable")
        }
    }
}
