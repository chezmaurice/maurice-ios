import SwiftUI

// Where Maurice thinks, chosen before the first conversation (the server's
// docs/entry-by-mail.md, "Provider before the first conversation"). A hosted
// household is born without a provider: nothing is chosen for it. Its owner
// picks one among those offered — listed alike, alphabetically, none ahead —
// and each member then answers the usual question about the one in place.
// Anyone else is told the owner has not chosen yet.

struct ProviderChoiceView: View {
    @Environment(SessionStore.self) private var session
    @Environment(AIConsentStore.self) private var consent
    @Environment(\.mauriceTheme) private var theme

    private struct State_: Decodable {
        let current: String?
        let pending: String?
    }
    private struct Body_: Encodable { let provider: String }

    @State private var picked: String?
    @State private var busy = false
    @State private var askingKey = false
    @State private var problem: String?

    private var accent: Color { session.activeDeviceUser?.color ?? .blue }
    private var owner: Bool { session.activeDeviceUser?.role == "admin" }

    static func name(_ id: String) -> String {
        switch id {
        case "inference-coop": return "Inference Cooperative"
        case "lyceum": return "Lyceum"
        case "mistral": return "Mistral"
        case "scaleway": return "Scaleway"
        default: return id.capitalized
        }
    }

    /// Those the host has a key for and those the owner brings one for, in one
    /// list: alphabetical by name.
    static func listed(_ hosted: [String], _ ownKey: [String]) -> [String] {
        (hosted + ownKey).sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    }

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 10) {
                            BoaterHat(size: 34, color: theme.ink)
                            Text(session.localized("providerchoice.title"))
                                .font(.wordmark(26))
                                .foregroundStyle(theme.ink)
                            Text(session.localized(owner ? "providerchoice.intro" : "providerchoice.member"))
                                .font(.scaled(size: 15))
                                .foregroundStyle(theme.inkSoft)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if owner {
                            VStack(spacing: 10) {
                                ForEach(Self.listed(consent.offered, consent.offeredOwnKey), id: \.self) { id in row(id) }
                            }
                            Text(session.localized("providerchoice.note"))
                                .font(.scaled(size: 12.5)).foregroundStyle(theme.inkMute)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let problem {
                            Text(problem).font(.scaled(size: 13)).foregroundStyle(.red)
                        }
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 32)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
                }
                actions
            }
        }
        .sheet(isPresented: $askingKey) {
            if let picked {
                ProviderKeySheet(provider: picked, accent: accent) { await consent.refresh(session) }
                    .environment(session)
                    .environment(\.mauriceTheme, theme)
            }
        }
    }

    private func row(_ id: String) -> some View {
        Button { if !busy { picked = id; problem = nil } } label: {
            HStack(spacing: 12) {
                ProviderBadge(provider: id, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.name(id)).font(.scaled(size: 15, weight: .medium)).foregroundStyle(theme.ink)
                    Text(session.localized("signup.provider.\(id)"))
                        .font(.scaled(size: 12.5)).foregroundStyle(theme.inkMute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: picked == id ? "largecircle.fill.circle" : "circle")
                    .font(.scaled(size: 18))
                    .foregroundStyle(picked == id ? accent.legible(onDark: theme.isDark) : theme.inkMute)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(picked == id ? accent.legible(onDark: theme.isDark) : theme.rule, lineWidth: picked == id ? 1.5 : 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if owner {
                Button {
                    if let picked, consent.offeredOwnKey.contains(picked) { askingKey = true } else { Task { await choose() } }
                } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().controlSize(.small) }
                        Text(busy ? session.localized("providerchoice.pending")
                             : picked.map { session.localized("providerchoice.choose", Self.name($0)) } ?? session.localized("providerchoice.choose_none"))
                            .font(.scaled(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: 400)
                    .padding(.vertical, 10)
                }
                .glassProminentButton()
                .tint(accent)
                .disabled(busy || picked == nil)
            } else {
                Button { Task { busy = true; await consent.refresh(session); busy = false } } label: {
                    Text(session.localized("providerchoice.again"))
                        .font(.scaled(size: 15, weight: .semibold))
                        .frame(maxWidth: 400)
                        .padding(.vertical, 10)
                }
                .glassProminentButton()
                .tint(accent)
                .disabled(busy)
            }
            // Looking around first is allowed: the composer says what is missing.
            Button { consent.providerPostponed = true } label: {
                Text(session.localized("providerchoice.later"))
                    .font(.scaled(size: 15, weight: .medium))
                    .frame(maxWidth: 400)
                    .padding(.vertical, 10)
            }
            .glassBorderedButton()
            .disabled(busy)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(theme.bg)
    }

    /// Ask the host for the provider, then read until it is in place: a
    /// minute or so. The usual question about it comes next by itself.
    private func choose() async {
        guard let id = picked, let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        busy = true
        problem = nil
        defer { busy = false }
        let api = APIClient(baseURL: url)
        do {
            var state: State_ = try await api.post("/api/admin/provider", body: Body_(provider: id), token: token)
            var waited = 0
            while state.pending != nil, waited < 90, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                waited += 1
                if let next: State_ = try? await api.get("/api/admin/provider", token: token) { state = next }
            }
            guard state.current == id else { problem = session.localized("models.provider.error"); return }
            await consent.refresh(session)
        } catch APIError.server(let code, _) {
            problem = session.localized(
                code == 429 ? "models.provider.too_many" : code == 503 ? "models.provider.unavailable" : "models.provider.error")
        } catch {
            problem = session.localized("models.provider.error")
        }
    }
}

/// Over the composer while no provider is chosen and the question was put off.
struct ProviderToChooseBanner: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let accent: Color
    let onChoose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.scaled(size: 14))
                .foregroundStyle(theme.inkSoft)
            VStack(alignment: .leading, spacing: 6) {
                Text(session.localized(session.activeDeviceUser?.role == "admin" ? "providerchoice.banner" : "providerchoice.banner_member"))
                    .font(.scaled(size: 13))
                    .foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button(session.localized("providerchoice.banner_open"), action: onChoose)
                    .font(.scaled(size: 13, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(accent.legible(onDark: theme.isDark))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
    }
}
