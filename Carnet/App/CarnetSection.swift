import SwiftUI

/// Carnet inside the Maurice app (7 December 2026): what was the Carnet app's
/// root, as one section of Maurice's. The module keeps its own session, API
/// client and theme for now; it follows the member signed in to Maurice
/// through the pairings both already share (SharedPairings), so there is no
/// pairing or sign-in of its own here: the host shows this section only to a
/// signed-in member.
///
/// Push is the host's: Carnet's own registration (CarnetNotifications) is not
/// wired, or the device token would be uploaded a second time under a topic
/// that is not this app's.
/// Carnet's own record of who is signed in, kept alive by the host from
/// launch and not from the first visit of the section: it is what follows the
/// member the host shows (the token the share sheet falls back on, the queue
/// of captures) and what clears a member's cached entries when they sign out.
@MainActor public final class CarnetPresence {
    let session = CarnetSession()
    public init() {}
}

public struct CarnetSection: View {
    @State private var session: CarnetSession
    @State private var syncService = SyncService()
    @State private var aiConsent = AIConsentStore()
    private let bar: AnyView
    private let host: CarnetHostActions

    /// `bar`: the host's section switcher, drawn at the foot of the list of
    /// entries (not on the screens pushed over it). `proposals`: how many
    /// domain proposals the member has not seen, shown on the way to
    /// `onOpenDomains`, the host's list of domains. `onOpenSettings`: the
    /// host's Settings, which are this section's too.
    public init<Bar: View>(presence: CarnetPresence,
                           proposals: Int = 0,
                           onOpenDomains: @escaping () -> Void = {},
                           onOpenSettings: @escaping () -> Void = {},
                           @ViewBuilder bar: () -> Bar) {
        self._session = State(initialValue: presence.session)
        self.bar = AnyView(bar())
        self.host = CarnetHostActions(proposals: proposals, openDomains: onOpenDomains, openSettings: onOpenSettings)
    }

    public var body: some View {
        Group {
            if session.isPaired, session.hasActiveSession {
                AppShell()
                    .onAppear { syncService.startMonitoring() }
                    .onChange(of: session.activeMemberId) { Task { await syncService.syncNow() } }
                    .task(id: "\(session.currentHouseholdId ?? "")#\(session.activeMemberId ?? "")") { await aiConsent.refresh() }
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                        Task { await aiConsent.refresh() }
                    }
            } else {
                // The shared pairings have not caught up with the host yet.
                VStack(spacing: 0) {
                    Spacer()
                    ProgressView().tint(CarnetTheme.inkMute)
                    Spacer()
                    bar
                }
                .frame(maxWidth: .infinity)
                .background(CarnetTheme.bg)
            }
        }
        .environment(\.locale, AppLanguage.locale)
        .id(session.language)
        .environment(session)
        .environment(syncService)
        .environment(CarnetHost.router)
        .environment(aiConsent)
        .environment(\.carnetSectionBar, bar)
        .environment(\.carnetHost, host)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await SessionClosures.shared.flush() }
        }
    }
}

/// What the host app and this module say to each other.
public enum CarnetHost {
    /// A `maurice://…` link followed from Carnet (a conversation to open):
    /// the host handles it in place, no other app is involved.
    public static var openInMaurice: ((URL) -> Void)?

    static let router = CarnetRouter()

    /// Open an entry of the garden, as the list names it
    /// (`<collection>/<locale>/<slug>`): what `carnet://entry/…` did between
    /// the two apps. The host brings the section forward itself.
    public static func openEntry(_ ref: String) {
        router.openEntryId = ref
    }

    /// The list may have changed elsewhere (a push about an entry).
    public static func entriesChanged() {
        router.shelfStale += 1
    }
}

/// What the list of entries asks of the host app (CarnetSection).
struct CarnetHostActions {
    var proposals = 0
    var openDomains: () -> Void = {}
    var openSettings: () -> Void = {}
}

private struct CarnetHostKey: EnvironmentKey {
    static let defaultValue = CarnetHostActions()
}

extension EnvironmentValues {
    var carnetHost: CarnetHostActions {
        get { self[CarnetHostKey.self] }
        set { self[CarnetHostKey.self] = newValue }
    }
}

private struct CarnetSectionBarKey: EnvironmentKey {
    static let defaultValue: AnyView? = nil
}

extension EnvironmentValues {
    /// The host's section switcher (CarnetSection).
    var carnetSectionBar: AnyView? {
        get { self[CarnetSectionBarKey.self] }
        set { self[CarnetSectionBarKey.self] = newValue }
    }
}
