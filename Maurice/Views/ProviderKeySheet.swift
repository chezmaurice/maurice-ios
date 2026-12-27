import SwiftUI

// The one more screen a provider asks for when the household's host has no key
// for it: the admin pastes their own (POST /api/admin/provider, { provider,
// key }). The server tries it before keeping it. The key goes to the
// household and nowhere else: never stored on this device, never read back.
// Opened from Settings → Models and from the first choice (ProviderChoiceView).

struct ProviderKeySheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let provider: String
    let accent: Color
    /// Called once the household thinks with this provider, on this key.
    let onDone: () async -> Void

    private struct Body_: Encodable { let provider: String; let key: String }
    private struct Answer: Decodable { let current: String? }

    @State private var key = ""
    @State private var busy = false
    @State private var problem: String?

    private var name: String { ProviderChoiceView.name(provider) }
    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ProviderBadge(provider: provider, size: 34)
                    Text(name)
                        .font(.scaled(size: 19, weight: .semibold))
                        .foregroundStyle(theme.ink)
                }
                Text(session.localized("providerkey.intro"))
                    .font(.scaled(size: 15)).foregroundStyle(theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                SecureField(session.localized("providerkey.field"), text: $key)
                    .textFieldStyle(.plain)
                    .font(.scaled(size: 15))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
                    .disabled(busy)
                    .onSubmit { Task { await save() } }
                if let problem {
                    Text(problem).font(.scaled(size: 13)).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(session.localized("providerkey.uses"))
                    .font(.scaled(size: 12.5)).foregroundStyle(theme.inkMute)
                    .fixedSize(horizontal: false, vertical: true)
                Text(session.localized("providerkey.kept"))
                    .font(.scaled(size: 12.5)).foregroundStyle(theme.inkMute)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(session.localized("common.cancel")) { dismiss() }
                        .glassBorderedButton()
                        .disabled(busy)
                    Spacer()
                    Button { Task { await save() } } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(session.localized(busy ? "providerkey.checking" : "providerkey.save"))
                        }
                    }
                    .glassProminentButton()
                    .tint(accent)
                    .disabled(busy || trimmed.isEmpty)
                }
            }
            .padding(24)
        }
        .frame(minWidth: 320, idealWidth: 440)
        #if os(macOS)
        .frame(minHeight: 400)
        #endif
        .background(theme.bg)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(busy)
    }

    private func save() async {
        guard !busy, !trimmed.isEmpty, let url = session.serverURL, let token = session.tokenForActiveUser else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let answer: Answer = try await APIClient(baseURL: url).post(
                "/api/admin/provider", body: Body_(provider: provider, key: trimmed), token: token)
            guard answer.current == provider else { problem = session.localized("models.provider.error"); return }
            key = ""
            await onDone()
            dismiss()
        } catch APIError.server(let code, _) {
            problem = session.localized(
                code == 422 || code == 400 ? "providerkey.refused" : code == 502 ? "providerkey.unchecked" : "models.provider.error")
        } catch {
            problem = session.localized("models.provider.error")
        }
    }
}
