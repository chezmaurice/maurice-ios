import SwiftUI

// Settings → Models, the admin's. A household has one model, everyone's: the
// default. Here the admin may offer others beside it — to every member — and
// change the default among the models the household can call. With nothing
// offered, nobody is shown a choice of model anywhere in the app. A model can
// also be given to some members only (26 November 2026): until then that took
// the console, which only the machine itself opens.
//
// Server: GET /api/admin/models, PUT /api/admin/models/offered,
// PUT /api/admin/models/:id/members, and the default through
// PATCH /api/admin/settings (routes/admin.ts).

private struct AdminModels: Decodable {
    struct Row: Decodable, Identifiable {
        let id: String
        let name: String
        let provider: String
        let sub: String?
        let desc: String?
        let is_default: Bool
        let offered: Bool
        let granted_to: [String]?
    }
    struct Member: Decodable, Identifiable {
        let id: String
        let display_name: String
    }
    let members: [Member]?
    let default_model: String
    let recommended_model: String?
    let models: [Row]
}

private struct OfferedBody: Encodable { let model_ids: [String] }
private struct MembersBody: Encodable { let member_ids: [String] }
private struct DefaultBody: Encodable { let default_model: String }
private struct SettingsAnswer: Decodable { let default_model: String }

struct ModelsPane: View {
    @Environment(SessionStore.self) private var session
    @Environment(MauriceStore.self) private var store: MauriceStore?
    @Environment(\.mauriceTheme) private var theme
    let accent: Color

    @State private var data: AdminModels?
    @State private var provider: AdminProvider?
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if provider?.can_change == true {
                ProviderGroup(accent: accent, data: $provider) { await load(); await store?.loadModels() }
            }
            if let data {
                defaultGroup(data)
                let others = data.models.filter { !$0.is_default }
                if !others.isEmpty { offeredGroup(others, members: data.members ?? []) }
            } else if failed {
                SetCaption(session.localized("models.error"))
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if failed, data != nil {
                Text(session.localized("models.error")).font(.scaled(size: 13)).foregroundStyle(.red)
            }
        }
        .task { await load() }
        .task { await loadProvider() }
    }

    /// The household's provider, when it has a host to ask for another. A
    /// server that does not know the route yet shows no group.
    private func loadProvider() async {
        guard let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        provider = try? await APIClient(baseURL: url).get("/api/admin/provider", token: token)
    }

    // MARK: Everyone's model

    private func defaultGroup(_ data: AdminModels) -> some View {
        let current = data.models.first { $0.is_default }
        let recommended = data.recommended_model.flatMap { id in data.models.first { $0.id == id } }
        return SetGroup(session.localized("models.default.kicker")) {
            SetCard {
                HStack(spacing: 11) {
                    ProviderBadge(provider: current?.provider ?? "scaleway", size: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current?.name ?? data.default_model)
                            .font(.scaled(size: 13.5)).foregroundStyle(theme.ink).lineLimit(1)
                        if let sub = current?.sub, !sub.isEmpty {
                            Text(sub).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if data.models.count > 1 {
                        Menu {
                            ForEach(data.models) { m in
                                Button {
                                    Task { await setDefault(m.id) }
                                } label: {
                                    if m.is_default { Label(m.name, systemImage: "checkmark") } else { Text(m.name) }
                                }
                            }
                        } label: {
                            Text(session.localized("models.default.change"))
                                .font(.scaled(size: 12.5)).foregroundStyle(accent.legible(onDark: theme.isDark))
                        }
                        .disabled(busy)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
            if let recommended, recommended.id == data.default_model {
                SetCaption(session.localized("models.default.recommended"))
            } else if let recommended {
                SetCaption(session.localized("models.default.caption"))
                Button(session.localized("models.default.use_recommended", recommended.name)) {
                    Task { await setDefault(recommended.id) }
                }
                .font(.scaled(size: 12.5)).buttonStyle(.plain)
                .foregroundStyle(accent.legible(onDark: theme.isDark))
                .disabled(busy)
            } else {
                SetCaption(session.localized("models.default.caption"))
            }
        }
    }

    // MARK: Also offered

    private func offeredGroup(_ others: [AdminModels.Row], members: [AdminModels.Member]) -> some View {
        SetGroup(session.localized("models.offered.kicker")) {
            SetCard {
                ForEach(Array(others.enumerated()), id: \.element.id) { index, m in
                    if index > 0 { SetDivider() }
                    HStack(spacing: 11) {
                        ProviderBadge(provider: m.provider, size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.name).font(.scaled(size: 13.5)).foregroundStyle(theme.ink).lineLimit(1)
                            if let desc = m.desc, !desc.isEmpty {
                                Text(desc).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute)
                                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                        forWhom(m, members: members)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                }
            }
            SetCaption(session.localized("models.offered.caption"))
        }
    }

    /// Who may choose this model: the whole household, some members, or nobody.
    private func forWhom(_ m: AdminModels.Row, members: [AdminModels.Member]) -> some View {
        let granted = Set(m.granted_to ?? [])
        let names = members.filter { granted.contains($0.id) }.map(\.display_name)
        let summary = m.offered
            ? session.localized("models.for.everyone")
            : (names.isEmpty ? session.localized("models.for.nobody") : names.joined(separator: ", "))
        return Menu {
            Toggle(session.localized("models.for.everyone"), isOn: Binding(
                get: { m.offered }, set: { on in Task { await offer(m.id, on) } }))
            if !m.offered, !members.isEmpty {
                Section(session.localized("models.for.only")) {
                    ForEach(members) { member in
                        Toggle(member.display_name, isOn: Binding(
                            get: { granted.contains(member.id) },
                            set: { on in Task { await grant(m.id, member: member.id, on, current: granted) } }))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(summary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.scaled(size: 10))
            }
            .font(.scaled(size: 12.5))
            .foregroundStyle(m.offered || !names.isEmpty ? accent.legible(onDark: theme.isDark) : theme.inkMute)
        }
        .disabled(busy)
        .fixedSize()
    }

    // MARK: Server

    private func load() async {
        guard let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        do {
            data = try await APIClient(baseURL: url).get("/api/admin/models", token: token)
            failed = false
        } catch {
            failed = true
        }
    }

    private func offer(_ id: String, _ on: Bool) async {
        guard let data, let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        var ids = Set(data.models.filter(\.offered).map(\.id))
        if on { ids.insert(id) } else { ids.remove(id) }
        busy = true
        defer { busy = false }
        do {
            self.data = try await APIClient(baseURL: url).put(
                "/api/admin/models/offered", body: OfferedBody(model_ids: ids.sorted()), token: token)
            failed = false
            // The chat's model pill and the domain editor read the member's own list.
            await store?.loadModels()
        } catch {
            failed = true
        }
    }

    private func grant(_ id: String, member: String, _ on: Bool, current: Set<String>) async {
        guard let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        var ids = current
        if on { ids.insert(member) } else { ids.remove(member) }
        busy = true
        defer { busy = false }
        do {
            self.data = try await APIClient(baseURL: url).put(
                "/api/admin/models/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)/members",
                body: MembersBody(member_ids: ids.sorted()), token: token)
            failed = false
            // The admin may have just given themselves a model: their own list moves.
            await store?.loadModels()
        } catch {
            failed = true
        }
    }

    private func setDefault(_ id: String) async {
        guard let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        busy = true
        defer { busy = false }
        do {
            let _: SettingsAnswer = try await APIClient(baseURL: url).patch(
                "/api/admin/settings", body: DefaultBody(default_model: id), token: token)
            await load()
            await store?.loadModels()
        } catch {
            failed = true
        }
    }
}

// MARK: - The household's provider

// Settings → Models, first group, on a hosted household only: the company
// whose AI answers this household, and the two it may move to. The keys are
// the host's, so the household asks (POST /api/admin/provider) and the host
// does it within a minute or so; this reads GET /api/admin/provider until it
// is done. One kind takes the admin's own key instead (ProviderKeySheet): the
// household tries it and moves at once. All are listed alphabetically and
// nothing is said for or against any of them.

private struct AdminProvider: Decodable {
    let current: String?
    let pending: String?
    let can_change: Bool
    let providers: [String]
    /// Those that take the admin's own key; nil from an older server.
    let own_key_providers: [String]?

    func takesOwnKey(_ id: String) -> Bool { own_key_providers?.contains(id) == true }
}

private struct ProviderBody: Encodable { let provider: String }

private struct ProviderGroup: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let accent: Color
    @Binding var data: AdminProvider?
    /// The models changed with the provider: the pane reads them again.
    let changed: () async -> Void

    @Environment(AIConsentStore.self) private var consent: AIConsentStore?
    @State private var asking: String?
    @State private var askingKey: String?
    @State private var problem: String?

    private static func name(_ id: String) -> String { ProviderChoiceView.name(id) }

    var body: some View {
        SetGroup(session.localized("models.provider.kicker")) {
            if let data {
                SetCard {
                    ForEach(Array(ProviderChoiceView.listed(data.providers, data.own_key_providers ?? []).enumerated()), id: \.element) { index, id in
                        if index > 0 { SetDivider() }
                        row(id, data)
                    }
                }
            }
            if data?.pending != nil {
                SetCaption(session.localized("models.provider.pending"))
            } else if let problem {
                Text(problem).font(.scaled(size: 13)).foregroundStyle(.red)
            } else {
                SetCaption(session.localized("models.provider.caption"))
            }
        }
        // A change that was under way when the pane opened is followed too.
        .task { if data?.pending != nil { await follow() } }
        .confirmationDialog(
            session.localized("models.provider.switch_title", Self.name(asking ?? "")),
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            titleVisibility: .visible
        ) {
            if let id = asking {
                Button(session.localized("models.provider.switch_confirm", Self.name(id))) {
                    Task { await change(to: id) }
                }
            }
            Button(session.localized("common.cancel"), role: .cancel) { asking = nil }
        } message: {
            Text(session.localized("models.provider.switch_message", Self.name(asking ?? ""))
                 + (leavingOwnKey ? " " + session.localized("models.provider.key_forgotten") : ""))
        }
        .sheet(isPresented: Binding(get: { askingKey != nil }, set: { if !$0 { askingKey = nil } })) {
            if let id = askingKey {
                ProviderKeySheet(provider: id, accent: accent) { await ownKeyInPlace() }
                    .environment(session)
                    .environment(\.mauriceTheme, theme)
            }
        }
    }

    private var leavingOwnKey: Bool { data.map { d in d.current.map(d.takesOwnKey) ?? false } ?? false }

    private func ownKeyInPlace() async {
        guard let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        if let next: AdminProvider = try? await APIClient(baseURL: url).get("/api/admin/provider", token: token) { data = next }
        await moved()
    }

    /// The models changed, and with them who each member is asked to agree to.
    private func moved() async {
        await changed()
        await consent?.refresh(session)
    }

    private func row(_ id: String, _ data: AdminProvider) -> some View {
        Button {
            guard data.pending == nil else { return }
            problem = nil
            // On the one in place, the same screen replaces the key.
            if data.takesOwnKey(id) { askingKey = id } else if id != data.current { asking = id }
        } label: {
            HStack(spacing: 11) {
                ProviderBadge(provider: id, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.name(id)).font(.scaled(size: 13.5)).foregroundStyle(theme.ink)
                    Text(session.localized(data.takesOwnKey(id) && data.current == id ? "models.provider.key_saved" : "signup.provider.\(id)"))
                        .font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if data.pending == id {
                    ProgressView().controlSize(.small)
                } else if data.current == id {
                    Image(systemName: "checkmark").font(.scaled(size: 13, weight: .semibold))
                        .foregroundStyle(accent.legible(onDark: theme.isDark))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(data.pending != nil)
    }

    private func change(to id: String) async {
        guard let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        asking = nil
        do {
            data = try await APIClient(baseURL: url).post("/api/admin/provider", body: ProviderBody(provider: id), token: token)
            if data?.pending == nil, data?.current == id { await moved() } else { await follow() }
        } catch APIError.server(let code, _) {
            problem = session.localized(
                code == 429 ? "models.provider.too_many" : code == 503 ? "models.provider.unavailable" : "models.provider.error")
        } catch {
            problem = session.localized("models.provider.error")
        }
    }

    /// Read the provider every two seconds until the host is done, then say
    /// whether the household moved.
    private func follow() async {
        guard let url = session.serverURL, let token = session.tokenForActiveUser,
              let wanted = data?.pending else { return }
        while data?.pending != nil, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            if let next: AdminProvider = try? await APIClient(baseURL: url).get("/api/admin/provider", token: token) {
                data = next
            }
        }
        if data?.current == wanted { await moved() } else if !Task.isCancelled {
            problem = session.localized("models.provider.error")
        }
    }
}
