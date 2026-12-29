import SwiftUI

// A word of explanation the first time something shows: a small bubble
// attached to it, once per member and per device, then never again. Asked for
// by the first people to use the app with Carnet inside it (December 2026):
// nothing said that the row of icons changes section, nor what the pipe with a
// number in a conversation's corner is.

enum FirstUseTip: String {
    /// The row of sections, under the list of conversations.
    case sections
    /// The books and their count, in a conversation's header (a pipe, Carnet's
    /// old icon, until 29 December 2026).
    case pipe
    /// The send button, the first time in a room shared by several people.
    case room

    private func key(_ member: String) -> String { "tips.seen.\(rawValue).\(member)" }

    func seen(by member: String) -> Bool { UserDefaults.standard.bool(forKey: key(member)) }
    func markSeen(by member: String) { UserDefaults.standard.set(true, forKey: key(member)) }
}

private struct FirstUseTipModifier: ViewModifier {
    @Environment(SessionStore.self) private var session
    @Environment(AIConsentStore.self) private var consent
    let tip: FirstUseTip
    /// What the tip is about is on screen, and nothing is in its way.
    let isActive: Bool
    @State private var shown = false

    private var covered: Bool { consent.showsProviderChoice || consent.showsQuestion }

    func body(content: Content) -> some View {
        content
            .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(session.localized("tips.\(tip.rawValue).title"))
                        .font(.scaled(size: 15, weight: .semibold))
                    Text(session.localized("tips.\(tip.rawValue).body"))
                        .font(.scaled(size: 14))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer(minLength: 0)
                        Button(session.localized("tips.got_it")) { shown = false }
                            .font(.scaled(size: 14, weight: .semibold))
                    }
                    .padding(.top, 2)
                }
                .padding(16)
                .frame(width: 290, alignment: .leading)
                .presentationCompactAdaptation(.popover)
                .presentationBackground { TipGlow() }
            }
            // Not over the choice of a provider nor the question about the
            // AI, which cover the screen and whose buttons the bubble would
            // hide: once they have left.
            .task(id: isActive && !covered) {
                guard isActive, !covered, let member = session.activeUserId, !tip.seen(by: member) else { return }
                // Let the screen settle (a loader, a sheet leaving) first.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, !tip.seen(by: member) else { return }
                // Said once, whether it is read to the end or not.
                tip.markSeen(by: member)
                shown = true
            }
    }
}

extension View {
    /// Attach a first-use tip to this view (FirstUseTip): shown once per
    /// member on this device, the first time `isActive` holds.
    func firstUseTip(_ tip: FirstUseTip, isActive: Bool) -> some View {
        modifier(FirstUseTipModifier(tip: tip, isActive: isActive))
    }
}

/// The ground of a first-use tip: a pale blue, a shade lighter at the top,
/// whose brightness rises and falls slowly, like a breath — enough to say
/// "this is a word from the app", not enough to pull the eye from what it
/// points at. Nothing moves across it. Still under Reduce Motion.
struct TipGlow: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    private var top: Color {
        scheme == .dark ? Color(red: 0.16, green: 0.26, blue: 0.42) : Color(red: 0.89, green: 0.94, blue: 1.0)
    }
    private var bottom: Color {
        scheme == .dark ? Color(red: 0.12, green: 0.20, blue: 0.34) : Color(red: 0.82, green: 0.89, blue: 0.98)
    }
    /// How much lighter the ground is at the top of the breath.
    private var lift: Double { scheme == .dark ? 0.07 : 0.38 }

    var body: some View {
        LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
            .overlay(Color.white.opacity(bright ? lift : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { bright = true }
            }
    }
}
