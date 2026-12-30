import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// True when `name` is a real SF Symbol. Guards `Image(systemName:)` against
/// emoji or stray text that can land in the household icon field (e.g. a 🏠 set
/// server-side), which would otherwise log "No symbol named … found".
func isSystemSymbol(_ name: String) -> Bool {
    #if canImport(UIKit)
    return UIImage(systemName: name) != nil
    #elseif canImport(AppKit)
    return NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    #else
    return false
    #endif
}

/// Sidebar: wordmark, conversation list, and two glass buttons floating over
/// the list — the identity chip (→ Settings) and search. Foyer switching lives
/// in Settings now, under the profile.
struct SidebarView: View {
    @Environment(ChatService.self) private var chat
    @Environment(ProjectsStore.self) private var projects
    @Environment(SessionStore.self) private var session
    @Environment(MauriceStore.self) private var maurices
    @Environment(DomainsState.self) private var domains
    @Environment(GardensStore.self) private var gardens
    @Environment(BudgetStore.self) private var budget
    @Environment(\.mauriceTheme) private var theme
    @State private var showSettings = false
    @State private var gardensExpanded = true
    #if os(macOS)
    @State private var refreshing = false
    #endif
    @FocusState private var searchFocused: Bool

    /// Called when a conversation is opened, so the compact (iPhone) layout can
    /// slide from the sidebar to the chat. No-op on iPad/Mac (both columns show).
    var onActivateConversation: () -> Void = {}

    private var accent: Color { session.activeDeviceUser?.color ?? .blue }

    // The wordmark lockup sits smaller on macOS (narrower sidebar) so "Chez
    // Maurice" stays on one line.
    #if os(macOS)
    private let wordmarkType: CGFloat = 16
    private let wordmarkMark: CGFloat = 19
    #else
    private let wordmarkType: CGFloat = 20
    private let wordmarkMark: CGFloat = 22
    #endif

    // Floating-control metrics — the phone gets slightly larger touch targets.
    #if os(macOS)
    private let chipAvatarSize: CGFloat = 22
    private let chipNameSize: CGFloat = 13
    #else
    private let chipAvatarSize: CGFloat = 34
    private let chipNameSize: CGFloat = 15
    #endif

    /// Every conversation, always — the specialist list filter is gone.
    // Content-first: the list is no longer filtered by a pre-selected specialist
    // (that whole apparatus is gone) — every conversation is always shown.
    private var visibleConversations: [ServerConversation] {
        chat.conversations
    }

    private var hasNotes: Bool { gardens.gardens.contains { !$0.notes.isEmpty } }

    /// A query of two characters or more switches the list to search hits.
    private var searching: Bool {
        chat.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    private var searchBinding: Binding<String> {
        Binding(get: { chat.searchQuery }, set: { chat.searchConversations($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header: wordmark only — identity + foyer switching live in the
            // pinned bottom bar, leaving breathing room before New conversation.
            // iPad re-homes it into the toolbar (sidebarToolbar) so the iPadOS 26
            // window controls don't overlap it; iPhone keeps it as the top row.
            if !Platform.isPad {
                HStack(alignment: .center, spacing: 7) {
                    BoaterHat(size: wordmarkMark, color: theme.ink)
                    Text("Chez Maurice")
                        .font(.wordmark(wordmarkType))
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    if budget.isLimited { budgetButton }
                    #if os(macOS)
                    refreshButton
                    #endif
                    domainsButton
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }

            // Gardens, projects and conversations scroll together: a project
            // unfolds on its own. The list runs to the bottom, with a soft fade
            // where titles meet the bottom edge.
            ScrollView {
                // Out of the way of what a search finds.
                if !searching {
                    VStack(alignment: .leading, spacing: 0) {
                        // GARDENS — your garden first, then the shared sets, each
                        // named by its people. Collapsible, like the conversations below.
                        if !gardens.gardens.isEmpty || gardens.loaded {
                            SidebarSectionHead(label: session.localized("gardens.section"), icon: "note.text",
                                               count: hasNotes ? gardens.gardens.count : 0,
                                               expanded: gardensExpanded, first: true,
                                               onToggle: { withAnimation(.easeInOut(duration: 0.18)) { gardensExpanded.toggle() } })
                            if gardensExpanded {
                                if !hasNotes { SidebarExplainer(subject: .notes) }
                                VStack(spacing: 1) {
                                    ForEach(gardens.gardens) { g in
                                        GardenRow(garden: g, active: gardens.openGardenId == g.id, onOpen: {
                                            gardens.openGardenId = g.id
                                            activate()
                                        }, onShow: activate)
                                    }
                                }
                                .padding(.horizontal, 10)
                            }
                        }
                        ProjectsSidebarSection(onOpen: activate)
                        if !gardens.gardens.isEmpty || gardens.loaded || projects.available {
                            SidebarSectionHead(label: session.localized("gardens.conversations"), icon: "bubble.left.and.bubble.right")
                        }
                    }
                }
                LazyVStack(spacing: 2) {
                    if searching {
                        if chat.searchResults.isEmpty {
                            Text(chat.isSearching ? session.localized("sidebar.search_searching")
                                                  : session.localized("sidebar.search_none"))
                                .font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.top, 6)
                        }
                        ForEach(chat.searchResults) { hit in
                            Button {
                                gardens.openGardenId = nil
                                activate()
                                Task { await chat.selectConversation(hit.conversation.id) }
                            } label: {
                                SearchHitRow(
                                    hit: hit,
                                    maurice: maurices.maurice(for: hit.conversation.maurice_id),
                                    isSelected: hit.conversation.id == chat.activeConversationId)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    ForEach(searching ? [] : visibleConversations) { convo in
                        Button {
                            gardens.openGardenId = nil
                            activate()
                            Task { await chat.selectConversation(convo.id) }
                        } label: {
                            ConversationRow(
                                conversation: convo,
                                maurice: maurices.maurice(for: convo.maurice_id),
                                isSelected: convo.id == chat.activeConversationId,
                                isUnread: chat.unread.contains(convo.id)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            ProjectFilingMenu(conversation: convo)
                            Button(role: .destructive) {
                                Task { await chat.deleteConversation(convo.id) }
                            } label: {
                                Label(session.localized("sidebar.delete"), systemImage: "trash")
                            }
                        }
                    }
                    // Infinite scroll: this footer enters the (lazy) viewport only
                    // when the user nears the bottom, paging in the next batch.
                    if chat.hasMoreConversations && !searching {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .onAppear { Task { await chat.loadMoreConversations() } }
                    }
                }
                .padding(.horizontal, 10)
                // A little air between the last row and the floating controls.
                .padding(.bottom, 16)
            }
            #if os(iOS)
            // Pulled down, the list is read again from the household.
            .refreshable { await chat.loadConversations() }
            #endif
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.90),
                        .init(color: .clear, location: 1.0),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            )
            // An inset, not an overlay: the scroll view runs on under the
            // keyboard, so an overlay pinned to its bottom stayed there, the
            // open search field and its close button out of reach.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    floatingControls
                    #if os(iOS)
                    // The app's sections, under the search field.
                    SectionBar().padding(.bottom, Platform.isPad ? 10 : 4)
                    #endif
                }
            }
        }
        .glassSidebarBackground(theme)
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environment(session)
                .environment(budget)
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { sidebarToolbar }
        #endif
        .task(id: session.activeUserId) { await gardens.load() }
        .task(id: "\(session.currentHouseholdId ?? "")/\(session.activeUserId ?? "")") {
            projects.reset()
            await projects.load()
        }
    }

    #if os(iOS)
    /// iPad only: the "Chez Maurice" wordmark re-homed into the sidebar's toolbar
    /// so the iPadOS 26 window controls (which land on the leading column) sit
    /// beside it instead of overlapping it. Emits nothing on iPhone.
    @ToolbarContentBuilder
    private var sidebarToolbar: some ToolbarContent {
        if Platform.isPad {
            ToolbarItem(placement: .topBarLeading) {
                HStack(alignment: .center, spacing: 7) {
                    BoaterHat(size: wordmarkMark, color: theme.ink)
                    Text("Chez Maurice")
                        .font(.wordmark(wordmarkType))
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .plainGlass()
            ToolbarItem(placement: .topBarTrailing) { domainsButton }
                .plainGlass()
        }
    }
    #endif

    // MARK: Floating controls

    /// Three glass controls hovering over the conversation list: the member
    /// (their picture: who is here, and the way to Settings), the search
    /// field, and a new conversation.
    private var floatingControls: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 8) {
                settingsButton
                // iPad has no header row (the wordmark is in the toolbar).
                if Platform.isPad, budget.isLimited { budgetButton }
                searchField
                newConversationButton
            }
        }
        .padding(.horizontal, 10)
        #if os(macOS)
        .padding(.bottom, 10)
        #else
        .padding(.bottom, 8)
        #endif
    }

    #if os(macOS)
    private let searchControlSize: CGFloat = 30
    #else
    private let searchControlSize: CGFloat = 44
    #endif

    private var settingsButton: some View {
        Button { showSettings = true } label: {
            chipAvatar
                .frame(width: searchControlSize, height: searchControlSize)
                .contentShape(Circle())
                // An unread line in the register of interventions (MyDataView).
                .overlay(alignment: .topTrailing) { InterventionDot().offset(x: -2, y: 2) }
        }
        .buttonStyle(.plain)
        .glassControl(theme, in: Circle())
        .help(session.localized("settings.title"))
        .accessibilityLabel(session.localized("settings.title"))
    }

    /// A new conversation with the one Maurice (entering a domain is done
    /// from its page). When the one on screen has not begun, it is the new
    /// conversation already: the button just goes to it.
    private var newConversationButton: some View {
        Button {
            gardens.openGardenId = nil
            activate()
            if !chat.activeConversationIsEmpty {
                Task { await chat.createConversation(mauriceId: nil) }
            }
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.system(size: searchControlSize * 0.4, weight: .semibold))
                .foregroundStyle(theme.bg)
                .frame(width: searchControlSize, height: searchControlSize)
                .background(theme.ink, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(session.localized("sidebar.new_conversation"))
        .accessibilityLabel(session.localized("sidebar.new_conversation"))
    }

    #if os(macOS)
    /// The Mac's pull-to-refresh: the list read again from the household.
    private var refreshButton: some View {
        Button {
            guard !refreshing else { return }
            refreshing = true
            Task {
                await chat.loadConversations()
                refreshing = false
            }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.scaled(size: 11, weight: .medium))
                .foregroundStyle(theme.inkMute)
                .rotationEffect(.degrees(refreshing ? 360 : 0))
                .animation(refreshing ? .linear(duration: 0.7).repeatForever(autoreverses: false) : .default, value: refreshing)
                .frame(width: 24, height: searchControlSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(session.localized("sidebar.refresh"))
        .accessibilityLabel(session.localized("sidebar.refresh"))
    }

    #endif

    #if os(macOS)
    private let domainsGlyph: CGFloat = 13
    #else
    private let domainsGlyph: CGFloat = 16
    #endif

    /// The themes, beside the wordmark: the list, and how they moved.
    private var domainsButton: some View {
        Button { domains.openList() } label: {
            Image(systemName: "rectangle.3.group")
                .font(.scaled(size: domainsGlyph, weight: .medium))
                .foregroundStyle(theme.inkSoft)
                .frame(width: searchControlSize, height: searchControlSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassControl(theme, in: Circle())
        // Proposals made since the list was last opened: this dot is the
        // one sign of them, and it goes when the list is read.
        .overlay(alignment: .topTrailing) {
            if chat.proposalsUnseen > 0 {
                Text("\(chat.proposalsUnseen)")
                    .font(.scaled(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                    .background(accent, in: Capsule())
                    .offset(x: 5, y: -5)
                    .allowsHitTesting(false)
            }
        }
        .help(session.localized("domains.open.help"))
        .accessibilityLabel(session.localized("domains.title"))
        .accessibilityValue(chat.proposalsUnseen > 0 ? String(format: session.localized("proposals.badge"), chat.proposalsUnseen) : "")
    }

    /// Full-text search over the member's rooms, always in view. While a
    /// query is in, the list above shows the hits (title + the passage that
    /// matched) instead of the recency-ordered conversations.
    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.scaled(size: 13, weight: .medium)).foregroundStyle(theme.inkMute)
            TextField(session.localized("sidebar.search_placeholder"), text: searchBinding)
                .textFieldStyle(.plain).font(.scaled(size: 14))
                .focused($searchFocused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #endif
                #if os(macOS)
                .onExitCommand { closeSearch() }
                #endif
            #if os(iOS)
            if searchFocused && chat.searchQuery.isEmpty {
                HideKeyboardButton(focus: $searchFocused, color: theme.inkMute,
                                   label: session.localized("chat.hide_keyboard"),
                                   height: searchControlSize)
            }
            #endif
            // The whole height of the bar, not the 28-point glyph: a thumb
            // aiming at the cross landed on the row above and opened it.
            if !chat.searchQuery.isEmpty {
                Button { closeSearch() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.scaled(size: 15)).foregroundStyle(theme.inkMute)
                        .frame(width: 40, height: searchControlSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.localized("sidebar.search_clear"))
            }
        }
        .padding(.leading, 12).padding(.trailing, chat.searchQuery.isEmpty ? 12 : 2)
        .frame(height: searchControlSize)
        .frame(maxWidth: .infinity)
        .glassControl(theme, in: Capsule())
    }

    /// Opens what a sidebar row points at. The search field gives up the
    /// keyboard first, or it stayed raised over the conversation.
    private func activate() {
        searchFocused = false
        onActivateConversation()
    }

    private func closeSearch() {
        chat.clearSearch()
        searchFocused = false
    }

    /// What is left of the household's budget, shown only when it holds one.
    /// A tap opens Settings → Budget.
    private var budgetButton: some View {
        Button { budget.openSettings() } label: {
            BudgetRing(left: budget.left, accent: accent, size: searchControlSize * 0.5)
                .frame(width: searchControlSize, height: searchControlSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassControl(theme, in: Circle())
        .help(session.localized("budget.title"))
        .accessibilityLabel(budgetAccessibilityLabel)
    }

    private var budgetAccessibilityLabel: String {
        guard let left = budget.left else { return session.localized("budget.value.unlimited") }
        return session.localized("budget.value.left", Int((left * 100).rounded()))
    }

    private var chipAvatar: some View {
        UserAvatar(avatarURL: session.activeDeviceUser?.avatarURL,
                   serverURL: session.serverURL,
                   initial: session.activeDeviceUser?.initial ?? "?",
                   color: session.activeDeviceUser?.color ?? .gray,
                   size: chipAvatarSize)
    }

}

// MARK: - Conversation Row

/// Imported-conversation `origin` → ProviderBadge logo key (logo-<key> in Assets).
/// nil for native conversations (no badge).
private func importBadgeProvider(_ origin: String?) -> String? {
    switch origin {
    case "anthropic": return "claude"   // logo-claude
    case "chatgpt":   return "openai"   // logo-openai
    default:          return nil
    }
}

/// A search hit: the conversation's title, and under it the passage that
/// matched with the matched words set in the accent colour.
private struct SearchHitRow: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let hit: ConversationSearchHit
    let maurice: Maurice
    let isSelected: Bool

    /// The server marks matches as ⟦word⟧; render them in the accent, the
    /// rest muted. One AttributedString, so the line wraps as ordinary text.
    private func styledSnippet(accent: Color) -> AttributedString {
        var out = AttributedString()
        var rest = Substring(hit.snippet)
        while let open = rest.range(of: "⟦") {
            var plain = AttributedString(String(rest[rest.startIndex..<open.lowerBound]))
            plain.foregroundColor = theme.inkSoft
            out += plain
            rest = rest[open.upperBound...]
            guard let close = rest.range(of: "⟧") else { break }
            var hot = AttributedString(String(rest[rest.startIndex..<close.lowerBound]))
            hot.foregroundColor = accent
            hot.font = .scaled(size: 12, weight: .semibold)
            out += hot
            rest = rest[close.upperBound...]
        }
        var tail = AttributedString(String(rest))
        tail.foregroundColor = theme.inkSoft
        out += tail
        return out
    }

    var body: some View {
        let accentColor = session.activeDeviceUser?.color ?? .blue
        HStack(alignment: .top, spacing: 11) {
            if !maurice.isEveryday {
                DomainMark(maurice: maurice, size: 30, radius: 9)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(hit.conversation.title ?? session.localized("chat.new_conversation"))
                        .font(.scaled(size: 15)).foregroundStyle(theme.ink).lineLimit(1)
                    if hit.hits > 1 {
                        Text("\(hit.hits)")
                            .font(.scaled(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.inkMute)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(theme.surfaceAlt, in: Capsule())
                    }
                }
                Text(styledSnippet(accent: accentColor.legible(onDark: theme.isDark)))
                    .font(.scaled(size: 12)).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(isSelected ? accentColor.opacity(0.12) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }
}

private struct ConversationRow: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let conversation: ServerConversation
    let maurice: Maurice
    let isSelected: Bool
    var isUnread: Bool = false

    private var participants: [ServerParticipant] { conversation.participants ?? [] }
    /// Avatars only appear when more than one human shares the thread.
    private var multi: Bool { participants.count > 1 }

    var body: some View {
        let accentColor = session.activeDeviceUser?.color ?? .blue

        HStack(spacing: 11) {
            // The mark says the conversation is bound to a domain or a reading
            // companion; the everyday one shows nothing
            // (ragged-left). It's a flex-shrink:0 sibling — it must not change
            // the row height, which stays uniform via minHeight below.
            if !maurice.isEveryday {
                DomainMark(maurice: maurice, size: 30, radius: 9)
            } else if let badge = importBadgeProvider(conversation.origin) {
                // Imported chat — badge it with the source provider's mark (Claude /
                // OpenAI), like a specialist hat but 25% closer to the title.
                ProviderBadge(provider: badge, size: 30)
                    .padding(.trailing, -2.75)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(conversation.title ?? session.localized("chat.new_conversation"))
                    .font(.scaled(size: 17))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                // A conversation Maurice opened on his own is told apart by
                // its first author, not by a colour: one quiet caption.
                if conversation.openedByMaurice {
                    Text(session.localized("sidebar.opened_by_maurice"))
                        .font(.scaled(size: 12))
                        .foregroundStyle(theme.inkMute)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if multi {
                AvatarStack(participants: participants, serverBase: session.serverURL,
                            size: 24, ring: theme.surfaceAlt, max: 4)
            }
            if conversation.muted == true {
                Image(systemName: "bell.slash").font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                    .accessibilityLabel(session.localized("chat.details.mute"))
            }
            if isUnread {
                Circle().fill(accentColor).frame(width: 7, height: 7)
            }
        }
        // Uniform height regardless of badge/avatars: no vertical padding (the
        // badge at 30 and the text both center within the 40pt min height).
        .frame(minHeight: TypeScale.scaled(40))
        .padding(.horizontal, 10)
        // Borderless: only the open row gets a subtle tint + a palette tick.
        .background(isSelected ? accentColor.opacity(0.12) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 2)
                    .fill(accentColor)
                    .frame(width: 2)
                    .padding(.vertical, 9)
                    .offset(x: -1)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Foyer (household) identity
// Each foyer owns a colour + icon, used by its badge wherever a foyer is named
// (the household section of Settings, which is where switching now lives). The
// app doesn't persist those yet, so they're derived deterministically from the
// foyer id (stable across launches).

private let foyerPalette = ["#a6452e", "#3d6b4f", "#2c5aa0", "#7a4f6e",
                            "#2f6f6a", "#9c6b4a", "#b97a1e", "#44504f"]
private let foyerIcons = ["house", "heart", "building.2", "leaf",
                          "mountain.2", "books.vertical", "sun.max", "sailboat"]

extension Household {
    /// Stable seed from the foyer id (char-sum, like the design's seeding).
    private var foyerSeed: Int { id.unicodeScalars.reduce(0) { $0 + Int($1.value) } }
    /// The foyer's own hue — the server's value (/api/health), else derived.
    var foyerColor: Color {
        if let c = color, !c.isEmpty { return Color(hex: c) }
        return Color(hex: foyerPalette[foyerSeed % foyerPalette.count])
    }
    /// The foyer's icon (SF Symbol name) — the server's value, else derived.
    var foyerIcon: String {
        if let i = icon, !i.isEmpty, isSystemSymbol(i) { return i }
        return foyerIcons[foyerSeed % foyerIcons.count]
    }
}

/// Coloured rounded tile with the foyer's icon — the foyer's "face".
struct FoyerBadge: View {
    let household: Household
    var size: CGFloat = 38
    var radius: CGFloat? = nil
    var ring: Color? = nil

    var body: some View {
        let r = radius ?? size * 0.3
        RoundedRectangle(cornerRadius: r, style: .continuous)
            .fill(household.foyerColor)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: household.foyerIcon)
                    .font(.system(size: size * 0.46))
                    .foregroundStyle(.white)
            )
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous)
                .strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
            .overlay {
                if let ring {
                    RoundedRectangle(cornerRadius: r + 2, style: .continuous)
                        .strokeBorder(ring, lineWidth: 2)
                        .padding(-2)
                }
            }
    }
}

// MARK: - Shared gardens
// "Shared Gardens — Sidebar" (Claude Design handoff): sharing is per-NOTE, and
// a shared garden is simply the derived set of notes you share with the same
// people — named by the people, never by an invented title. The GARDENS
// section lists YOUR garden first (leaf), then the shared sets. Every garden
// row and every note row carries the SAME two affordances: a boxed ↗ that
// browses it on the web (the garden IS a website — strolling happens in the
// browser) and › which manages it in-app (garden tool / note access).

struct ServerGardenMember: Decodable, Identifiable {
    let member_id: String
    let username: String?
    let display_name: String
    let avatar_color: String
    let avatar_url: String?
    var id: String { member_id }
    var participant: ServerParticipant {
        ServerParticipant(member_id: member_id, role: "member", username: username,
                          display_name: display_name, avatar_color: avatar_color,
                          avatar_url: avatar_url)
    }
}

struct ServerGardenNote: Decodable, Identifiable {
    let owner_id: String
    let owner_username: String
    let slug: String
    let locale: String
    let title: String
    let updated_at: String?
    let web_path: String
    /// note | fiche | card. A garden is all three: the notes, the fiches where
    /// reading accumulates, and the cards those may become.
    let kind: String?
    /// The resource collection for a fiche or a card; nil for a note.
    let collection: String?
    /// Written by Maurice at a domain's adoption and not reviewed yet — the
    /// server sends `true` for those and nothing otherwise (P2-C).
    let unreviewed: Bool?
    var isUnreviewed: Bool { unreviewed == true }

    /// Kind is part of the identity, not decoration: a note and a card can hold
    /// the same slug, and a duplicate id makes SwiftUI drop rows from the list.
    var id: String { "\(owner_id)/\(kind ?? "note")/\(slug)" }

    /// Fiches and cards are the owner's own; only notes can be shared today, so
    /// only they open the access sheet.
    var isNote: Bool { (kind ?? "note") == "note" }
}

struct ServerGarden: Decodable, Identifiable {
    let id: String
    let mine: Bool
    let members: [ServerGardenMember]
    let web_theme: String
    let web_path: String
    let notes: [ServerGardenNote]
    /// What its page lists: the notes, and the door to the ones drawn from the
    /// mail. Articles, books and people are Carnet's.
    var entries: [ServerGardenNote] { notes.filter { $0.isNote || $0.collection == "mail" } }
}

private struct GardensResponse: Decodable { let gardens: [ServerGarden]; let can_write: Bool?; let trash: Int?; let beside: Bool? }
private struct NewNoteRequest: Encodable { let title: String; let text: String; let with: [String]; let can_write: Bool }
private struct ShareRequest: Encodable { let member_id: String; let can_write: Bool }
private struct NoteSaveRequest: Encodable { let title: String; let text: String; let base: String }
private struct NewNoteResponse: Decodable { struct Note: Decodable { let id: String }; let note: Note }
private struct GardenOk: Decodable { let ok: Bool }
private struct GardenTokenRequest: Encodable { let rotate: Bool }

struct NoteAccessMember: Decodable, Identifiable {
    let member_id: String
    let username: String?
    let display_name: String
    let avatar_color: String
    let avatar_url: String?
    let tends: Bool
    /// Absent from a server that knows only reading.
    let can_write: Bool?
    let is_owner: Bool
    let is_self: Bool
    var id: String { member_id }
}

struct NoteAccessResponse: Decodable {
    let owner_id: String
    let slug: String
    let title: String
    let members: [NoteAccessMember]
}

@Observable @MainActor
final class GardensStore {
    private let session: SessionStore
    var gardens: [ServerGarden] = []
    var loaded = false
    /// The server takes a note written by hand (older ones do not).
    var canWrite = false
    /// A conversation can be about a note (older servers: it fills the pane).
    var besideChat = false
    /// Shows a note beside the conversation, and hears that one was deleted
    /// (ContentView: the conversation is ChatService's).
    @ObservationIgnored var onBeside: ((ServerGardenNote) -> Void)?
    @ObservationIgnored var onDeleted: ((ServerGardenNote) -> Void)?
    /// The set a new note is being written in; its sheet is up while set.
    var writingIn: ServerGarden?
    /// Which garden's tool page fills the main pane (nil → the chat).
    var openGardenId: String? = nil {
        // Whatever goes elsewhere leaves the note too.
        didSet { if openNote != nil { openNote = nil } }
    }
    /// The note that fills the main pane, over its set's page when it was
    /// opened from there.
    var openNote: ServerGardenNote?
    /// Changes begun and not saved, by note.
    var drafts: [String: NoteDraft] = [:]
    /// The note whose deletion is being asked about, and a deletion refused.
    var deleting: ServerGardenNote?
    var deleteFailed = false
    /// How many deleted notes wait to be brought back; nil with a server that
    /// deletes for good.
    private(set) var trash: Int?
    /// Counts the times the open note went and a phone returns to the column.
    private(set) var backToColumn = 0

    init(session: SessionStore) { self.session = session }

    func garden(_ id: String) -> ServerGarden? { gardens.first { $0.id == id } }

    private var api: APIClient? { session.serverURL.map { APIClient(baseURL: $0) } }

    /// Whose notes these are. On a device several people use, the next one
    /// finds neither the page the other left open nor what they were typing.
    private var holder: String?

    func load() async {
        if let me = session.activeUserId, me != holder {
            if holder != nil { gardens = []; drafts = [:]; trash = nil; openGardenId = nil }
            holder = me
        }
        guard let api, let t = session.tokenForActiveUser else { return }
        if let resp: GardensResponse = try? await api.get("/api/v1/gardens", token: t) {
            gardens = resp.gardens
            canWrite = resp.can_write == true
            besideChat = resp.beside == true
            trash = resp.trash
            loaded = true
        }
    }

    /// The garden's display theme. The personal garden keeps following the
    /// member's existing web-theme preference (Settings stays in agreement).
    func themeId(of g: ServerGarden) -> String {
        g.mine ? session.webTheme : g.web_theme
    }

    func setTheme(_ themeId: String, for g: ServerGarden) async {
        if g.mine {
            session.webTheme = themeId
            await session.savePreferences()
        }
        guard let api, let t = session.tokenForActiveUser else { return }
        let _: GardenOk? = try? await api.patch(
            "/api/v1/gardens/\(g.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? g.id)",
            body: ["web_theme": themeId], token: t)
        await load()
    }

    func noteAccess(_ n: ServerGardenNote) async -> NoteAccessResponse? {
        guard let api, let t = session.tokenForActiveUser else { return nil }
        return try? await api.get("/api/v1/gardens/note/\(n.owner_id)/\(n.slug)/access", token: t)
    }

    private func path(_ n: ServerGardenNote) -> String { "/api/v1/gardens/note/\(n.owner_id)/\(n.slug)" }

    /// A tap on a note: in the app when it is one, in the browser for a fiche
    /// or a card, and with a server that does not hand its text over.
    /// True when it opened in the app.
    @discardableResult func open(_ n: ServerGardenNote) -> Bool {
        guard n.isNote, canWrite else { browseNote(n); return false }
        if besideChat, let onBeside {
            openGardenId = nil
            onBeside(n)
        } else { openNote = n }
        return true
    }

    func note(_ ownerId: String, _ slug: String) -> ServerGardenNote? {
        gardens.lazy.flatMap(\.notes).first { $0.owner_id == ownerId && $0.slug == slug && $0.isNote }
    }

    /// The note a `[[link]]` in `from` names: among its owner's first.
    func linked(_ slug: String, from: ServerGardenNote) -> ServerGardenNote? {
        let all = gardens.flatMap(\.notes).filter { $0.slug == slug }
        return all.first { $0.owner_id == from.owner_id && $0.isNote } ?? all.first { $0.owner_id == from.owner_id } ?? all.first
    }

    func read(_ n: ServerGardenNote) async -> Result<NoteResponse, Error> {
        guard let api, let t = session.tokenForActiveUser else { return .failure(APIError.requestFailed) }
        do { return .success(try await api.get(path(n), token: t)) } catch { return .failure(error) }
    }

    /// Its owner only, and a note only: what is shared is left, not deleted.
    func mayDelete(_ n: ServerGardenNote) -> Bool { n.isNote && canWrite && n.owner_id == session.activeUserId }

    /// Is anyone else reading it? Said before it goes for them too.
    func isShared(_ n: ServerGardenNote) -> Bool { gardens.contains { !$0.mine && $0.notes.contains { $0.id == n.id } } }

    func delete(_ n: ServerGardenNote) async {
        guard let api, let t = session.tokenForActiveUser else { deleteFailed = true; return }
        do { try await api.delete(path(n), token: t) }
        catch {
            // Already gone, from elsewhere: nothing to say.
            if case APIError.server(404, "Note not found") = error {} else { deleteFailed = true; return }
        }
        drafts[n.id] = nil
        onDeleted?(n)
        if openNote?.id == n.id {
            if openGardenId == nil { backToColumn += 1 }
            openNote = nil
        }
        await load()
    }

    func trashed() async -> TrashResponse? {
        guard let api, let t = session.tokenForActiveUser else { return nil }
        return try? await api.get("/api/v1/gardens/trash", token: t)
    }
    func restore(_ n: TrashedNote) async -> Bool {
        guard let api, let t = session.tokenForActiveUser else { return false }
        let done: GardenOk? = try? await api.post("/api/v1/gardens/trash/\(n.id)/restore", body: [String: String](), token: t)
        await load()
        return done != nil
    }
    /// For good: one of them, or all.
    func empty(_ n: TrashedNote?) async -> Bool {
        guard let api, let t = session.tokenForActiveUser else { return false }
        var ok = true
        do { try await api.delete("/api/v1/gardens/trash" + (n.map { "/\($0.id)" } ?? ""), token: t) } catch { ok = false }
        await load()
        return ok
    }

    func save(_ n: ServerGardenNote, draft: NoteDraft) async throws -> NoteResponse {
        guard let api, let t = session.tokenForActiveUser else { throw APIError.requestFailed }
        return try await api.put(path(n), body: NoteSaveRequest(title: draft.title, text: draft.text, base: draft.base), token: t)
    }

    /// The owner brings someone in, or changes what they may do.
    func share(_ n: ServerGardenNote, with memberId: String, writes: Bool) async -> Bool {
        guard let api, let t = session.tokenForActiveUser else { return false }
        let done: GardenOk? = try? await api.post(path(n) + "/share", body: ShareRequest(member_id: memberId, can_write: writes), token: t)
        await load()
        return done != nil
    }

    /// A note written by hand, in one's own garden, read by the people of `g`
    /// from the start. False when the server did not take it.
    func write(title: String, text: String, in g: ServerGarden, writable: Bool) async -> Bool {
        guard let api, let t = session.tokenForActiveUser else { return false }
        let with = g.mine ? [] : g.members.map(\.member_id).filter { $0 != session.activeUserId }
        guard let _: NewNoteResponse = try? await api.post(
            "/api/v1/gardens/notes", body: NewNoteRequest(title: title, text: text, with: with, can_write: writable), token: t) else { return false }
        await load()
        return true
    }

    /// The owner takes someone out of a note's audience. Nobody else can: the
    /// server answers 403 `not_owner`.
    func unshare(_ n: ServerGardenNote, from memberId: String) async -> Bool {
        guard let api, let t = session.tokenForActiveUser else { return false }
        let done: GardenOk? = try? await api.post(path(n) + "/unshare", body: ["member_id": memberId], token: t)
        await load()
        return done != nil
    }

    func leave(_ n: ServerGardenNote) async {
        guard let api, let t = session.tokenForActiveUser else { return }
        let _: GardenOk? = try? await api.post(
            "/api/v1/gardens/note/\(n.owner_id)/\(n.slug)/leave",
            body: [String: String](), token: t)
        await load()
    }

    /// Named by its people, me left out: "My notes", "With Livia", "With Livia
    /// and Noor", "The whole house".
    func label(for g: ServerGarden) -> String {
        if g.mine { return session.localized("gardens.mine") }
        let others = g.members.filter { $0.member_id != session.activeUserId }.map(\.display_name)
        let householdSize = (session.currentHousehold?.deviceUsers ?? [])
            .filter { $0.role != "guest" }.count
        if householdSize > 2 && g.members.count >= householdSize {
            return session.localized("gardens.whole_house")
        }
        return others.isEmpty ? session.localized("gardens.mine") : label(among: others)
    }

    /// "With Livia", "With Livia and Noor", "With Livia, Noor and 2 others".
    func label(among others: [String]) -> String {
        guard let last = others.last else { return "" }
        // Past three, the line would not hold them.
        if others.count > 3 {
            return session.localized("gardens.with_more", others.prefix(2).joined(separator: ", "), others.count - 2)
        }
        let names = others.count == 1 ? last
            : session.localized("gardens.and", others.dropLast().joined(separator: ", "), last)
        return session.localized("gardens.with", names)
    }

    /// Everyone but me — the faces a shared set is recognized by.
    func others(of g: ServerGarden) -> [ServerParticipant] {
        g.members.filter { $0.member_id != session.activeUserId }.map(\.participant)
    }

    // ── Browsing (the boxed ↗): always through /login so the browser holds a
    // signed-in cookie before landing on the garden/note page.

    func browseGarden(_ g: ServerGarden) {
        Task {
            if g.mine {
                await open(to: nil, theme: themeId(of: g))
            } else {
                await open(to: g.web_path, theme: themeId(of: g))
            }
        }
    }

    func browseNote(_ n: ServerGardenNote) {
        Task { await open(to: n.web_path, theme: nil) }
    }

    /// Browse any signed-in web path of the garden — the hub of a domain's
    /// seeded notes, from the domain's page.
    func browse(path: String) {
        Task { await open(to: path, theme: nil) }
    }

    /// host/path the garden lives at, for the page header's quiet meta line.
    func hostLine(for g: ServerGarden) -> String {
        guard let s = session.serverURL, let host = URL(string: s)?.host else { return g.web_path }
        return host + g.web_path
    }

    private func open(to path: String?, theme: String?) async {
        guard let s = session.serverURL, let token = await ensureToken() else { return }
        var url = ""
        if let theme, let t = theme.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            url += "&theme=\(t)"
        }
        if let path {
            var cs = CharacterSet.alphanumerics
            cs.insert(charactersIn: "-._~")
            if let to = path.addingPercentEncoding(withAllowedCharacters: cs) {
                url += "&to=\(to)"
            }
        }
        guard let u = await WebLogin.url(server: s, token: token, query: url) else { return }
        #if os(iOS)
        await UIApplication.shared.open(u)
        #elseif os(macOS)
        NSWorkspace.shared.open(u)
        #endif
    }

    private func ensureToken() async -> String? {
        guard let userId = session.activeUserId else { return nil }
        if let cached = session.mcpToken(for: userId) { return cached }
        guard let api, let t = session.tokenForActiveUser else { return nil }
        if let resp: McpTokenResponse = try? await api.post(
            "/api/users/me/mcp-token", body: GardenTokenRequest(rotate: false), token: t) {
            session.saveMcpToken(resp.rawToken, for: userId)
            return resp.rawToken
        }
        return nil
    }
}

/// Compact age stamp for note rows: today · 3d · 2w · 1mo.
func gardenAge(_ iso: String?, session: SessionStore) -> String {
    guard let iso, let d = parseServerDate(iso) else { return "" }
    let days = Int(Date().timeIntervalSince(d) / 86400)
    if days < 1 { return session.localized("gardens.today") }
    if days < 7 { return "\(days)d" }
    if days < 30 { return "\(days / 7)w" }
    if days < 365 { return "\(days / 30)mo" }
    return "\(days / 365)y"
}

/// The measures the sidebar's sections share, so that Notes, Projects and
/// Conversations line up.
enum SidebarMetrics {
    #if os(macOS)
    static let head: CGFloat = 14
    static let row: CGFloat = 13
    static let child: CGFloat = 12
    static let glyph: CGFloat = 11
    static let rowHeight: CGFloat = 28
    static let childHeight: CGFloat = 24
    static let hit: CGFloat = 26
    static let gap: CGFloat = 16
    static let avatar: CGFloat = 18
    #else
    static let head: CGFloat = 18
    static let row: CGFloat = 16
    static let child: CGFloat = 14.5
    static let glyph: CGFloat = 14
    static let rowHeight: CGFloat = 38
    static let childHeight: CGFloat = 33
    static let hit: CGFloat = 36
    static let gap: CGFloat = 24
    static let avatar: CGFloat = 24
    #endif
}

/// A section's title. Large, with room above it: that, and not an indent, is
/// what tells whose lines the ones below are.
struct SidebarSectionHead: View {
    @Environment(\.mauriceTheme) private var theme
    let label: String
    let icon: String
    var count: Int? = nil
    var expanded: Bool = true
    /// The first section has the wordmark's own room above it.
    var first = false
    var onToggle: (() -> Void)? = nil
    var addLabel: String = ""
    var onAdd: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 0) {
            Button { onToggle?() } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.scaled(size: SidebarMetrics.head - 4, weight: .medium))
                        .frame(width: TypeScale.scaled(SidebarMetrics.head + 6))
                    HStack(spacing: 6) {
                        Text(label).font(.scaled(size: SidebarMetrics.head, weight: .bold)).lineLimit(1)
                        // Nothing yet: no number, rather than a nought.
                        if let count, count > 0 {
                            Text("\(count)").font(.scaled(size: max(SidebarMetrics.head - 5, SidebarMetrics.child - 2))).monospacedDigit().foregroundStyle(theme.inkSoft)
                        }
                        if onToggle != nil {
                            Image(systemName: "chevron.down")
                                .font(.scaled(size: 10, weight: .semibold))
                                .rotationEffect(.degrees(expanded ? 0 : -90))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: TypeScale.scaled(SidebarMetrics.rowHeight))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Not `disabled`, which would dim it.
            .allowsHitTesting(onToggle != nil)
            .accessibilityRemoveTraits(onToggle == nil ? .isButton : [])
            .accessibilityAddTraits(.isHeader)
            if let onAdd { SidebarPlus(label: addLabel, strong: true, action: onAdd) }
        }
        .foregroundStyle(theme.ink)
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.top, first ? 0 : SidebarMetrics.gap)
        .padding(.bottom, 2)
    }
}

/// What a section is for, while it is empty: a quiet link under its title,
/// and a few sentences in a popup (a sheet on a phone).
struct SidebarExplainer: View {
    enum Subject: String { case notes, projects }

    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let subject: Subject
    @State private var shown = false

    private func say(_ part: String) -> String { session.localized("explain.\(subject.rawValue).\(part)") }

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "questionmark.circle").font(.scaled(size: SidebarMetrics.child))
                Text(say("link")).font(.scaled(size: SidebarMetrics.child)).underline().lineLimit(1)
            }
            .foregroundStyle(theme.inkSoft)
            .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(SidebarMetrics.childHeight), alignment: .leading)
            .padding(.horizontal, 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $shown) { page }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(say("title")).font(.scaled(size: 19, weight: .semibold)).foregroundStyle(theme.ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(["what", "how", "who"], id: \.self) { part in
                    Text(say(part)).font(.scaled(size: 15)).foregroundStyle(theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(idealWidth: 340, idealHeight: 300)
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        .environment(\.mauriceTheme, theme)
    }
}

/// The + at the end of a line, always at the same place.
struct SidebarPlus: View {
    @Environment(\.mauriceTheme) private var theme
    let label: String
    var strong = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.scaled(size: SidebarMetrics.glyph + (strong ? 2 : 0), weight: .medium))
                .foregroundStyle(strong ? theme.ink : theme.inkSoft)
                .frame(width: TypeScale.scaled(SidebarMetrics.hit), height: TypeScale.scaled(SidebarMetrics.hit))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A set of notes or a project. The name and its gear open the page; the rest
/// of the line unfolds; the + makes something in it.
struct SidebarEntryRow<Marks: View>: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let name: String
    let open: Bool
    var active = false
    let pageLabel: String
    let addLabel: String
    let onPage: () -> Void
    let onToggle: () -> Void
    /// nil: nothing can be made here.
    let onAdd: (() -> Void)?
    @ViewBuilder let marks: Marks

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onPage) {
                HStack(spacing: 8) {
                    Text(name)
                        .font(.scaled(size: SidebarMetrics.row, weight: active ? .medium : .regular))
                        .foregroundStyle(theme.ink).lineLimit(1)
                    marks
                    Image(systemName: "gearshape")
                        .font(.scaled(size: SidebarMetrics.glyph))
                        .foregroundStyle(theme.inkSoft)
                }
                .frame(minHeight: TypeScale.scaled(SidebarMetrics.rowHeight))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The name takes what it needs before the line is shared out.
            .layoutPriority(1)
            .help(pageLabel)
            .accessibilityLabel(name)
            .accessibilityHint(pageLabel)
            Button(action: onToggle) {
                HStack(spacing: 0) {
                    // A long name is cut before this is: there is always
                    // somewhere to unfold from.
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.right")
                        .font(.scaled(size: SidebarMetrics.glyph - 1, weight: .medium))
                        .foregroundStyle(theme.inkSoft)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: TypeScale.scaled(SidebarMetrics.hit))
                }
                .frame(minHeight: TypeScale.scaled(SidebarMetrics.rowHeight))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityValue(session.localized(open ? "project.sidebar.open" : "project.sidebar.closed"))
            if let onAdd { SidebarPlus(label: addLabel, action: onAdd) }
        }
        .padding(.leading, 10)
        .background(active ? (session.activeDeviceUser?.color ?? .blue).opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// A line of what a set or a project holds: smaller and quieter than the names
/// above it, and starting at the same edge.
struct SidebarChildRow: View {
    @Environment(\.mauriceTheme) private var theme
    let text: String
    var ink: Color? = nil
    var bold = false
    var here = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.scaled(size: SidebarMetrics.child, weight: bold ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(ink ?? theme.inkSoft)
                .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(SidebarMetrics.childHeight), alignment: .leading)
                .padding(.horizontal, 10)
                .background(here ? theme.ink.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

/// One set of notes in the sidebar, named by its people and with their faces.
/// It unfolds on its latest notes.
private struct GardenRow: View {
    @Environment(ChatService.self) private var chat
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    let garden: ServerGarden
    let active: Bool
    let onOpen: () -> Void
    /// Brings the main pane forward, on a phone.
    let onShow: () -> Void
    /// The sets unfolded on their notes, by id, across launches.
    @AppStorage("maurice.sidebar.gardens.open") private var openIds = ""
    @State private var shown = Self.first
    @State private var accessNote: ServerGardenNote?
    private static let first = 5

    private var open: Bool { openIds.split(separator: ",").contains(Substring(garden.id)) }
    /// Newest first, as the server hands them over; fiches and cards stay on
    /// the page.
    private var notes: [ServerGardenNote] { garden.notes.filter(\.isNote) }

    var body: some View {
        VStack(spacing: 1) {
            SidebarEntryRow(name: gardens.label(for: garden), open: open, active: active,
                            pageLabel: session.localized("gardens.open_tool"),
                            addLabel: session.localized("gardens.new_note"),
                            onPage: onOpen, onToggle: toggle,
                            onAdd: gardens.canWrite ? { gardens.writingIn = garden } : nil) {
                if !garden.mine {
                    AvatarStack(participants: gardens.others(of: garden), serverBase: session.serverURL,
                                size: SidebarMetrics.avatar, ring: theme.surfaceAlt, max: 2)
                        .fixedSize()
                }
            }
            if open { inside }
        }
        .onChange(of: open) { if !open { shown = Self.first } }
        .sheet(item: $accessNote) { note in
            NoteAccessSheet(note: note)
                .environment(session).environment(gardens).environment(\.mauriceTheme, theme)
        }
    }

    @ViewBuilder private var inside: some View {
        let all = notes
        if all.isEmpty {
            Text(session.localized("gardens.sidebar.empty"))
                .font(.scaled(size: SidebarMetrics.child)).foregroundStyle(theme.inkMute)
                .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(SidebarMetrics.childHeight), alignment: .leading)
                .padding(.horizontal, 10)
        }
        ForEach(all.prefix(shown)) { n in
            SidebarChildRow(text: n.title, here: (gardens.openNote ?? chat.besideNote)?.id == n.id) {
                gardens.openGardenId = nil
                if gardens.open(n) { onShow() }
            }
            .noteMenu(n) { accessNote = n }
        }
        if all.count > shown {
            SidebarChildRow(text: session.localized("project.sidebar.more"), ink: theme.inkMute) {
                withAnimation(.easeInOut(duration: 0.18)) { shown += 10 }
            }
        }
    }

    private func toggle() {
        var ids = openIds.split(separator: ",").map(String.init).filter { gardens.garden($0) != nil }
        if open { ids.removeAll { $0 == garden.id } } else { ids.append(garden.id) }
        withAnimation(.easeInOut(duration: 0.18)) { openIds = ids.joined(separator: ",") }
    }
}

private extension View {
    /// A long press (a right click) on a note: who reads it, or the browser.
    /// Fiches and cards are their owner's own.
    func noteMenu(_ note: ServerGardenNote, onAccess: @escaping () -> Void) -> some View {
        modifier(NoteMenu(note: note, onAccess: onAccess))
    }
}

private struct NoteMenu: ViewModifier {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    let note: ServerGardenNote
    let onAccess: () -> Void

    func body(content: Content) -> some View {
        content.contextMenu {
            if note.isNote {
                Button(action: onAccess) { Label(session.localized(note.owner_id == session.activeUserId ? "note.share_menu" : "gardens.note_access"), systemImage: "person.badge.plus") }
            }
            Button { gardens.browseNote(note) } label: { Label(session.localized("note.browser"), systemImage: "safari") }
            if gardens.mayDelete(note) {
                Divider()
                Button(role: .destructive) { gardens.deleting = note } label: { Label(session.localized("note.delete"), systemImage: "trash") }
            }
        }
    }
}

/// A blank page: a title, a text, and who will read it.
struct NewNoteSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let garden: ServerGarden
    @State private var title = ""
    @State private var text = ""
    @State private var writable = false
    @State private var saving = false
    @State private var failed = false
    @State private var confirmDrop = false
    @FocusState private var focus: Field?
    private enum Field { case title, text }

    private var blank: Bool { (title + text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if !garden.mine {
                        AvatarStack(participants: gardens.others(of: garden), serverBase: session.serverURL,
                                    size: SidebarMetrics.avatar, ring: theme.bg, max: 4)
                    }
                    Text(gardens.label(for: garden)).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).lineLimit(1)
                }
                .padding(.horizontal, 20).padding(.top, 14)
                TextField(session.localized("gardens.new_note.title"), text: $title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.scaled(size: 25, weight: .semibold, design: .serif))
                    .foregroundStyle(theme.ink)
                    .focused($focus, equals: .title)
                    .submitLabel(.next)
                    // Return goes on to the text: a title is one line. It comes
                    // as a submit or as a line break, with the keyboard used.
                    .onSubmit { focus = .text }
                    .onChange(of: title) {
                        guard title.contains("\n") else { return }
                        title = title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                        focus = .text
                    }
                    .padding(.horizontal, 20).padding(.top, 12)
                TextEditor(text: $text)
                    .font(.scaled(size: 17))
                    .foregroundStyle(theme.ink)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .text)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(session.localized("gardens.new_note.text"))
                                .font(.scaled(size: 17)).foregroundStyle(theme.inkMute)
                                .padding(.leading, 5)
                                #if os(iOS)
                                .padding(.top, 8)
                                #endif
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 15).padding(.top, 8)
                if !garden.mine {
                    Toggle(session.localized("note.others_write"), isOn: $writable)
                        .toggleStyle(.switch).tint(Color(hex: "3d8b5a"))
                        .font(.scaled(size: 15)).foregroundStyle(theme.ink)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .overlay(alignment: .top) { Rectangle().fill(theme.rule).frame(height: 0.5) }
                }
                if failed {
                    Text(session.localized("gardens.new_note.failed"))
                        .font(.scaled(size: 13)).foregroundStyle(Color(hex: "b3382c").legible(onDark: theme.isDark))
                        .padding(.horizontal, 20).padding(.vertical, 10)
                }
            }
            .background(theme.bg)
            .navigationTitle(session.localized("gardens.new_note"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized("common.cancel")) { if blank { dismiss() } else { confirmDrop = true } }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(session.localized("common.save"), action: save).disabled(blank || saving)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 460)
        #endif
        // What was written is not lost to a swipe.
        .interactiveDismissDisabled(!blank)
        .confirmationDialog(session.localized("gardens.new_note.drop"), isPresented: $confirmDrop, titleVisibility: .visible) {
            Button(session.localized("gardens.new_note.drop_yes"), role: .destructive) { dismiss() }
        }
        .onAppear { focus = .title }
    }

    private func save() {
        saving = true
        failed = false
        Task {
            let ok = await gardens.write(title: title, text: text, in: garden, writable: writable)
            saving = false
            if ok { dismiss() } else { failed = true }
        }
    }
}

/// How the garden's entries are ordered. Recency is the default because the
/// garden is a working surface: what you wrote on last is what you come back
/// to. Title is for hunting something specific down.
enum GardenSort: String, SortChoice {
    case recent, title
    static var defaultChoice: GardenSort { .recent }
    var labelKey: String {
        switch self {
        case .recent: return "sort.recent"
        case .title: return "sort.title"
        }
    }
}

// MARK: - Garden tool page (the › destination: search · theme · manage notes)

struct GardenPageView: View {
    @Environment(SessionStore.self) private var session
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var hSize
    #endif
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    let garden: ServerGarden
    var onOpenSidebar: () -> Void = {}
    /// Shows/hides the sidebar on iPad/regular width, from the toolbar's toggle.
    var onToggleSidebar: () -> Void = {}

    @State private var query = ""
    @FocusState private var queryFocused: Bool
    /// How many rows are currently built. A garden runs to a few hundred
    /// entries once fiches and cards join the notes, and building them all up
    /// front costs a visible beat on entry and on every keystroke in the search
    /// field. Grows as the reader reaches the end.
    @State private var visibleCount = GardenPageView.pageSize
    @State private var webThemes: [(id: String, label: String)] = [("default", "Default")]
    @State private var accessNote: ServerGardenNote?
    @State private var showTrash = false
    /// Remembered across launches: a gardener who sorts by title means it.
    @AppStorage("maurice.garden.sort") private var sortRaw = GardenSort.defaultChoice.rawValue
    private var sort: GardenSort { GardenSort(rawValue: sortRaw) ?? .defaultChoice }

    private var accent: Color { session.activeDeviceUser?.color ?? .blue }

    /// One page's worth of rows, and how far a scroll-to-end grows the window.
    fileprivate static let pageSize = 60

    private var filteredNotes: [ServerGardenNote] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = q.isEmpty
            ? garden.entries
            : garden.entries.filter { $0.title.lowercased().contains(q) || $0.slug.contains(q) }
        // The server already hands the notes over newest-edit first, so the
        // default order costs nothing; only the other axes re-sort.
        switch sort {
        case .recent: return matching
        case .title: return matching.sorted { byTitle($0, $1) }
        }
    }

    private func byTitle(_ a: ServerGardenNote, _ b: ServerGardenNote) -> Bool {
        let c = a.title.localizedCaseInsensitiveCompare(b.title)
        return c == .orderedSame ? a.id < b.id : c == .orderedAscending
    }

    /// The slice actually rendered. Search filters the whole garden, not the
    /// window — otherwise a match further down than the current page would
    /// simply not be found.
    private var visibleNotes: ArraySlice<ServerGardenNote> {
        filteredNotes.prefix(visibleCount)
    }

    var body: some View {
        VStack(spacing: 0) {
            // iPhone draws the custom breadcrumb bar; iPad re-homes it into the
            // system toolbar (gardenToolbar) so iPadOS hosts the controls inline.
            if !Platform.isPad { topBar }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    searchField
                        .padding(.top, 22)
                    SetKickerLine(session.localized("gardens.webtheme"))
                        .padding(.top, 24)
                    GardenThemeChips(themes: webThemes, active: gardens.themeId(of: garden), accent: accent) { id in
                        Task { await gardens.setTheme(id, for: garden) }
                    }
                    .padding(.top, 10)
                    Text(session.localized("gardens.webtheme_hint"))
                        .font(.scaled(size: 11.5))
                        .foregroundStyle(theme.inkMute)
                        .padding(.top, 8)
                    HStack(spacing: 6) {
                        SetKickerLine(session.localized("gardens.all_notes"))
                        Spacer(minLength: 0)
                        if garden.mine, let n = gardens.trash, n > 0 {
                            Button { showTrash = true } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "trash").font(.scaled(size: 13))
                                    Text("\(n)").font(.scaled(size: 12)).monospacedDigit()
                                }
                                .foregroundStyle(theme.inkSoft)
                                .padding(.horizontal, 8).frame(minHeight: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(session.localized("trash.title"))
                            .accessibilityLabel("\(session.localized("trash.title")), \(n)")
                        }
                        SortMenu<GardenSort>(raw: $sortRaw, accent: accent)
                    }
                    .padding(.top, 26)
                    notesCard
                        .padding(.top, 8)
                }
                .frame(maxWidth: 620)
                // Phone: edge-to-edge reading column (~16px) and the hero a
                // breath (~28px) under the context bar; the deep 40/46px
                // insets are desktop luxuries.
                #if os(iOS)
                .padding(.horizontal, 16)
                .padding(.top, 28)
                #else
                .padding(.horizontal, 40)
                .padding(.top, 46)
                #endif
                .padding(.bottom, 46)
                .frame(maxWidth: .infinity)
            }
        }
        .background(theme.bg)
        .navigationTitle("")
        #if os(iOS)
        // iPhone: no system bar — the custom breadcrumb bar is the page's one top
        // row. iPad: a real bar so iPadOS 26 hosts the window controls + sidebar
        // toggle inline; the breadcrumb is re-homed into `gardenToolbar`.
        .toolbar(Platform.isPad ? .visible : .hidden, for: .navigationBar)
        .toolbar { gardenToolbar }
        .toolbar(removing: .sidebarToggle)
        .navigationBarBackButtonHidden(Platform.isPad)
        #endif
        .task { await loadWebThemes() }
        .sheet(isPresented: $showTrash) {
            NoteTrashSheet().environment(session).environment(gardens).environment(\.mauriceTheme, theme)
        }
        .sheet(item: $accessNote) { note in
            NoteAccessSheet(note: note)
                .environment(session).environment(gardens).environment(\.mauriceTheme, theme)
        }
    }

    #if os(iOS)
    /// iPad only: the breadcrumb bar re-homed as toolbar items, so iPadOS 26 hosts
    /// the window controls + sidebar toggle inline. Emits nothing on iPhone.
    @ToolbarContentBuilder
    private var gardenToolbar: some ToolbarContent {
        if Platform.isPad {
            // Sidebar toggle + breadcrumb, one plain item (no glass capsule) —
            // replaces the custom breadcrumb bar and the collapsed back chevron.
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 8) {
                    // Only in a collapsed split (see ChatView.chatToolbar).
                    if hSize == .compact {
                        Button { onToggleSidebar() } label: {
                            Image(systemName: "sidebar.leading")
                                .foregroundStyle(theme.inkSoft)
                        }
                        .buttonStyle(.plain)
                    }
                    if !garden.mine {
                        AvatarStack(participants: gardens.others(of: garden),
                                    serverBase: session.serverURL, size: 22, ring: theme.bg)
                    }
                    Text(gardens.label(for: garden))
                        .font(.scaled(size: 14, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                    // "My notes" reads alone; a shared set gets "/ notes".
                    if !garden.mine {
                        Text("/")
                            .font(.scaled(size: 12, design: .monospaced))
                            .foregroundStyle(theme.inkMute)
                        Text(session.localized("gardens.garden"))
                            .font(.scaled(size: 15, design: .serif).italic())
                            .foregroundStyle(theme.inkSoft)
                            .lineLimit(1)
                    }
                }
            }
            .plainGlass()
            ToolbarItem(placement: .topBarTrailing) {
                Button { gardens.browseGarden(garden) } label: {
                    HStack(spacing: 6) {
                        Text(session.localized("gardens.browse"))
                            .font(.scaled(size: 12, weight: .medium))
                        Image(systemName: "arrow.up.forward")
                            .font(.scaled(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
    #endif

    /// Set context + the browser exit: in-app = tend, browser = stroll.
    /// One back affordance (the leading ‹), and for "My garden" no lead chip —
    /// the leaf lives in the hero only.
    private var topBar: some View {
        HStack(spacing: 10) {
            #if os(iOS)
            Button(action: onOpenSidebar) {
                Image(systemName: "chevron.left")
                    .font(.scaled(size: 16, weight: .semibold))
                    .foregroundStyle(theme.inkSoft)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, -12)
            #endif
            if !garden.mine {
                AvatarStack(participants: gardens.others(of: garden),
                            serverBase: session.serverURL, size: 22, ring: theme.bg)
            }
            Text(gardens.label(for: garden))
                .font(.scaled(size: 13, weight: .medium))
                .foregroundStyle(theme.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            // "My notes" reads alone; a shared set gets "/ notes".
            if !garden.mine {
                Text("/")
                    .font(.scaled(size: 11, design: .monospaced))
                    .foregroundStyle(theme.inkMute)
                Text(session.localized("gardens.garden"))
                    .font(.scaled(size: 15, design: .serif).italic())
                    .foregroundStyle(theme.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { gardens.browseGarden(garden) } label: {
                HStack(spacing: 6) {
                    Text(session.localized("gardens.browse"))
                        .font(.scaled(size: 11.5, weight: .medium))
                    Image(systemName: "arrow.up.forward")
                        .font(.scaled(size: 10, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(accent, in: Capsule())
                // The pill must never wrap — it sizes to content and the
                // breadcrumb texts give way instead.
                .fixedSize()
            }
            .buttonStyle(.plain)
        }
        #if os(iOS)
        .padding(.horizontal, 16)
        #else
        .padding(.horizontal, 22)
        #endif
        .frame(minHeight: 52)
        .trafficLightInset()
        .overlay(alignment: .bottom) { Rectangle().fill(theme.rule).frame(height: 0.5) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            if garden.mine {
                Circle().fill(accent.opacity(0.14)).frame(width: 30, height: 30)
                    .overlay(Image(systemName: "leaf").font(.scaled(size: 16)).foregroundStyle(accent.legible(onDark: theme.isDark)))
            } else {
                AvatarStack(participants: garden.members.map(\.participant),
                            serverBase: session.serverURL, size: 30, ring: theme.bg, max: 4)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(gardens.label(for: garden))
                    // Display serif at regular weight (Young Serif stays
                    // reserved for the wordmark), with the design's -0.01em.
                    .font(.scaled(size: 27, weight: .regular, design: .serif))
                    .tracking(-0.3)
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                Text("\(garden.entries.count) \(session.localized("gardens.notes")) · \(gardens.hostLine(for: garden))")
                    .font(.scaled(size: 10, design: .monospaced))
                    .foregroundStyle(theme.inkMute)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.scaled(size: 13))
                .foregroundStyle(theme.inkMute)
            TextField(session.localized("gardens.search"), text: $query)
                .textFieldStyle(.plain)
                .font(.scaled(size: 13.5))
                .foregroundStyle(theme.ink)
                .focused($queryFocused)
            #if os(iOS)
            if queryFocused && query.isEmpty {
                HideKeyboardButton(focus: $queryFocused, color: theme.inkMute,
                                   label: session.localized("chat.hide_keyboard"))
                    .frame(height: 16)
            }
            #endif
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(theme.ruleHard, lineWidth: 0.5))
    }

    private var notesCard: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(visibleNotes.enumerated()), id: \.element.id) { i, n in
                GardenNoteRow(note: n, last: i == filteredNotes.count - 1) {
                    accessNote = n
                }
                .onAppear {
                    // Reaching the last built row grows the window. No paging
                    // request behind it: the garden arrives in one payload, so
                    // this is purely about how much is built at once.
                    if i == visibleCount - 1 { revealMore() }
                }
            }
            if filteredNotes.isEmpty {
                Text(session.localized(query.isEmpty ? "gardens.empty" : "gardens.no_match"))
                    .font(.scaled(size: 12.5))
                    .foregroundStyle(theme.inkMute)
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(theme.rule, lineWidth: 0.5))
        // A new search — or a new order — starts from the top of its results.
        .onChange(of: query) { _, _ in visibleCount = Self.pageSize }
        .onChange(of: sortRaw) { _, _ in visibleCount = Self.pageSize }
    }

    private func revealMore() {
        guard visibleCount < filteredNotes.count else { return }
        visibleCount = min(visibleCount + Self.pageSize, filteredNotes.count)
    }

    private func loadWebThemes() async {
        guard let serverURL = session.serverURL else { return }
        let api = APIClient(baseURL: serverURL)
        if let resp: GardenWebThemesResponse = try? await api.get("/api/web-themes", token: session.tokenForActiveUser),
           !resp.themes.isEmpty {
            webThemes = resp.themes.map { ($0.id, $0.name) }
        }
    }
}

private struct GardenWebThemesResponse: Decodable {
    struct Theme: Decodable { let id: String; let name: String }
    let themes: [Theme]
}

/// Mono uppercase kicker used by the garden page sections.
private struct SetKickerLine: View {
    @Environment(\.mauriceTheme) private var theme
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.scaled(size: 9.5, design: .monospaced))
            .tracking(1.0)
            .textCase(.uppercase)
            .foregroundStyle(theme.inkMute)
    }
}

/// Wrapping pill chips — the active theme is the accent-filled one.
private struct GardenThemeChips: View {
    @Environment(\.mauriceTheme) private var theme
    let themes: [(id: String, label: String)]
    let active: String
    let accent: Color
    let onPick: (String) -> Void

    var body: some View {
        FlowHStack(spacing: 7) {
            ForEach(themes, id: \.id) { t in
                let on = t.id == active
                Button { onPick(t.id) } label: {
                    HStack(spacing: 6) {
                        if on {
                            Image(systemName: "checkmark")
                                .font(.scaled(size: 11, weight: .semibold))
                        }
                        Text(t.label)
                            .font(.scaled(size: 12, weight: on ? .medium : .regular))
                    }
                    .foregroundStyle(on ? .white : theme.inkSoft)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(on ? accent : Color.clear, in: Capsule())
                    .overlay {
                        if !on { Capsule().strokeBorder(theme.ruleHard, lineWidth: 0.5) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Minimal wrapping layout for the theme chips.
private struct FlowHStack: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: width == .infinity ? x : width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// The design's hairline leaf (GsIcon "leaf", 16×16 box): decoration on note
/// rows, deliberately lighter than any tappable glyph.
private struct HairlineLeaf: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 16
        var p = Path()
        p.move(to: CGPoint(x: 12.8 * s, y: 3.2 * s))
        p.addCurve(to: CGPoint(x: 4 * s, y: 10.4 * s),
                   control1: CGPoint(x: 7 * s, y: 3.4 * s),
                   control2: CGPoint(x: 4 * s, y: 6.4 * s))
        p.addQuadCurve(to: CGPoint(x: 4.8 * s, y: 12.8 * s),
                       control: CGPoint(x: 4 * s, y: 12 * s))
        p.addCurve(to: CGPoint(x: 12.8 * s, y: 3.2 * s),
                   control1: CGPoint(x: 5.6 * s, y: 12 * s),
                   control2: CGPoint(x: 12.6 * s, y: 9 * s))
        p.closeSubpath()
        p.move(to: CGPoint(x: 3.2 * s, y: 13.6 * s))
        p.addQuadCurve(to: CGPoint(x: 11 * s, y: 6.4 * s),
                       control: CGPoint(x: 6.6 * s, y: 9.4 * s))
        return p
    }
}

/// One note in the garden tool — the same affordance pair as garden rows:
/// boxed ↗ browses the note on the web, › (and the row) opens NOTE ACCESS.
/// The glyphs stay small; on touch platforms their hit areas pad out to 44pt.
private struct GardenNoteRow: View {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    let note: ServerGardenNote
    let last: Bool
    let onAccess: () -> Void

    #if os(macOS)
    private var rowMinHeight: CGFloat { TypeScale.scaled(42) }
    private let hitSize: CGFloat = 20
    private let trailSpacing: CGFloat = 11
    #else
    private var rowMinHeight: CGFloat { TypeScale.scaled(44) }
    private let hitSize: CGFloat = 44
    private let trailSpacing: CGFloat = 2
    #endif

    var body: some View {
        Button { gardens.open(note) } label: {
            HStack(spacing: 11) {
                // The leaf marks a note. A fiche and a card get their own glyph:
                // in one mixed list, what a row IS matters more than its title.
                Group {
                    if note.isNote {
                        HairlineLeaf()
                            .stroke(theme.inkMute, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                    } else {
                        Image(systemName: note.kind == "fiche" ? "text.page" : "rectangle.portrait")
                            .font(.scaled(size: 11))
                            .foregroundStyle(theme.inkMute)
                    }
                }
                .frame(width: 13, height: 13)
                Text(note.title)
                    .font(.scaled(size: 13.5))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: trailSpacing) {
                    // Written by Maurice, not reviewed yet: the moon of the
                    // night's work and the word, until the reader keeps it.
                    if note.isUnreviewed {
                        HStack(spacing: 3) {
                            Image(systemName: "moon.stars").font(.scaled(size: 9))
                            Text(session.localized("gardens.unreviewed"))
                        }
                        .font(.scaled(size: 10, design: .monospaced))
                        .foregroundStyle(theme.inkMute)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(Capsule().strokeBorder(theme.ruleHard, style: StrokeStyle(lineWidth: 0.5, dash: [2, 2])))
                        .help(session.localized("gardens.unreviewed.help"))
                    }
                    Text(gardenAge(note.updated_at, session: session))
                        .font(.scaled(size: 10, design: .monospaced))
                        .foregroundStyle(theme.inkMute)
                    if note.isNote {
                        Button(action: onAccess) {
                            Image(systemName: "person.badge.plus")
                                .font(.scaled(size: 12, weight: .medium))
                                .foregroundStyle(theme.inkSoft)
                                .frame(width: hitSize, height: hitSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(session.localized("gardens.note_access"))
                        .accessibilityLabel(session.localized("gardens.note_access"))
                    }
                    Image(systemName: "chevron.right")
                        .font(.scaled(size: 10, weight: .semibold))
                        .foregroundStyle(theme.inkMute)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .noteMenu(note, onAccess: onAccess)
        .overlay(alignment: .bottom) {
            if !last {
                Rectangle().fill(theme.rule).frame(height: 0.5).padding(.leading, 14)
            }
        }
    }
}
