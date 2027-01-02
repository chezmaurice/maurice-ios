import SwiftUI

/// Runtime device idiom. iPad gets the system-toolbar chrome (so iPadOS 26 hosts
/// the window controls + sidebar toggle inline); iPhone keeps its custom header.
/// Idiom never changes at runtime, so it's safe to read once.
enum Platform {
    static let isPad: Bool = {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }()
}

struct ContentView: View {
    @Environment(SessionStore.self) private var session
    @Environment(ChatService.self) private var chat
    @Environment(MauriceStore.self) private var maurices
    @Environment(DomainsState.self) private var domains
    @Environment(ProjectsStore.self) private var projects
    @Environment(GardensStore.self) private var gardens
    @Environment(BudgetStore.self) private var budget
    @Environment(StoreStore.self) private var store
    @Environment(AIConsentStore.self) private var aiConsent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var hSize
    #endif

    @State private var isLoading = true
    // On iPhone the split view collapses to one column; default to the chat
    // (detail) and let the user reveal the sidebar, instead of being stuck on it.
    @State private var preferredColumn: NavigationSplitViewColumn = .detail
    /// Maurice was written to since a note was opened.
    @State private var talked = false
    // iPad/regular-width sidebar show/hide, driven by the toolbar's sidebar toggle.
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    // Bumped on acknowledge so `body` re-evaluates `needsDisclosure`.
    @State private var disclosureAck = false
    /// A sign-up link arrived while a household is paired (pendingAccessCode).
    @State private var showSignupLink = false
    /// Carnet, offered after a first reply while it is not on the device.
    @State private var carnetOffer = CarnetOffer()

    /// Show the connect disclosure once per server host for non-owner sessions.
    private var needsDisclosure: Bool {
        guard session.hasActiveSession,
              (session.activeDeviceUser?.role ?? "") != "admin",
              let host = session.serverHost else { return false }
        return !ConnectDisclosure.acknowledged(host)
    }

    /// On a phone, the note beside the conversation is in a sheet of its own.
    private var noteInSheet: Bool {
        #if os(iOS)
        hSize == .compact && chat.besideNote != nil
        #else
        false
        #endif
    }

    var body: some View {
        let theme = MauriceTheme.named(session.palette, colorScheme: colorScheme)
        let _ = disclosureAck // create the dependency so acknowledge re-renders

        Group {
            if !session.isPaired {
                PairingView()
            } else if !session.hasActiveSession {
                UserPickerView()
            } else if isLoading {
                HatLoader()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bg)
                .task {
                    // Hold the loader for at least 2s so the hat animation reads,
                    // running concurrently with the load — slower loads still show
                    // until they finish (total = max(loadTime, 2s)).
                    async let minHold: Void = Task.sleep(for: .seconds(2))
                    async let prefs: () = session.loadPreferences()
                    async let personas: () = maurices.load()
                    // The member's own row: a sign-in by avatar or PIN
                    // only had the household list, which has no username.
                    async let me: () = session.refreshActiveUser()
                    // The AI-provider question is answered before the chat
                    // shows, so nothing can be sent ahead of it.
                    async let consent: () = aiConsent.refresh(session)
                    await chat.onUserSwitch()
                    await prefs
                    await personas
                    await me
                    await consent
                    try? await minHold
                    isLoading = false
                    // Foyer badges are non-critical — refresh them in the
                    // background so they never delay showing the UI.
                    Task { await session.refreshFoyers() }
                }
            } else {
                NavigationSplitView(columnVisibility: $columnVisibility,
                                    preferredCompactColumn: $preferredColumn) {
                    SidebarView(onActivateConversation: showChat)
                        #if os(iOS)
                        // Ours heads the main pane (SidebarToggle): the
                        // system's sat against the themes button.
                        .toolbar(removing: .sidebarToggle)
                        #endif
                        #if os(macOS)
                        .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 560)
                        #endif
                } detail: {
                    // A note may fill the main pane; everything else is the chat.
                    Group {
                        if let s = projects.openScreen {
                            ScreenPage(screen: s, onOpenSidebar: { preferredColumn = .sidebar }, onToggleSidebar: toggleSidebar)
                                .id(s.id)
                        } else if let n = gardens.openNote {
                            NotePageView(note: n, onOpenSidebar: { preferredColumn = .sidebar }, onToggleSidebar: toggleSidebar)
                                .id(n.id)
                        } else {
                            ChatView(onOpenSidebar: { preferredColumn = .sidebar },
                                     onToggleSidebar: toggleSidebar)
                        }
                    }
                    #if os(iOS)
                    // Visibility-driven (not a conditional modifier) so it survives
                    // branch switches — a toolbar modifier inside a conditional
                    // branch can fail to apply. Hidden on iPhone (custom header);
                    // visible on iPad so the system hosts the window controls +
                    // sidebar toggle in a real bar.
                    .toolbar(Platform.isPad ? .visible : .hidden, for: .navigationBar)
                    #endif
                }
                #if os(iOS)
                .navigationSplitViewStyle(.balanced)
                #endif
                .task(id: projects.asked) { await openAskedProject() }
            }
        }
        .environment(\.mauriceTheme, theme)
        .preferredColorScheme(MauriceTheme.colorSchemeOverride(for: session.palette))
        // A sign-up link opened on a device that already has a Maurice: the
        // welcome screen as a sheet, which takes the code from there. (With
        // no Maurice yet, the welcome screen is the root and takes it itself.)
        .onChange(of: session.pendingAccessCode) { _, code in
            if code != nil, session.isPaired { showSignupLink = true }
        }
        .modifier(NoteDeletion(gardens: gardens, on: !noteInSheet))
        .modifier(ScreenGivesWay(projects: projects, gardens: gardens, chat: chat))
        .onAppear {
            gardens.onBeside = { [chat, projects] n in talked = false; projects.openScreen = nil; Task { await chat.openBeside(n) } }
            NotificationManager.shared.onProjectTap = { [session, projects] id, screen, tag in
                if let tag, tag != session.currentHouseholdId, session.households.contains(where: { $0.id == tag }) { session.switchHousehold(tag) }
                projects.asked = .init(project: id, screen: screen)
            }
            NotificationManager.shared.onSettingsTap = { [session, budget] page, tag in
                if let tag, tag != session.currentHouseholdId, session.households.contains(where: { $0.id == tag }) { session.switchHousehold(tag) }
                if page == "tools" { budget.openSettings(on: .tools) }
            }
            NotificationManager.shared.onProjectNews = { [projects] id in projects.screensMayHaveChanged(in: id) }
            gardens.onDeleted = { [chat] n in
                if chat.besideNote?.id == n.id { Task { await chat.closeBeside() } }
                Task { await chat.refreshAboutNote() }
            }
        }
        .onChange(of: gardens.backToColumn) { preferredColumn = .sidebar }
        // On a phone, a note opened from a list and closed goes back to the
        // list, for the next one; not when Maurice was spoken to meanwhile.
        .onChange(of: chat.besideNote == nil) { _, closed in
            if closed, gardens.column?.listsNotes == true, !talked { preferredColumn = .sidebar }
        }
        .sheet(isPresented: $showSignupLink) {
            PairingView(onPaired: { showSignupLink = false })
                .environment(session)
        }
        // The register of interventions: counted here, shown as an orange
        // dot on the way to Settings → My data (MyDataView.swift).
        .modifier(AccountEventsWatch())
        // The AI-provider question (AIConsentView): after sign-in, for every
        // role, until answered — and again when a provider appears that the
        // member's yes does not cover. Under the connect disclosure, which
        // comes first on a server someone else runs.
        .overlay {
            if session.hasActiveSession, !isLoading, aiConsent.showsProviderChoice {
                // A household born without a provider: chosen first.
                ProviderChoiceView()
                    .environment(\.mauriceTheme, theme)
                    .transition(.opacity)
            } else if session.hasActiveSession, !isLoading, aiConsent.showsQuestion {
                AIConsentView()
                    .environment(\.mauriceTheme, theme)
                    .transition(.opacity)
            }
        }
        // Blocking connect disclosure (once per non-owned server host). Sits over
        // everything; "Cancel" disconnects.
        .overlay {
            if needsDisclosure, let host = session.serverHost {
                ConnectDisclosureOverlay(
                    onAccept: { ConnectDisclosure.acknowledge(host); disclosureAck.toggle() },
                    onCancel: { session.unpair() }
                )
            }
        }
        // These sheets hang outside the theme's environment above, so each is
        // handed the theme again: without it they drew in the default (light)
        // palette under a dark window, and their "Done" — ink on the system's
        // dark sheet chrome — could not be seen on the Mac.
        .sheet(isPresented: listBinding) {
            DomainsListSheet(onOpen: showChat)
                .environment(\.mauriceTheme, theme)
        }
        .sheet(item: Bindable(gardens).writingIn) { g in
            NewNoteSheet(garden: g, project: projects.project(gardens.writingFor)).environment(session).environment(gardens).environment(projects).environment(\.mauriceTheme, theme)
        }
        .sheet(isPresented: Bindable(projects).showList) {
            ProjectsListSheet(onOpen: showChat).environment(\.mauriceTheme, theme)
        }
        .sheet(item: Bindable(projects).page) { p in
            ProjectSheet(project: p, onOpen: showChat).environment(\.mauriceTheme, theme)
        }
        .sheet(item: Bindable(projects).draft) { p in
            ProjectEditor(draft: p, session: session) { saved in
                // Its page follows, once this sheet is gone.
                Task { try? await Task.sleep(for: .seconds(0.45)); projects.page = saved }
            }
            .environment(\.mauriceTheme, theme)
        }
        .sheet(isPresented: briefBinding) {
            if let domain = domains.briefFor {
                DomainBriefSheet(maurice: domain, onOpen: showChat)
                    .environment(\.mauriceTheme, theme)
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: editorBinding) { editorView.environment(\.mauriceTheme, theme) }
        #else
        .sheet(isPresented: editorBinding) { editorView.environment(\.mauriceTheme, theme) }
        #endif
        .onChange(of: session.hasActiveSession) {
            isLoading = true
        }
        // Switching to another logged-in household reloads its data via the
        // loader (onUserSwitch). A no-session household just shows the picker.
        .onChange(of: session.currentHouseholdId) {
            if session.hasActiveSession { isLoading = true }
        }
        .onChange(of: scenePhase) {
            chat.appActive = (scenePhase == .active)
            if scenePhase == .active { showChatForSharedPage(); carnetOffer.recheck() }
            if scenePhase == .active, session.hasActiveSession {
                Task { await budget.refresh(session) }
                // A provider added while the app was away is asked about.
                Task { await aiConsent.refresh(session) }
                // A model offered or withdrawn while the app was away: the
                // pill and its menu follow (they are shown only with a choice).
                Task { await maurices.refreshModels() }
                Task { await projects.load() }
            }
        }
        #if os(iOS)
        .onChange(of: ShareArrivals.shared.token) { showChatForSharedPage() }
        #endif
        // A conversation opened from outside — Carnet's Maurice button, a kept
        // note's link, a notification: the chat comes forward, as for a share.
        .onChange(of: chat.revealed) {
            gardens.openNote = nil
            showChat()
        }
        // The budget ring: read for whoever is signed in, and again after every
        // turn, which is what spends it — crossing 20, 10 or 5 % raises a toast.
        .task(id: session.hasActiveSession ? session.activeUserId : nil) {
            if session.hasActiveSession {
                await budget.refresh(session)
                await aiConsent.refresh(session)
                await store.refresh(session)
            }
        }
        .onChange(of: chat.isStreaming) { was, now in
            if now { talked = true }
            if was && !now { Task { await budget.refresh(session) } }
            // Carnet is offered once Maurice has answered — not at install —
            // and steps aside when the next message leaves.
            if was && !now {
                carnetOffer.turnEnded(replied: chat.error == nil && chat.messages.last?.role == "assistant")
            } else if now {
                carnetOffer.later()
            }
        }
        .overlay(alignment: .top) {
            if session.hasActiveSession, !isLoading, let percent = budget.alert {
                BudgetToast(percent: percent)
                    .padding(.top, 8).padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if session.hasActiveSession, !isLoading, carnetOffer.visible {
                CarnetOfferToast(offer: carnetOffer)
                    .padding(.top, 8).padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.2), value: budget.alert)
        .animation(.spring(duration: 0.4, bounce: 0.2), value: carnetOffer.visible)
        // The ring and the toast both lead here: Settings, opened on Budget.
        .sheet(isPresented: budgetSettingsBinding) {
            SettingsView(initialPane: budget.settingsPage)
                .environment(session)
                .environment(budget)
                .environment(store)
                .environment(\.mauriceTheme, theme)
        }
    }

    /// A notification's project, in the side column, and its screen when it has
    /// one. Another household is loaded first: this view goes, and comes back.
    private func openAskedProject() async {
        guard let asked = projects.asked else { return }
        try? await Task.sleep(for: .seconds(0.3))
        guard !Task.isCancelled else { return }
        await projects.load(for: "\(session.currentHouseholdId ?? "")/\(session.activeUserId ?? "")")
        let title: String? = if let screen = asked.screen { await projects.title(of: screen, in: asked.project) } else { nil }
        guard !Task.isCancelled else { return }
        projects.page = nil; projects.showList = false
        if projects.project(asked.project) != nil {
            gardens.openNote = nil
            gardens.column = .project(asked.project)
            // Taken down first: the one already there shows what it was.
            projects.openScreen = nil
            if let screen = asked.screen, let title {
                try? await Task.sleep(for: .seconds(0.05))
                projects.openScreen = .init(project: asked.project, slug: screen, title: title)
                preferredColumn = .detail
            } else { preferredColumn = .sidebar }
        }
        projects.asked = nil
    }

    private func showChat() {
        projects.openScreen = nil
        preferredColumn = .detail
    }

    private var budgetSettingsBinding: Binding<Bool> {
        Binding(get: { budget.showSettings }, set: { budget.showSettings = $0 })
    }

    /// A page shared from another app waits for the composer, which takes it
    /// when it appears: bring the chat forward — out of an open garden, or
    /// from behind the list on a phone.
    private func showChatForSharedPage() {
        #if os(iOS)
        guard ShareInbox.hasPending else { return }
        gardens.openNote = nil
        showChat()
        #endif
    }

    /// The toolbar's sidebar toggle. When collapsed (compact — a narrow/tiled
    /// window the split view shows as a stack), reveal the list via the compact
    /// column; when expanded (regular), show/hide the sidebar column.
    private func toggleSidebar() {
        #if os(iOS)
        if hSize == .compact {
            preferredColumn = (preferredColumn == .sidebar) ? .detail : .sidebar
            return
        }
        #endif
        // `.automatic` needs no case of its own: it equals `.detailOnly` where
        // the system hides the column (an iPad held upright).
        withAnimation { columnVisibility = columnVisibility == .detailOnly ? .doubleColumn : .detailOnly }
    }

    private var listBinding: Binding<Bool> {
        Binding(get: { domains.showList }, set: { domains.showList = $0 })
    }
    private var briefBinding: Binding<Bool> {
        Binding(get: { domains.briefFor != nil }, set: { if !$0 { domains.briefFor = nil } })
    }
    private var editorBinding: Binding<Bool> {
        Binding(get: { domains.draft != nil }, set: { if !$0 { domains.closeEditor() } })
    }

    @ViewBuilder
    private var editorView: some View {
        if let draft = domains.draft {
            DomainEditor(draft: draft, isEdit: domains.draftIsEdit, session: session)
        }
    }
}

// MARK: - Connect disclosure (shown once per non-owned server host)

/// Per-host acknowledgment of the "before you connect" disclosure (local only).
enum ConnectDisclosure {
    private static func key(_ host: String) -> String { "maurice.connect_disclosure.\(host)" }
    static func acknowledged(_ host: String) -> Bool { UserDefaults.standard.bool(forKey: key(host)) }
    static func acknowledge(_ host: String) { UserDefaults.standard.set(true, forKey: key(host)) }
}

/// Blocking modal a non-owner must acknowledge before entering a server they
/// don't operate. "Cancel" disconnects. Copy follows the safety spec, except
/// that it no longer says the operator cannot read a member's data: whoever
/// runs the Maurice can step into an account, and the member is told.
struct ConnectDisclosureOverlay: View {
    @Environment(SessionStore.self) private var session
    var onAccept: () -> Void
    var onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Text(session.localized("connect.disclosure.title")).font(.title2).bold()
                Text(session.localized("connect.disclosure.intro"))
                VStack(alignment: .leading, spacing: 10) {
                    bullet(session.localized("connect.disclosure.operator"))
                    bullet(session.localized("connect.disclosure.rooms"))
                    bullet(session.localized("connect.disclosure.private"))
                    bullet(session.localized("connect.disclosure.safety"))
                }
                Text(session.localized("connect.disclosure.warning"))
                    .bold()
                HStack(spacing: 12) {
                    Button(session.localized("connect.disclosure.cancel"), role: .cancel, action: onCancel)
                        .glassBorderedButton()
                    Spacer()
                    Button(session.localized("connect.disclosure.accept"), action: onAccept)
                        .glassProminentButton()
                }
                .padding(.top, 4)
            }
            .padding(28)
            .frame(maxWidth: 460)
            .background(RoundedRectangle(cornerRadius: 18).fill(.regularMaterial))
            .shadow(radius: 24)
            .padding(24)
        }
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
            Text(s)
        }
    }
}

#if os(iOS)
/// iPad: shows and hides the side column, from the left of the main pane's
/// bar, whatever that pane holds.
struct SidebarToggle: View {
    @Environment(\.mauriceTheme) private var theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "sidebar.leading")
                .font(.scaled(size: 17, weight: .medium))
                .foregroundStyle(theme.inkSoft)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassControl(theme, in: Circle())
        .help(L("sidebar.toggle"))
        .accessibilityLabel(L("sidebar.toggle"))
    }
}
#endif

/// A project's screen gives way to whatever is opened after it.
private struct ScreenGivesWay: ViewModifier {
    let projects: ProjectsStore
    let gardens: GardensStore
    let chat: ChatService
    func body(content: Content) -> some View {
        content
            .onChange(of: gardens.openNote?.id) { _, now in if now != nil { projects.openScreen = nil } }
            .onChange(of: chat.activeConversationId) { projects.openScreen = nil }
    }
}
