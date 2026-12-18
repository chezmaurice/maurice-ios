import SwiftUI
#if os(iOS)
import CarnetKit
#endif

// The app's sections (7 December 2026): Maurice's conversations and Carnet —
// the member's entries, what they read and keep — in one app, behind a row of
// icons at the foot of each section's home screen. Carnet was an app of its
// own until then; other areas of life are meant to take a place in this row.
// iPhone and iPad only: the Carnet module is not built for the Mac yet.

/// Which section is on screen. One per app: links and notifications set it
/// from outside the view tree.
@MainActor @Observable
final class AppSections {
    static let shared = AppSections()

    enum Section: String, CaseIterable, Identifiable {
        case chat, carnet
        var id: String { rawValue }

        /// An SF Symbol, or nil for a section with a mark of its own.
        var symbol: String? {
            switch self {
            case .chat: return "bubble.left.and.bubble.right.fill"
            case .carnet: return nil
            }
        }

        /// A template image of the app's assets: Carnet's pipe, cut from
        /// the icon the Carnet app had.
        var mark: String? {
            switch self {
            case .chat: return nil
            case .carnet: return "CarnetPipe"
            }
        }

        var labelKey: String {
            switch self {
            case .chat: return "sections.chat"
            case .carnet: return "sections.carnet"
            }
        }
    }

    var current: Section = .chat

    init() {
        #if DEBUG
        // `-sections.start carnet`: launch on a section, for screenshots.
        if let start = UserDefaults.standard.string(forKey: "sections.start"),
           let section = Section(rawValue: start) { current = section }
        #endif
    }

    /// Whether an entry can be opened in the app itself (not on the Mac).
    static var holdsCarnet: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    /// An entry of the garden (`<collection>/<locale>/<slug>`), opened in the
    /// Carnet section: what `carnet://entry/…` did when Carnet was another app.
    func openEntry(_ ref: String) {
        #if os(iOS)
        current = .carnet
        CarnetHost.openEntry(ref)
        #endif
    }
}

extension AppSections {
    /// The list of entries may have changed elsewhere (a push about one).
    func entriesChanged() {
        #if os(iOS)
        CarnetHost.entriesChanged()
        #endif
    }
}

#if os(iOS)
/// The root of the signed-in app: both sections stay alive, one is shown.
/// Carnet is built on the first visit. Everything before a member is signed
/// in (pairing, the member picker) is ContentView's, as before.
struct SectionShell: View {
    @Environment(SessionStore.self) private var session
    @Environment(ChatService.self) private var chat
    @State private var sections = AppSections.shared
    @Environment(DomainsState.self) private var domains
    @Environment(BudgetStore.self) private var budget
    @Environment(StoreStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @State private var carnetBuilt = false
    /// Carnet's record of who is signed in, from launch: it follows this
    /// app's member whether or not the section is ever opened.
    @State private var carnet = CarnetPresence()
    /// Settings, asked for from Carnet: the app's own, the same everywhere.
    @State private var showSettings = false

    private var showsCarnet: Bool { sections.current == .carnet && session.hasActiveSession }

    var body: some View {
        ZStack {
            ContentView()
                .opacity(showsCarnet ? 0 : 1)
                .allowsHitTesting(!showsCarnet)
                .accessibilityHidden(showsCarnet)
            if carnetBuilt, session.hasActiveSession {
                CarnetSection(presence: carnet,
                              proposals: chat.proposalsUnseen,
                              onOpenDomains: { domains.openList() },
                              onOpenSettings: { showSettings = true }) { SectionBar() }
                    .opacity(showsCarnet ? 1 : 0)
                    .allowsHitTesting(showsCarnet)
                    .accessibilityHidden(!showsCarnet)
            }
        }
        .onAppear {
            if sections.current == .carnet { carnetBuilt = true }
            // A conversation opened from an entry: Maurice's section comes
            // forward and opens it, the way a tapped notification does.
            CarnetHost.openInMaurice = { url in
                guard url.scheme == "maurice", url.host == "conversations",
                      let id = url.pathComponents.last, id != "/" else { return }
                AppSections.shared.current = .chat
                NotificationManager.shared.open(id, household: nil)
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environment(session)
                .environment(budget)
                .environment(store)
                .environment(\.mauriceTheme, MauriceTheme.named(session.palette, colorScheme: colorScheme))
        }
        .onChange(of: sections.current) { _, now in
            if now == .carnet { carnetBuilt = true }
        }
        // Signed out, or another member: back to Maurice, whose root shows
        // the member picker.
        .onChange(of: session.hasActiveSession) { _, signedIn in
            if !signedIn { sections.current = .chat }
        }
        // A conversation opened from outside (a notification, a link, a
        // shared page) is Maurice's.
        .onChange(of: chat.revealed) { sections.current = .chat }
        .onChange(of: ShareArrivals.shared.token) { sections.current = .chat }
    }
}

/// The row of icons at the foot of a section's home screen. Steps aside
/// while the keyboard is up. On a phone it sinks into the strip the system
/// keeps for the home indicator, which is far taller than the indicator: the
/// row, and whatever sits on it (the composer, Carnet's band of kinds), come
/// down by as much in every section.
struct SectionBar: View {
    @Environment(SessionStore.self) private var session
    @Environment(ChatService.self) private var chat
    @State private var sections = AppSections.shared
    @State private var keyboardUp = false

    /// Not on iPad, where the column already reaches the screen's edge.
    private var sink: CGFloat { Platform.isPad ? 0 : 16 }

    var body: some View {
        Group {
            if !keyboardUp {
                HStack(spacing: 28) {
                    ForEach(AppSections.Section.allCases) { section in
                        let on = sections.current == section
                        Button { sections.current = section } label: {
                            Group {
                                if let mark = section.mark {
                                    Image(mark).resizable().aspectRatio(contentMode: .fit).frame(width: 30)
                                } else {
                                    Image(systemName: section.symbol ?? "circle")
                                        .font(.scaled(size: 19, weight: .semibold))
                                }
                            }
                                .foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.7))
                                .frame(width: 64, height: 40)
                                .background(Capsule().fill(Color.primary.opacity(on ? 0.07 : 0)))
                                .contentShape(Capsule())
                                // Domain proposals not seen yet: they are
                                // read from Carnet's menu.
                                .overlay(alignment: .topTrailing) {
                                    if section == .carnet, chat.proposalsUnseen > 0 {
                                        Circle().fill(session.activeDeviceUser?.color ?? .blue)
                                            .frame(width: 8, height: 8).offset(x: -14, y: 6)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(session.localized(section.labelKey))
                        .accessibilityAddTraits(on ? .isSelected : [])
                        // Said once, from Maurice's side: this row changes
                        // section, and the pipe is the carnet.
                        .firstUseTip(.sections, isActive: section == .carnet && sections.current == .chat)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .padding(.bottom, 2 - sink)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
}
#endif
