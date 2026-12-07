import SwiftUI

/// The « before you connect » notice, shown once per server to a member who
/// does not run it: who controls the household, what stays private. Same
/// moment and same words as the Maurice app, in the member's language: the
/// `connect.disclosure.*` keys are its own. « Cancel » forgets the household.
enum ConnectDisclosure {
    private static func key(_ host: String) -> String { "carnet.connect_disclosure.\(host)" }
    static func acknowledged(_ host: String) -> Bool { UserDefaults.standard.bool(forKey: key(host)) }
    static func acknowledge(_ host: String) { UserDefaults.standard.set(true, forKey: key(host)) }

    /// The host the notice is about, when it is still owed for the signed-in member.
    static func owed(by session: CarnetSession) -> String? {
        guard session.hasActiveSession,
              (session.activeMember?.role ?? "") != "admin",
              let url = session.serverURL, let host = URL(string: url)?.host,
              !acknowledged(host) else { return nil }
        return host
    }
}

struct ConnectDisclosureSheet: View {
    let onAccept: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L("connect.disclosure.intro"))
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 10) {
                        bullet(L("connect.disclosure.operator"))
                        bullet(L("connect.disclosure.rooms"))
                        bullet(L("connect.disclosure.private"))
                        bullet(L("connect.disclosure.safety"))
                    }
                    Text(L("connect.disclosure.warning"))
                        .bold()
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: onAccept) {
                    Text(L("connect.disclosure.accept")).frame(maxWidth: .infinity)
                }
                .glassProminentButton()
                .controlSize(.large)
                .tint(CarnetTheme.ink)
                .padding(24)
            }
            .navigationTitle(Text(L("connect.disclosure.title")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel, action: onCancel) { Text(L("connect.disclosure.cancel")) }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(verbatim: "•")
            Text(verbatim: s)
        }
    }
}
