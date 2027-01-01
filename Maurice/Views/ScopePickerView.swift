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
        // One or the other, never both: what is not seen is not read out.
        ZStack {
            if gardens.column == nil {
                root.transition(.move(edge: .leading).combined(with: .opacity))
            }
            // A project stays, set aside, while its notes are listed: the way
            // back finds it as it was left.
            if let id = gardens.column?.projectId {
                let aside = gardens.column?.listsNotes == true
                ProjectColumn(id: id, onOpen: activate)
                    .id(id)
                    .offset(x: aside ? -80 : 0).opacity(aside ? 0 : 1)
                    .disabled(aside).allowsHitTesting(!aside).accessibilityHidden(aside)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let place = gardens.column, place.listsNotes {
                NotesColumn(place: place, onShow: activate)
                    .id("\(place)")
                    .transition(.move(edge: .trailing).combined(with: .opacity))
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
            await projects.load(for: "\(session.currentHouseholdId ?? "")/\(session.activeUserId ?? "")")
        }
    }

    private var root: some View {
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
                #if os(macOS)
                // Close under the window's buttons, whose bar is tall already.
                .padding(.top, 0)
                #else
                .padding(.top, 8)
                #endif
                .padding(.bottom, 18)
            }

            // Gardens, projects and conversations scroll together. The list runs to the bottom, with a soft fade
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
                                        NotesLinkRow(name: gardens.title(of: g), count: gardens.entries(of: g).count,
                                                     people: gardens.others(of: g)) {
                                            searchFocused = false
                                            withAnimation(.easeOut(duration: 0.22)) { gardens.column = .set(g.id) }
                                        }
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
                                gardens.openNote = nil
                                activate()
                                Task { await chat.selectConversation(hit.conversation.id) }
                            } label: {
                                SearchHitRow(
                                    hit: hit,
                                    maurice: maurices.maurice(for: hit.conversation.maurice_id),
                                    isSelected: hit.conversation.id == chat.activeConversationId && projects.openScreen == nil)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    ForEach(searching ? [] : visibleConversations) { convo in
                        Button {
                            gardens.openNote = nil
                            activate()
                            Task { await chat.selectConversation(convo.id) }
                        } label: {
                            ConversationRow(
                                conversation: convo,
                                maurice: maurices.maurice(for: convo.maurice_id),
                                isSelected: convo.id == chat.activeConversationId && projects.openScreen == nil,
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
            .fadesAtFoot()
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
            gardens.openNote = nil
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
    /// What it is, in its owner's words or by its folder; nil for a plain note
    /// and with a server from before types.
    var type: String?
    /// A post or an essay marked public.
    var `public`: Bool?
    /// A post or an essay: read on the site, and not shared like a note.
    var isPost: Bool { isNote && slug.contains(".") }

    /// Kind is part of the identity, not decoration: a note and a card can hold
    /// the same slug, and a duplicate id makes SwiftUI drop rows from the list.
    var id: String { "\(owner_id)/\(kind ?? "note")/\(slug)" }

    /// Fiches and cards are the owner's own; only notes can be shared today, so
    /// only they open the access sheet.
    var isNote: Bool { (kind ?? "note") == "note" }
}

/// What takes the side column's place: a set of notes, a project, or that
/// project's notes, one level further down.
enum ColumnPlace: Equatable {
    case set(String), project(String), projectNotes(String)

    var projectId: String? {
        switch self {
        case .set: nil
        case .project(let id), .projectNotes(let id): id
        }
    }
    var listsNotes: Bool { if case .project = self { false } else { true } }
    /// Where its way back leads; nil: the column itself.
    var parent: ColumnPlace? { if case .projectNotes(let id) = self { .project(id) } else { nil } }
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

private struct GardensResponse: Decodable { let gardens: [ServerGarden]; let can_write: Bool?; let trash: Int?; let beside: Bool?; let types: Bool? }
private struct NewNoteRequest: Encodable { let title: String; let text: String; let with: [String]; let can_write: Bool; let project: String?; let type: String? }
private struct NoteTypeRequest: Encodable {
    let type: String?
    // `null` is an answer: this note has no type.
    func encode(to e: Encoder) throws { var c = e.container(keyedBy: Key.self); try c.encode(type, forKey: .type) }
    private enum Key: String, CodingKey { case type }
}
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
    /// The project that new note is filed in, when it is written from there.
    var writingFor: String?
    /// What that new note is to begin with.
    var writingType: String?
    /// The server knows what a note is, and takes a new answer.
    private(set) var hasTypes = false
    /// The note a new type is being named for, and an answer refused.
    var typing: ServerGardenNote?
    var typeFailed = false
    /// What is in place of the side column (nil: the column itself). What
    /// fills the main pane does not change with it.
    var column: ColumnPlace?
    /// The note that fills the main pane.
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
    func showColumn() { backToColumn += 1 }

    init(session: SessionStore) { self.session = session }

    func garden(_ id: String) -> ServerGarden? { gardens.first { $0.id == id } }

    /// What a set lists. The member's own: all of theirs, those they share
    /// among them, which are in the set of their readers too.
    func entries(of g: ServerGarden) -> [ServerGardenNote] {
        guard g.mine else { return g.entries }
        return g.entries + gardens.filter { !$0.mine }.flatMap(\.entries).filter { $0.owner_id == session.activeUserId }
    }
    /// The member's own notes, by slug: those a project holds.
    func notes(_ slugs: [String]) -> [ServerGardenNote] {
        let wanted = Set(slugs), me = session.activeUserId
        return gardens.flatMap(\.notes).filter { $0.isNote && $0.owner_id == me && wanted.contains($0.slug) }
    }
    /// What the set is called where it is listed.
    func title(of g: ServerGarden) -> String { g.mine ? session.localized("gardens.all_mine") : label(for: g) }

    private var api: APIClient? { session.serverURL.map { APIClient(baseURL: $0) } }

    /// Whose notes these are. On a device several people use, the next one
    /// finds neither the page the other left open nor what they were typing.
    private var holder: String?

    func load() async {
        if let me = session.activeUserId, me != holder {
            if holder != nil { gardens = []; drafts = [:]; trash = nil; column = nil; openNote = nil }
            holder = me
        }
        guard let api, let t = session.tokenForActiveUser else { return }
        if let resp: GardensResponse = try? await api.get("/api/v1/gardens", token: t) {
            gardens = resp.gardens
            canWrite = resp.can_write == true
            besideChat = resp.beside == true
            trash = resp.trash
            hasTypes = resp.types == true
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
            openNote = nil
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
            backToColumn += 1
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

    /// The types the member uses, the most used first.
    var types: [String] { Self.types(in: gardens.flatMap(\.notes).filter { $0.owner_id == session.activeUserId }) }
    static func types(in notes: [ServerGardenNote]) -> [String] {
        var spelt: [String: [String: Int]] = [:]
        for t in notes.compactMap(\.type) { spelt[noteTypeKey(t), default: [:]][t, default: 0] += 1 }
        // Each under its commonest spelling.
        let used: [(name: String, n: Int)] = spelt.values.map { names in
            let best = names.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }[0].key
            return (best, names.values.reduce(0, +))
        }
        return used.sorted { $0.n == $1.n ? $0.name < $1.name : $0.n > $1.n }.map(\.name)
    }

    func setType(_ type: String?, of n: ServerGardenNote) async {
        guard let api, let t = session.tokenForActiveUser else { typeFailed = true; return }
        do { let _: NoteResponse = try await api.put(path(n) + "/type", body: NoteTypeRequest(type: type), token: t) } catch { typeFailed = true }
        await load()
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
    func write(title: String, text: String, in g: ServerGarden, writable: Bool, project: String? = nil, type: String? = nil) async -> Bool {
        guard let api, let t = session.tokenForActiveUser else { return false }
        let with = g.mine ? [] : g.members.map(\.member_id).filter { $0 != session.activeUserId }
        guard let _: NewNoteResponse = try? await api.post(
            "/api/v1/gardens/notes", body: NewNoteRequest(title: title, text: text, with: with, can_write: writable, project: project, type: type), token: t) else { return false }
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

/// A project. The line opens it in the column's place; the + makes something
/// in it.
struct SidebarEntryRow<Marks: View>: View {
    @Environment(\.mauriceTheme) private var theme
    let name: String
    /// What the marks say, for whoever does not see them.
    let spoken: String
    let addLabel: String
    let onOpen: () -> Void
    let onAdd: () -> Void
    @ViewBuilder let marks: Marks

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Text(name)
                        .font(.scaled(size: SidebarMetrics.row, weight: .semibold))
                        .foregroundStyle(theme.ink).lineLimit(1)
                    marks
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.scaled(size: SidebarMetrics.glyph - 1, weight: .medium))
                        .foregroundStyle(theme.inkSoft)
                        .frame(width: TypeScale.scaled(SidebarMetrics.hit))
                }
                .frame(minHeight: TypeScale.scaled(SidebarMetrics.rowHeight))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(spoken)
            .accessibilityAddTraits(.isButton)
            SidebarPlus(label: addLabel, action: onAdd)
        }
        .padding(.leading, 10)
    }
}

/// The way back, at the top of what took the column's place.
struct ColumnBack: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.scaled(size: SidebarMetrics.glyph, weight: .semibold))
                Text(session.localized("note.back")).font(.scaled(size: SidebarMetrics.row, weight: .medium))
            }
            .foregroundStyle((session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark))
            .padding(.horizontal, 10)
            .frame(minHeight: TypeScale.scaled(SidebarMetrics.rowHeight + 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
    }
}

/// A line under a name: smaller and quieter, and starting at the same edge.
/// `full`: one of a list of its own, at the size of any line.
struct SidebarChildRow: View {
    @Environment(\.mauriceTheme) private var theme
    let text: String
    var ink: Color? = nil
    var bold = false
    var here = false
    var full = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.scaled(size: full ? SidebarMetrics.row : SidebarMetrics.child, weight: bold ? .semibold : .regular)).lineLimit(1)
                .foregroundStyle(ink ?? theme.inkSoft)
                .frame(maxWidth: .infinity, minHeight: TypeScale.scaled(full ? SidebarMetrics.rowHeight : SidebarMetrics.childHeight), alignment: .leading)
                .padding(.horizontal, 10)
                .background(here ? theme.ink.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(here ? .isSelected : [])
    }
}

/// The link to some notes, which open in the column's place. The same glyph
/// wherever it is met: that is what tells it from a project's name.
struct NotesLinkRow: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let name: String
    let count: Int
    var people: [ServerParticipant] = []
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "note.text")
                    .font(.scaled(size: SidebarMetrics.glyph + 1))
                    .foregroundStyle(theme.inkSoft)
                    .frame(width: TypeScale.scaled(SidebarMetrics.glyph + 5))
                Text(name).font(.scaled(size: SidebarMetrics.row)).foregroundStyle(theme.ink).lineLimit(1)
                if !people.isEmpty {
                    AvatarStack(participants: people, serverBase: session.serverURL, size: SidebarMetrics.avatar, ring: theme.surfaceAlt, max: 2)
                        .fixedSize()
                }
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)").font(.scaled(size: SidebarMetrics.child)).monospacedDigit().foregroundStyle(theme.inkSoft)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: TypeScale.scaled(SidebarMetrics.rowHeight))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(count) \(session.localized("gardens.notes"))")
        .accessibilityAddTraits(.isButton)
    }
}

extension View {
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
            NoteFilingMenu(note: note)
            NoteTypeMenu(note: note)
            if note.isNote, !note.isPost {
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

/// Two spellings of one type are the same type.
func noteTypeKey(_ t: String) -> String { t.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
/// The two types folders give have a name in the reader's language; the others
/// are the member's own words.
func noteTypeLabel(_ t: String) -> String {
    switch noteTypeKey(t) {
    case "blog": L("note.type.blog")
    case "essay": L("note.type.essay")
    default: t
    }
}
/// What the member typed, as it is kept.
private func noteType(typed: String) -> String? {
    let t = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return t.isEmpty ? nil : ["blog", "essay"].first { noteTypeKey(noteTypeLabel($0)) == noteTypeKey(t) } ?? String(t.prefix(60))
}

/// No type, those in use, or a new one.
struct NoteTypeChoices: View {
    @Environment(GardensStore.self) private var gardens
    @Environment(SessionStore.self) private var session
    let current: String?
    let pick: (String?) -> Void
    let name: () -> Void

    var body: some View {
        let used = gardens.types, all = used + ["blog"].filter { b in !used.contains { noteTypeKey($0) == b } }
        choice(session.localized("note.type.none"), on: current == nil) { pick(nil) }
        ForEach(all, id: \.self) { t in choice(noteTypeLabel(t), on: current.map(noteTypeKey) == noteTypeKey(t)) { pick(t) } }
        Divider()
        Button(action: name) { Label(session.localized("note.type.new"), systemImage: "plus") }
    }

    private func choice(_ title: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { if on { Label(title, systemImage: "checkmark") } else { Text(title) } }
    }
}

/// What a note of the member's is.
struct NoteTypeMenu: View {
    @Environment(GardensStore.self) private var gardens
    @Environment(SessionStore.self) private var session
    let note: ServerGardenNote

    var body: some View {
        if gardens.hasTypes, note.isNote, note.owner_id == session.activeUserId {
            Menu {
                NoteTypeChoices(current: (gardens.note(note.owner_id, note.slug) ?? note).type,
                                pick: { t in Task { await gardens.setType(t, of: note) } },
                                name: { gardens.typing = note })
            } label: { Label(session.localized("note.type"), systemImage: "tag") }
        }
    }
}

/// Asks for the name of a new type.
struct NoteTypeName: ViewModifier {
    @Environment(SessionStore.self) private var session
    @Binding var shown: Bool
    let done: (String) -> Void
    @State private var typed = ""

    func body(content: Content) -> some View {
        content.alert(session.localized("note.type.new"), isPresented: $shown) {
            TextField(session.localized("note.type.new.hint"), text: $typed)
            Button(session.localized("common.save")) { if let t = noteType(typed: typed) { done(t) }; typed = "" }
            Button(session.localized("common.cancel"), role: .cancel) { typed = "" }
        }
    }
}

/// A blank page: a title, a text, and who will read it.
struct NewNoteSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(GardensStore.self) private var gardens
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(ProjectsStore.self) private var projects
    let garden: ServerGarden
    /// Filed there as it is kept.
    var project: Project?
    @State private var title = ""
    @State private var text = ""
    @State private var writable = false
    @State private var type: String?
    @State private var naming = false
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
                    Text(project?.name ?? gardens.label(for: garden)).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft).lineLimit(1)
                    if garden.mine, gardens.hasTypes {
                        Spacer(minLength: 8)
                        Menu { NoteTypeChoices(current: type, pick: { type = $0 }, name: { naming = true }) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "tag").font(.scaled(size: 12))
                                Text(type.map(noteTypeLabel) ?? session.localized("note.type")).lineLimit(1)
                                Image(systemName: "chevron.down").font(.scaled(size: 9, weight: .semibold))
                            }
                            .font(.scaled(size: 14)).foregroundStyle(theme.ink)
                            .padding(.horizontal, 11).frame(minHeight: 32)
                            .background(theme.surfaceAlt, in: Capsule()).contentShape(Capsule())
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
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
        .modifier(NoteTypeName(shown: $naming) { type = $0 })
        .onAppear { focus = .title; type = garden.mine ? gardens.writingType : nil }
    }

    private func save() {
        saving = true
        failed = false
        Task {
            let ok = await gardens.write(title: title, text: text, in: garden, writable: writable, project: project?.rawId, type: type)
            saving = false
            if ok, project != nil { await projects.load() }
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

extension View {
    /// A side column's list fades out before what stands at its foot (the
    /// search field, the app's sections), and never runs on behind it.
    func fadesAtFoot() -> some View {
        mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.90), .init(color: .clear, location: 1)],
                            startPoint: .top, endPoint: .bottom))
    }
}
