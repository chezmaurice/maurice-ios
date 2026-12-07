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

        var symbol: String {
            switch self {
            case .chat: return "bubble.left.and.bubble.right.fill"
            case .carnet: return "books.vertical.fill"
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

#if os(iOS)
/// The root of the signed-in app: both sections stay alive, one is shown.
/// Carnet is built on the first visit. Everything before a member is signed
/// in (pairing, the member picker) is ContentView's, as before.
struct SectionShell: View {
    @Environment(SessionStore.self) private var session
    @Environment(ChatService.self) private var chat
    @State private var sections = AppSections.shared
    @State private var carnetBuilt = false

    private var showsCarnet: Bool { sections.current == .carnet && session.hasActiveSession }

    var body: some View {
        ZStack {
            ContentView()
                .opacity(showsCarnet ? 0 : 1)
                .allowsHitTesting(!showsCarnet)
                .accessibilityHidden(showsCarnet)
            if carnetBuilt, session.hasActiveSession {
                CarnetSection { SectionBar() }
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
/// while the keyboard is up.
struct SectionBar: View {
    @Environment(SessionStore.self) private var session
    @State private var sections = AppSections.shared
    @State private var keyboardUp = false

    var body: some View {
        Group {
            if !keyboardUp {
                HStack(spacing: 28) {
                    ForEach(AppSections.Section.allCases) { section in
                        let on = sections.current == section
                        Button { sections.current = section } label: {
                            Image(systemName: section.symbol)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(on ? Color.primary : Color.secondary.opacity(0.7))
                                .frame(width: 64, height: 40)
                                .background(Capsule().fill(Color.primary.opacity(on ? 0.07 : 0)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(session.localized(section.labelKey))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .padding(.bottom, 2)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
}
#endif
