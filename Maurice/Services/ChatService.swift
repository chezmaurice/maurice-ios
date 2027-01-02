import SwiftUI
import UserNotifications
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Turn Activity

/// One kind of work a turn did: a tool, and how many times it ran.
///
/// The tool's own name is kept rather than a label, so the row can name it in
/// the tense it is in — running or done — and follow a language change.
struct ToolStep: Identifiable, Equatable {
    let tool: String
    var count = 1
    var running = true
    /// Steps are folded by tool, so the name identifies the row.
    var id: String { tool }

    /// What a member sees for a tool in the drawer: the place it works in. One
    /// of a server the app does not know goes by the server's own name.
    private static func label(for tool: String) -> String {
        let place = Place.of(tool: tool)
        guard place == .other else { return Place.line([place]) }
        return L("chat.activity.usedTool", tool.components(separatedBy: "__").first ?? tool)
    }

    /// One step per place, in the order the turn first went there.
    static func byPlace(_ steps: [ToolStep]) -> [ToolStep] {
        var out: [ToolStep] = []
        for step in steps {
            if let i = out.firstIndex(where: { label(for: $0.tool) == label(for: step.tool) }) {
                out[i].count += step.count
                out[i].running = out[i].running || step.running
            } else { out.append(step) }
        }
        return out
    }

    /// The label, with the count when it ran more than once.
    var name: String {
        let label = Self.label(for: tool)
        return count > 1 ? "\(label) ×\(count)" : label
    }
}

/// Everything a turn has done so far, folded small enough to draw on one line.
///
/// Each call used to replace a single label and clear it on the way out, so a
/// turn that searched three times and read two notes flashed five labels under
/// the reply, one after the other. Here they accumulate: the same tool twice is
/// one step with a count, and the line lives from the start of the turn to its
/// end instead of blinking in and out between calls.
struct TurnActivity: Equatable {
    var steps: [ToolStep] = []
    /// Thinking, or reconnecting: a passing state of the turn, not a tool call.
    var phase: String? = nil
    var startedAt: Date? = nil
    /// Set when the turn ends — what freezes the counter on the kept recap.
    var endedAt: Date? = nil

    /// Whether there is anything to draw (an empty activity draws nothing and
    /// the bare streaming dots take over).
    var isVisible: Bool { !steps.isEmpty || phase != nil }
    var isRunning: Bool { endedAt == nil }
    var calls: Int { steps.reduce(0) { $0 + $1.count } }
    var elapsed: TimeInterval {
        guard let startedAt else { return 0 }
        return (endedAt ?? Date()).timeIntervalSince(startedAt)
    }

    /// A tool started: a step of its own, or one more call of a step we have.
    mutating func begin(_ tool: String) {
        phase = nil
        if startedAt == nil { startedAt = Date() }
        if let i = steps.firstIndex(where: { $0.tool == tool }) {
            steps[i].count += 1
            steps[i].running = true
        } else {
            steps.append(ToolStep(tool: tool))
        }
    }

    mutating func end(_ tool: String?) {
        guard let tool else {
            for i in steps.indices { steps[i].running = false }
            return
        }
        if let i = steps.firstIndex(where: { $0.tool == tool }) { steps[i].running = false }
    }

    /// A re-attached stream reports the tool running right now. It was counted
    /// before the connection dropped, so it is marked running, not counted again.
    mutating func resume(_ tool: String?) {
        phase = nil
        end(nil)
        guard let tool else { return }
        if let i = steps.firstIndex(where: { $0.tool == tool }) { steps[i].running = true }
        else { steps.append(ToolStep(tool: tool)) }
    }

    /// The turn is over: the counter stops and nothing is left running.
    mutating func finish() {
        phase = nil
        end(nil)
        endedAt = Date()
    }
}

// MARK: - Chat Service

@Observable @MainActor
final class ChatService {
    let session: SessionStore

    var conversations: [ServerConversation] = []
    /// Whether the list was read since this member is here: nil until it
    /// answers, false when it could not. The greeting waits for it a moment.
    private(set) var listRead: Bool?
    /// Whether more (older) conversations remain to page in via infinite scroll.
    var hasMoreConversations = true
    private var isLoadingMoreConversations = false
    private let conversationsPageSize = 40
    var activeConversationId: String?
    /// The thread's current/armed Maurice (what ➤ summons; nil = everyday).
    /// Sticky within a thread, reset to everyday on a new conversation.
    var currentMauriceId: String?

    /// The Maurice a brand-new conversation arms by default — the last one the
    /// user actually sent to. Persisted per household so the choice survives
    /// relaunches and household switches. nil = everyday. The user "switches"
    /// simply by sending to a different Maurice from the picker.
    private var defaultMauriceKey: String {
        "maurice.defaultMaurice.\(session.currentHouseholdId ?? "_")"
    }
    var defaultMauriceId: String? {
        get { UserDefaults.standard.string(forKey: defaultMauriceKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultMauriceKey) }
    }
    var messages: [ServerMessage] = []
    var isStreaming = false
    /// Full text received so far from the server.
    var streamingText = ""
    /// Structured tool results received so far this turn — rendered beside the
    /// streaming prose and carried onto the finished message.
    var streamingData: [DataBlock] = []
    /// Cost of the turn being streamed, once the server reports it (just before
    /// `done`). Carried onto the finished message.
    var streamingUsage: TurnUsage?
    var isGeneratingImage = false
    /// A reply whose turn has ended while the thread was still typing it out.
    /// Its message is already in `messages`; the streaming row goes on drawing
    /// it until the reveal reaches the end (`finishReveal`), so the last lines
    /// type out like the rest instead of dropping in at once.
    struct FinishingReply {
        let id: String
        let conversationId: String
        let text: String
        let blocks: [DataBlock]
        let activity: TurnActivity
    }
    var finishing: FinishingReply?
    /// Counts the turns followed: the streaming row starts afresh with each.
    var turnSerial = 0
    /// What the turn being streamed is doing — one growing line rather than a
    /// label that flickers with every call (see `TurnActivity`).
    var activity = TurnActivity()
    /// The activity of finished turns, by message id: the collapsed recap that
    /// stays under the reply. Session-lived — the server does not persist the
    /// trail, so a thread reloaded from scratch shows its sources and no recap.
    var toolTrails: [String: TurnActivity] = [:]
    /// A refusal or a lost reply: stays until tapped or the next send.
    var error: String?
    /// A network hiccup on a background load (list, thread, room action): shown
    /// quietly, cleared by the next request that goes through.
    var notice: String?

    /// The household on screen did not answer when last asked, while another
    /// one did (SessionStore.silentHouseholds).
    var householdSilent: Bool {
        session.currentHouseholdId.map { session.silentHouseholds.contains($0) } ?? false
    }

    /// Route a failure to the right surface: the network not answering is a
    /// notice, anything the server actually said is an error.
    private func report(_ e: Error) {
        if Self.isNetworkError(e) {
            notice = L("chat.notice.network")
        } else if e is DecodingError {
            // Not JSON (a proxy's error page) or not the shape expected:
            // Foundation's sentence about it tells the member nothing.
            error = L("chat.error.unreadable")
        } else {
            error = e.localizedDescription
        }
    }

    // ── Rooms ───────────────────────────────────────────────────
    /// Participants of the active room (the owner alone for a 1:1 chat).
    var participants: [ServerParticipant] = []
    /// The lines of the active room's thread that are not messages: an item
    /// put on the table or taken off, someone joining or leaving.
    var roomEvents: [ServerRoomEvent] = []
    /// The room's table as the socket last told it — the composer follows it.
    /// Nil until the socket says something.
    var roomTable: [ServerTableEntry]?
    /// The documents written beside the active conversation, without their
    /// text. Nil when the household's server knows nothing of documents.
    var documents: [ServerDocument]?
    /// The document shown beside the thread, when one is open.
    var shownDocumentId: String? {
        didSet { if shownDocumentId != nil { besideNote = nil } }
    }
    /// The note this conversation is about. Nil when the household's server
    /// knows nothing of that.
    var aboutNote: ServerNoteState?
    /// The note shown beside the thread — read there, whether or not the
    /// conversation is about it yet: the first request makes it so.
    var besideNote: ServerGardenNote? {
        didSet { if besideNote != nil { shownDocumentId = nil } else { freshNoteChange = nil } }
    }
    /// The member may write in it, so Maurice may on their word.
    var besideWritable = true
    /// The change Maurice has just made in it: marked in the text until the
    /// note is closed.
    var freshNoteChange: String?
    /// The conversation left when a note was opened from the list: closing the
    /// note without asking anything returns there.
    private var beforeNote: String?
    /// Household roster, for the "add member" picker.
    var roster: [ServerUser] = []
    /// The active conversation's server lets a member change their messages.
    private var messageChanges = false
    /// Someone summoned Maurice and his reply hasn't landed — shown to observers
    /// who didn't send the summoning message themselves.
    var pendingSummon = false

    /// True when more than one human shares the room (drives @claude summoning
    /// and author-labelled message rows).
    var isRoom: Bool { participants.count > 1 }
    var participantsById: [String: ServerParticipant] {
        Dictionary(participants.map { ($0.member_id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var socket: RoomSocket?
    /// Global per-user channel (new conversations + activity), open across rooms.
    private var userSocket: UserSocket?
    /// Conversations with unread activity since last viewed — sidebar dots.
    var unread: Set<String> = []
    /// Per conversation, what it offers to keep in the garden — set by the
    /// `suggestions` event and by the drawer; the list row answers until then.
    var suggestionCounts: [String: SuggestionCount] = [:]
    /// Bumped when a turn adds an offer: the header's mark pulses once on it.
    var suggestionPulse: [String: Int] = [:]
    /// Whether the app is frontmost/active (set from scenePhase); when false we
    /// notify even for the conversation you "have open". Coming back to the
    /// front is also the moment to pick up what the suspension broke.
    var appActive = true {
        didSet {
            guard appActive != oldValue else { return }
            if appActive {
                Task { await didBecomeActive() }
            } else {
                wentInactiveAt = Date()
            }
        }
    }
    /// When the app last left the front, to tell a glance at the app switcher
    /// from a suspension that killed every connection.
    private var wentInactiveAt: Date?
    /// The pending re-read of the list after a change made elsewhere.
    private var listReload: Task<Void, Never>?
    /// A conversation to open after a household switch (from a cross-household
    /// notification tap), once that household's list has loaded.
    private var pendingOpenConversation: String?
    /// A member's conversations are being loaded, the first one not open yet.
    private var switching = false
    /// Server-confirmed message ids, so live WS echoes don't double-render.
    private var knownIds: Set<String> = []
    /// The in-flight turn follower, so ⏹ Stop can tear it down. nil when no
    /// generation is being followed.
    private var streamTask: Task<TurnOutcome, Never>?
    /// The consumer of the stream currently feeding `streamTask` — cancelled
    /// on its own to force a re-attach without abandoning the turn.
    private var pumpTask: Task<StreamEvent?, Error>?
    /// The turn we started (or picked up) and have not yet seen the end of.
    /// Outlives `streamTask`: when the follower gave up while the app was
    /// away, a return to the front tries again from here.
    private var followedTurn: (convoId: String, startedAt: Date)?
    /// The stream being followed opened on a `resume` of a turn already over.
    private var resumedFinished = false
    /// Counts the followers started: the last one owns `isStreaming` and the
    /// streamed text. One that ends after a newer one began touches nothing —
    /// two followers once ran side by side, ⏹ reached only the second, and
    /// the composer stayed on its stop button for good.
    private var followSerial = 0
    /// A first question is waiting for its conversation to be created: the
    /// composer is busy, and nothing is being followed yet.
    private var opening = false
    /// ⏹ was pressed during that wait: the question is not sent.
    private var openingStopped = false
    /// The member's last question for as long as the server has not been seen
    /// to hold it: its request may never have arrived. Played again, it is
    /// sent — not "answered again", which would be answering nothing.
    private var unsent: UnsentQuestion?

    private struct UnsentQuestion {
        let convoId: String
        /// The copy shown in the thread, under its local id.
        let message: ServerMessage
        let text: String
        let images: [Data]
        let links: [ServerLinkCard]
        /// The server's messages known when it was sent: a message of the
        /// member's that is not among them is this question, arrived.
        let before: Set<String>
    }
    /// The conversation `messages` actually holds, as opposed to the one merely
    /// selected. Anything destructive has to key off this, not off emptiness.
    private var messagesLoadedFor: String?

    private var api: APIClient? {
        guard let url = session.serverURL else { return nil }
        return APIClient(baseURL: url)
    }

    private var token: String? { session.tokenForActiveUser }

    init(session: SessionStore) {
        self.session = session
    }

    // MARK: - Conversations

    var activeConversation: ServerConversation? {
        conversations.first { $0.id == activeConversationId }
    }

    // ── Received from another household (specs/cross-household-share.md, E)

    /// Conversations read as read-only by their detail, with the household
    /// they came from ("" when the server did not name it).
    private var receivedFrom: [String: String] = [:]

    /// The open conversation, when it came from another household with an
    /// entry given here: nothing can be written in it. Its household's name,
    /// "" when unnamed; nil for an ordinary conversation.
    var activeReceivedFrom: String? {
        guard let id = activeConversationId else { return nil }
        if let known = receivedFrom[id] { return known }
        guard let row = activeConversation, row.read_only == true else { return nil }
        return row.imported_from ?? ""
    }

    /// « Nouvelle conversation à partir de celle-ci »: a new conversation held
    /// from the same entry, its fiche in context — what Carnet's Maurice
    /// button opens (POST /api/conversations `{entry}`). Without an entry the
    /// server lets this member hold it from, a plain new conversation.
    func startFromReceived() async {
        let entryRef = activeEntry?.ref ?? activeConversation?.entry_ref
        guard let api, let token, let entryRef else {
            await startNewConversation()
            await createConversation(force: true)
            return
        }
        struct FromEntry: Encodable { let entry: String }
        do {
            let convo: ServerConversation = try await api.post(
                "/api/conversations", body: FromEntry(entry: entryRef), token: token)
            await startNewConversation()
            if !conversations.contains(where: { $0.id == convo.id }) {
                conversations.insert(convo, at: 0)
            }
            await selectConversation(convo.id)
        } catch {
            report(error)
        }
    }

    // ── Domain proposals (the list's section "Proposals") ─────────
    /// The member's open proposals and the settled ones, read from the server
    /// when the conversations load and when the list of domains opens. They
    /// live in that list — no conversation carries them any more.
    var openProposals: [DomainProposal] = []
    var settledProposals: [DomainProposal] = []
    var proposalsTotalConversations = 0
    /// Proposals made since the member last opened the list: the badge on
    /// the button that opens it, and the only sign they get.
    var proposalsUnseen = 0

    /// Refresh the proposals; cheap, one GET.
    func loadProposals() async {
        guard let api, let token else { return }
        do {
            let res: DomainProposalsResponse = try await api.get("/api/domains/proposals", token: token)
            if res.proposals != openProposals { openProposals = res.proposals }
            let settled = res.settled ?? []
            if settled != settledProposals { settledProposals = settled }
            proposalsTotalConversations = res.total_conversations
            proposalsUnseen = res.unseen ?? 0
        } catch {
            // A list that fails to load shows no proposals; nothing more.
        }
    }

    /// The member opened the list: the badge goes. The rows keep their "new"
    /// mark until the list is read again.
    func markProposalsSeen() async {
        guard let api, let token, proposalsUnseen > 0 else { return }
        let res: DomainProposalCounts? = try? await api.post("/api/domains/proposals/seen", body: ["": ""], token: token)
        if let res { proposalsUnseen = res.unseen }
    }

    /// The member's word on one or several proposals, in one request.
    func applyProposals(_ items: [DomainProposalApplyItem]) async -> DomainProposalApplyResult? {
        guard let api, let token else { return nil }
        struct Body: Encodable { let items: [DomainProposalApplyItem] }
        do {
            let res: DomainProposalApplyResult = try await api.post("/api/domains/proposals/apply", body: Body(items: items), token: token)
            await loadProposals()
            // An adoption binds conversations: the sidebar's rows moved.
            if !res.adopted.isEmpty { await loadConversations() }
            return res
        } catch {
            report(error)
            return nil
        }
    }

    /// A proposal with everything it holds.
    func proposalDetail(_ id: String) async -> DomainProposalDetail? {
        guard let api, let token else { return nil }
        let res: DomainProposalEnvelope? = try? await api.get("/api/domains/proposals/\(id)", token: token)
        return res?.proposal
    }

    /// Come back on a proposal that was put away.
    func restoreProposal(_ id: String) async -> Bool {
        guard let api, let token else { return false }
        let res: DomainProposalEnvelope? = try? await api.post("/api/domains/proposals/\(id)/restore", body: ["": ""], token: token)
        await loadProposals()
        return res != nil
    }

    /// Several open proposals into one.
    func mergeProposals(_ ids: [String], name: String?) async -> Bool {
        guard let api, let token else { return false }
        struct Body: Encodable { let ids: [String]; let name: String? }
        struct Res: Decodable { let from: [String] }
        let res: Res? = try? await api.post("/api/domains/proposals/merge", body: Body(ids: ids, name: name), token: token)
        await loadProposals()
        return res != nil
    }

    /// Cut a part out of a proposal: the part becomes a proposal of its own.
    func splitProposal(_ id: String, part: DomainProposalSplitPart) async -> Bool {
        guard let api, let token else { return false }
        struct Body: Encodable { let parts: [DomainProposalSplitPart] }
        struct Res: Decodable { let left: Int }
        let res: Res? = try? await api.post("/api/domains/proposals/\(id)/split", body: Body(parts: [part]), token: token)
        await loadProposals()
        return res != nil
    }

    // ── A conversation and its domain ─────────────────────────────
    /// Bind a conversation to a domain of the member's, or take it out of
    /// one (`nil`). A conversation the member takes out is never filed again
    /// by the night.
    @discardableResult
    func setDomain(_ domainId: String?, forConversation id: String) async -> Bool {
        guard let api, let token else { return false }
        struct Body: Encodable {
            let maurice_id: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(maurice_id, forKey: .maurice_id)   // an explicit null takes it out
            }
            enum CodingKeys: String, CodingKey { case maurice_id }
        }
        do {
            let _: OkResponse = try await api.patch("/api/conversations/\(id)/maurice", body: Body(maurice_id: domainId), token: token)
            if let i = conversations.firstIndex(where: { $0.id == id }) {
                conversations[i].maurice_id = domainId
                conversations[i].maurice_bound_by = nil
            }
            if id == activeConversationId { currentMauriceId = domainId }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// File a conversation in a project of the member's, or in none (`nil`).
    @discardableResult
    func setProject(_ projectId: String?, forConversation id: String) async -> Bool {
        guard let api, let token else { return false }
        struct Body: Encodable {
            let project_id: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(project_id, forKey: .project_id)   // an explicit null takes it out
            }
            enum CodingKeys: String, CodingKey { case project_id }
        }
        do {
            let _: OkResponse = try await api.patch("/api/conversations/\(id)/project", body: Body(project_id: projectId), token: token)
            if let i = conversations.firstIndex(where: { $0.id == id }) { conversations[i].project_id = projectId }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// What is bound to a domain; `autoOnly` for what the night filed.
    func domainConversations(_ domainId: String, autoOnly: Bool = false) async -> DomainConversations? {
        guard let api, let token else { return nil }
        return try? await api.get("/api/domains/\(domainId)/conversations?limit=100\(autoOnly ? "&auto=1" : "")", token: token)
    }

    // ── Search ──────────────────────────────────────────────────
    /// What the sidebar search box holds; empty = the plain list.
    var searchQuery = ""
    /// Hits for `searchQuery`, in the server's rank order.
    var searchResults: [ConversationSearchHit] = []
    var isSearching = false
    private var searchTask: Task<Void, Never>?

    /// Full-text search over the member's own rooms (messages + titles). Debounced:
    /// a keystroke cancels the request the previous one was about to make.
    func searchConversations(_ q: String) {
        searchQuery = q
        searchTask?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { searchResults = []; isSearching = false; return }
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let api, let token else { return }
            let qs = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? trimmed
            let res: ConversationSearchResponse? = try? await api.get(
                "/api/conversations/search?q=\(qs)&limit=40", token: token)
            guard !Task.isCancelled, let res, res.q == trimmed else { return }
            searchResults = res.results
            isSearching = false
        }
    }

    func clearSearch() {
        searchTask?.cancel()
        searchQuery = ""; searchResults = []; isSearching = false
    }

    func loadConversations(keepingOlder: Bool = false) async {
        guard let api, let token else { return }
        do {
            var page: [ServerConversation] = try await api.get(
                "/api/conversations?limit=\(conversationsPageSize)", token: token)
            let full = page.count >= conversationsPageSize
            // Re-read because one conversation changed elsewhere: the rows
            // already here that the page does not name stay, so a list
            // scrolled far down is not cut back to its first page under the
            // reader — the one a new conversation pushed off the page
            // included. One deleted elsewhere goes by its own event.
            if keepingOlder, full {
                let fresh = Set(page.map(\.id))
                page += conversations.filter { !fresh.contains($0.id) }
            }
            // Assign only what changed: the list is re-read on every socket
            // reconnect, and replacing it wholesale re-rendered the sidebar
            // and the header for nothing (the flashes of 20 September 2026).
            if !Self.sameList(conversations, page) { conversations = page }
            listRead = true
            // The page is read after any event it could answer for: its counts
            // are the fresher ones. A live count kept from before — an event
            // heard before the app slept, a decision made on another device
            // while the socket was down — would otherwise hide what waits.
            for c in page { suggestionCounts[c.id] = nil }
            notice = nil
            hasMoreConversations = full
            // What the server says is unread (a conversation Maurice opened and
            // you have not opened yet) shows its dot from a cold start too.
            for c in page where c.unread == true { unread.insert(c.id) }
            // What the night proposed since: the badge on the domains button.
            await loadProposals()
        } catch {
            if listRead == nil { listRead = false }
            report(error)
        }
        connectUserSocket()
    }

    /// The member's pace, for the greeting. Nil while the list is not known.
    func pace(now: Date = Date()) -> Greeting.Pace? {
        guard listRead == true else { return nil }
        // What Maurice opened on his own, or came from elsewhere, is not their writing.
        let begun = conversations.filter { $0.message_count != 0 && $0.id != activeConversationId }
        let theirs = begun.filter { $0.opened_by != "maurice" && $0.origin == nil && $0.imported_from == nil }
        let alone = theirs.filter { ($0.participants?.count ?? 1) <= 1 }
        func latest(_ of: [ServerConversation]) -> Date? { of.compactMap { parseServerDate($0.last_message_at ?? $0.updated_at) }.max() }
        return Greeting.Pace(first: begun.isEmpty, last: latest(theirs), lastAlone: latest(alone),
                             today: alone.filter { parseServerDate($0.created_at).map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false }.count)
    }

    /// Page in the next batch of older conversations (infinite scroll). Keyset
    /// cursor = the last loaded row's (updated_at, id); appends, deduping by id.
    func loadMoreConversations() async {
        guard let api, let token,
              hasMoreConversations, !isLoadingMoreConversations,
              let last = conversations.last else { return }
        isLoadingMoreConversations = true
        defer { isLoadingMoreConversations = false }
        func enc(_ s: String) -> String {
            s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
        }
        let path = "/api/conversations?limit=\(conversationsPageSize)"
            + "&before_at=\(enc(last.updated_at))&before_id=\(enc(last.id))"
        do {
            let page: [ServerConversation] = try await api.get(path, token: token)
            let known = Set(conversations.map(\.id))
            conversations.append(contentsOf: page.filter { !known.contains($0.id) })
            hasMoreConversations = page.count >= conversationsPageSize
            for c in page where c.unread == true { unread.insert(c.id) }
        } catch {
            // Leave hasMore true so a later scroll retries; surface nothing intrusive.
        }
    }

    func selectConversation(_ id: String) async {
        // The note in view was the other conversation's.
        if id != activeConversationId { besideNote = nil; beforeNote = nil; aboutNote = nil }
        activeConversationId = id
        messagesLoadedFor = nil
        unread.remove(id)
        await loadMessages(for: id)
        // What it offers to keep, from the server: the header's mark must not
        // depend on an event this device may never have heard.
        Task { await refreshSuggestionCount(id) }
        // The thread's armed Maurice = its current maurice_id (sticky in-thread).
        currentMauriceId = activeConversation?.maurice_id
        // Mark read on the server so the foyer unread roll-up reflects it.
        if let api, let token {
            let _: OkResponse? = try? await api.post("/api/conversations/\(id)/read", body: ["":""], token: token)
        }
    }

    /// Open a conversation where Maurice was just asked something from another
    /// page, and follow his answer as if it had been asked here.
    func openAnswering(_ id: String) async {
        await loadConversations(keepingOlder: true)
        await selectConversation(id)
        guard id == activeConversationId, messages.last?.role == "user", let api, let token else { return }
        await followTurn(convoId: id, api: api, token: token, open: nil)
    }

    // ── Global per-user channel ─────────────────────────────────

    /// Open the global socket once for the active user (idempotent), and ask for
    /// notification permission the first time.
    private func connectUserSocket() {
        guard let url = session.serverURL, let token else { return }
        NotificationManager.shared.requestAuthorizationOnce()
        NotificationManager.shared.onTap = { [weak self] id, tag in
            // The tap that launched the app: it is the one to open first, not a
            // second one opened over the first.
            if let self, self.switching, tag == nil || tag == self.session.currentHouseholdId { self.pendingOpenConversation = id; return }
            Task { @MainActor in await self?.openFromNotification(id, household: tag) }
        }
        NotificationManager.shared.onEntryTap = { [weak self] ref, tag in
            Task { @MainActor in self?.openEntryFromNotification(ref, household: tag) }
        }
        // Upload this device's APNs token for the active user (now or when it
        // arrives) so the server can push when the app is backgrounded.
        NotificationManager.shared.onDeviceToken = { [weak self] token in
            Task { @MainActor in await self?.uploadDeviceToken(token) }
        }
        if let token = NotificationManager.shared.deviceToken {
            Task { await uploadDeviceToken(token) }
        }
        if userSocket == nil {
            userSocket = UserSocket(
                onEvent: { [weak self] event in self?.handleUserEvent(event) },
                onReconnect: { [weak self] in Task { await self?.loadConversations() } }
            )
            userSocket?.connect(baseURL: url, token: token)
        }
    }

    private func handleUserEvent(_ event: UserEvent) {
        switch event.type {
        case "conversation_added":
            if let id = event.conversationId { unread.insert(id) }
            Task { await loadConversations() }
            NotificationManager.shared.notify(
                title: (event.title?.isEmpty == false ? event.title! : "New conversation"),
                body: "\(event.by ?? "Someone") added you to a conversation",
                conversationId: event.conversationId
            )
        case "conversation_opened":
            // Maurice opened a conversation for you, with a first message of
            // his: it joins the list unread, and you are told as for a room.
            guard let id = event.conversationId else { return }
            unread.insert(id)
            Task { await loadConversations() }
            NotificationManager.shared.notify(
                title: (event.title?.isEmpty == false ? event.title! : "Maurice"),
                body: "Maurice: \(event.preview ?? "")",
                conversationId: id
            )
        case "conversations_changed":
            // The list moved on another device of yours, or in a room you are
            // in: one started, named, deleted or left. This device hears its
            // own changes too, and already shows them.
            guard let id = event.conversationId else { return }
            if event.change == "deleted" || event.change == "left" {
                guard conversations.contains(where: { $0.id == id }) else { return }
                Task {
                    if activeConversationId == id { await stopAndWait() }
                    dropRoom(id)
                }
            } else {
                reloadListSoon()
            }
        case "activity":
            guard let id = event.conversationId else { return }
            // The summoner/sender already saw it (it's excluded server-side). Only
            // alert if you're not looking at that room — or the app isn't frontmost.
            let viewing = (id == activeConversationId) && appActive
            guard !viewing else { return }
            unread.insert(id)
            bumpToFront(id)
            // Silenced by this member: unread, and nothing more.
            guard event.muted != true else { return }
            NotificationManager.shared.notify(
                title: (event.title?.isEmpty == false ? event.title! : (event.author ?? "Maurice")),
                body: "\(event.author ?? "Maurice"): \(event.preview ?? "")",
                conversationId: id
            )
        case "suggestions":
            // The pass that runs after a reply found something worth an entry
            // in your garden (or you decided on one, on another device).
            guard let id = event.conversationId else { return }
            let before = suggestionCount(for: id)
            let now = SuggestionCount(pending: event.count ?? 0, kept: event.kept ?? 0)
            suggestionCounts[id] = now
            // Only a new offer makes the mark move; a decision does not.
            if now.pending > before.pending { suggestionPulse[id, default: 0] += 1 }
        default:
            break
        }
    }

    /// What this conversation offers to keep: the live count when one came
    /// over the socket or from the drawer, the list row's otherwise.
    func suggestionCount(for conversationId: String) -> SuggestionCount {
        if let live = suggestionCounts[conversationId] { return live }
        let row = conversations.first { $0.id == conversationId }
        return SuggestionCount(pending: row?.suggestions ?? 0, kept: row?.suggestions_kept ?? 0)
    }

    /// Ask the server what a conversation offers to keep — what the mark draws.
    func refreshSuggestionCount(_ id: String) async {
        struct Counts: Decodable { let pending: Int; let kept: Int }
        guard let api, let token,
              let counts: Counts = try? await api.get("/api/suggestions?conversation=\(id)", token: token) else { return }
        let now = SuggestionCount(pending: counts.pending, kept: counts.kept)
        if suggestionCount(for: id) != now { suggestionCounts[id] = now }
    }

    /// Move a conversation to the top of the list (most-recent-activity order).
    /// Re-read the list a moment from now, once for a burst of changes.
    private func reloadListSoon() {
        listReload?.cancel()
        listReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.loadConversations(keepingOlder: true)
        }
    }

    private func bumpToFront(_ id: String) {
        guard let i = conversations.firstIndex(where: { $0.id == id }), i != 0 else { return }
        let c = conversations.remove(at: i)
        conversations.insert(c, at: 0)
    }

    private struct DeviceTokenBody: Encodable {
        let token: String
        let platform: String
        let household_tag: String
        let keys: PushSeal.Keys
        /// This app shows the member's entries (Carnet is a section of it):
        /// a push about an entry — one shared with them — comes here too.
        let entries: Bool
    }

    private func uploadDeviceToken(_ deviceToken: String) async {
        #if os(iOS)
        let platform = "ios"
        #else
        let platform = "macos"
        #endif
        // The keys the notification extension opens sealed pushes with. None
        // (the keychain refused): no registration now, the next launch tries
        // again — a token without keys would be pushed in clear.
        guard let keys = PushSeal.keys() else { return }
        // Register with EVERY household's server (tagged by local household id) so
        // each can push this device — even while you're viewing another household.
        for h in session.households {
            guard let bearer = session.token(for: h) else { continue }
            let api = APIClient(baseURL: h.serverURL)
            // Always with the keys. A registration that fails is tried again
            // at the next launch, with them: never without, which would have
            // the household push this device in clear (APL-16).
            let _: OkResponse? = try? await api.post(
                "/api/users/me/device-token",
                body: DeviceTokenBody(token: deviceToken, platform: platform, household_tag: h.id, keys: keys,
                                      entries: AppSections.holdsCarnet),
                token: bearer
            )
        }
    }

    /// Tapped a notification. A remote push carries the household tag; if it's a
    /// different household, switch to it first — ContentView's household-change
    /// handler reloads, then opens the pending conversation.
    private func openFromNotification(_ id: String, household tag: String?) async {
        if let tag, tag != session.currentHouseholdId,
           session.households.contains(where: { $0.id == tag }) {
            pendingOpenConversation = id
            session.switchHousehold(tag)
            return
        }
        if !conversations.contains(where: { $0.id == id }) { await loadConversations() }
        await selectConversation(id)
        revealed += 1
    }

    /// Tapped a notification about an entry (one shared with the member): to
    /// its household first, then the Carnet section, which opens it — its own
    /// session follows the household through the shared pairings.
    private func openEntryFromNotification(_ ref: String, household tag: String?) {
        if let tag, tag != session.currentHouseholdId,
           session.households.contains(where: { $0.id == tag }) {
            session.switchHousehold(tag)
        }
        AppSections.shared.openEntry(ref)
    }

    /// Bumped each time a conversation is opened from outside — a link, a
    /// notification: ContentView brings the chat to the front, whatever was
    /// showing (the sidebar on a phone, a garden page).
    private(set) var revealed = 0

    /// Whether the current conversation has any messages in it.
    var activeConversationIsEmpty: Bool {
        activeConversationId != nil && messages.isEmpty
    }

    /// The sidebar's "new conversation": one in no project. The one on screen
    /// when it is that already and has not begun; one that has not begun
    /// either but is filed in a project is left, and dropped: staying in it
    /// wrote in the project without a word. True when one was dropped.
    func beginOutsideProjects() async -> Bool {
        let here = activeConversation
        if activeConversationIsEmpty, here?.project_id == nil { return false }
        // As in discardActiveIfEmpty: nothing says it is empty until it has loaded.
        let unused = activeConversationIsEmpty && messagesLoadedFor == activeConversationId
            && participants.count <= 1 && documents?.isEmpty != false && aboutNote == nil ? here?.id : nil
        guard await createConversation(force: true), let unused, let api, let token else { return false }
        try? await api.delete("/api/conversations/\(unused)", token: token)
        conversations.removeAll { $0.id == unused }
        return true
    }

    /// Create a new conversation, optionally bound to a specialized Maurice.
    /// The plain "+ New" keeps the empty-guard (don't stack empties); starting
    /// *with* a Maurice from the picker passes `force` to always open a fresh one.
    /// Whether one was created.
    @discardableResult
    func createConversation(mauriceId: String? = nil, projectId: String? = nil, force: Bool = false) async -> Bool {
        if !force { guard !activeConversationIsEmpty else { return false } }
        guard let api, let token else { return false }
        struct NewConvo: Encodable { let maurice_id: String?; let project_id: String? }
        do {
            let convo: ServerConversation = try await api.post(
                "/api/conversations",
                body: NewConvo(maurice_id: mauriceId, project_id: projectId),
                token: token,
                // Answered in milliseconds: past this it has not arrived, and
                // the question typed behind it is waiting with nothing shown.
                timeout: 20
            )
            conversations.insert(convo, at: 0)
            activeConversationId = convo.id
            // We just created it, so we know its contents: empty. Without this
            // the discard-if-empty cleanup could never fire again.
            messagesLoadedFor = convo.id
            currentMauriceId = mauriceId  // sticky for this thread; nil = everyday
            messages = []
            roomEvents = []
            documents = nil
            shownDocumentId = nil
            aboutNote = nil
            knownIds = []
            pendingSummon = false
            // Held from no entry: the one the previous thread was held from
            // (a song shared from Apple Music, an article) otherwise sat above
            // every new conversation's composer.
            activeEntry = nil
            // A new room starts with just the creator; the socket and full
            // roster arrive as messages/participants change.
            if let u = session.activeDeviceUser {
                participants = [ServerParticipant(
                    member_id: u.id, role: "owner", username: nil,
                    display_name: u.displayName, avatar_color: u.avatarColor
                )]
            } else {
                participants = []
            }
            connectSocket(convo.id)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Rename a conversation (PATCH /api/conversations/:id). The list is
    /// updated in place so the sidebar and header follow without a reload.
    func renameConversation(_ id: String, title: String) async {
        guard let api, let token else { return }
        do {
            let updated: RenamedConversation = try await api.patch(
                "/api/conversations/\(id)", body: ["title": title], token: token)
            if let i = conversations.firstIndex(where: { $0.id == id }) {
                conversations[i].title = updated.title ?? title
            }
        } catch {
            report(error)
        }
    }

    /// Silence a conversation for this member, on all their devices.
    func setMuted(_ muted: Bool, forConversation id: String) async {
        guard let api, let token else { return }
        func show(_ value: Bool?) {
            if let i = conversations.firstIndex(where: { $0.id == id }) { conversations[i].muted = value }
        }
        show(muted)
        do {
            let _: OkResponse = try await api.put("/api/conversations/\(id)/muted", body: ["muted": muted], token: token)
        } catch {
            show(!muted)
            report(error)
        }
    }

    func deleteConversation(_ id: String) async {
        guard let api, let token else { return }
        do {
            // A reply still streaming into the thread being deleted must stop
            // first: left running, the server keeps calling tools for a room
            // that no longer exists (a fragment was once appended to a garden
            // fiche from a conversation deleted a minute earlier).
            if activeConversationId == id { await stopAndWait() }
            try await api.delete("/api/conversations/\(id)", token: token)
            dropRoom(id)
        } catch {
            report(error)
        }
    }

    /// Forget a room that is gone — deleted here, or found missing on the
    /// server. The room socket must go with it: left connected, it fails its
    /// upgrade (no longer a participant), reconnects with backoff forever, and
    /// refetches a conversation that answers 404 every time — for hours.
    private func dropRoom(_ id: String) {
        conversations.removeAll { $0.id == id }
        guard activeConversationId == id else { return }
        socket?.disconnect()
        socket = nil
        activeConversationId = conversations.first?.id
        if let nextId = activeConversationId {
            Task { await loadMessages(for: nextId) }
        } else {
            messages = []
            roomEvents = []
            documents = nil
            shownDocumentId = nil
            aboutNote = nil
            besideNote = nil
            participants = []
            knownIds = []
            activeEntry = nil
            messagesLoadedFor = nil
        }
    }

    /// True when a fetch of the conversation says it no longer exists.
    private static func isVanished(_ error: Error) -> Bool {
        if case APIError.server(404, _) = error { return true }
        return false
    }

    /// Drop the active conversation if it was never used — a freshly created
    /// thread with no messages (and no extra participants) that the user backed
    /// out of. Keeps abandoned "New conversation" rows from piling up.
    func discardActiveIfEmpty() async {
        guard let api, let token, let id = activeConversationId else { return }
        // `messages.isEmpty` is not on its own evidence that the thread is empty:
        // selectConversation sets activeConversationId and only THEN awaits
        // loadMessages, so a fully populated thread looks empty for the length of
        // that round-trip. The Action Button fires at arbitrary moments, and this
        // path issues a DELETE — tapping a conversation and pressing the button
        // before it loaded destroyed it on the server.
        guard messagesLoadedFor == id else { return }
        guard messages.isEmpty, participants.count <= 1 else { return }
        try? await api.delete("/api/conversations/\(id)", token: token)
        conversations.removeAll { $0.id == id }
        // None, and not the first of the list: shown without its messages, that
        // one passed for the new conversation, and the next question went to it.
        activeConversationId = nil
        messagesLoadedFor = nil
        messages = []
        roomEvents = []
        documents = nil
        shownDocumentId = nil
        aboutNote = nil
        knownIds = []
    }

    /// Leave the current thread for a brand-new one.
    ///
    /// Clearing `activeConversationId` alone is not enough and looked like it
    /// was: the previous thread's messages, participants and ids stay loaded, so
    /// the screen goes on showing the old conversation while the app believes
    /// none is selected. The conversation itself is created on first send.
    /// The garden entry the open conversation is held from (Carnet's Maurice
    /// button), for the line above the thread that leads back to it.
    private(set) var activeEntry: ConversationEntry?
    /// Read the open conversation's entry again — a shared article kept from
    /// its Carnet drawer makes it one held from that entry.
    func refreshActiveEntry() async {
        guard let api, let token, let id = activeConversationId else { return }
        if let detail: ServerConversationDetail = try? await api.get("/api/conversations/\(id)", token: token),
           activeConversationId == id {
            activeEntry = detail.entry
            if let i = conversations.firstIndex(where: { $0.id == id }) {
                conversations[i].entry_ref = detail.entry?.ref
            }
        }
    }

    /// Let go of the entry a new conversation is held from — the × on its
    /// tile in the composer. The server takes the fiche (and the book that
    /// came with it) out of the context too; true when it is done, so the
    /// tray can be read again.
    func releaseEntry() async -> Bool {
        guard let api, let token, let id = activeConversationId, activeEntry != nil else { return false }
        do {
            try await api.delete("/api/conversations/\(id)/entry", token: token)
            guard activeConversationId == id else { return false }
            activeEntry = nil
            if let i = conversations.firstIndex(where: { $0.id == id }) {
                conversations[i].entry_ref = nil
            }
            return true
        } catch APIError.server(let status, _) where status == 403 || status == 404 {
            // A household older than this app has no such route (its site
            // engine answers 403, a newer server 404). The entry is still in
            // the context there, so the tile stays — said in plain words.
            error = L("chat.error.household_older")
            return false
        } catch {
            report(error)
            return false
        }
    }

    func startNewConversation() async {
        // A reply still streaming belongs to the thread being left. Left running
        // it keeps writing — and on completion appends the finished answer into
        // whatever `messages` now holds, which is the new empty thread. It also
        // keeps isStreaming true, disabling the composer in a conversation that
        // has nothing to do with it.
        await stopAndWait()
        // Same for the room socket: it stays subscribed to the old room, and
        // nothing downstream checks which conversation an event belongs to, so
        // another member's message would land in the new thread's history.
        socket?.disconnect()
        socket = nil
        await discardActiveIfEmpty()
        activeConversationId = nil
        messagesLoadedFor = nil
        messages = []
        roomEvents = []
        documents = nil
        shownDocumentId = nil
        aboutNote = nil
        besideNote = nil
        beforeNote = nil
        participants = []
        activeEntry = nil
        knownIds = []
        streamingText = ""
        streamingData = []
        streamingUsage = nil
        finishing = nil
        activity = TurnActivity()
        toolTrails = [:]
        pendingSummon = false
        currentMauriceId = defaultMauriceId
    }

    // MARK: - Messages

    func loadMessages(for conversationId: String) async {
        guard let api, let token else { return }
        do {
            let detail: ServerConversationDetail = try await api.get(
                "/api/conversations/\(conversationId)",
                token: token
            )
            // Another was chosen while this one was on its way.
            guard conversationId == activeConversationId else { return }
            messages = keepingUnsent(detail.messages, in: conversationId)
            notice = nil
            participants = detail.participants ?? []
            roomEvents = detail.events ?? []
            roomTable = nil
            documents = detail.documents
            aboutNote = detail.about_note
            messageChanges = detail.message_changes ?? false
            if let shown = shownDocumentId, !(detail.documents ?? []).contains(where: { $0.id == shown }) {
                shownDocumentId = nil
            }
            activeEntry = detail.entry
            if detail.read_only == true {
                receivedFrom[conversationId] = detail.imported_from ?? ""
            } else {
                receivedFrom[conversationId] = nil
            }
            knownIds = Set(detail.messages.map { $0.id })
            messagesLoadedFor = conversationId
            pendingSummon = false
            connectSocket(conversationId)
        } catch {
            if Self.isVanished(error) { dropRoom(conversationId); return }
            report(error)
        }
    }

    // MARK: - Live room channel

    private func connectSocket(_ conversationId: String) {
        guard let url = session.serverURL, let token else { return }
        if socket == nil {
            socket = RoomSocket(
                onEvent: { [weak self] event in self?.handle(event) },
                // After a drop+reconnect, refetch to catch any messages published
                // while we were offline (pub/sub doesn't replay).
                onReconnect: { [weak self] in Task { await self?.reloadActiveMessages() } }
            )
        }
        socket?.connect(baseURL: url, conversationId: conversationId, token: token)
    }

    /// Re-pull the active room's messages (e.g. after a socket reconnect),
    /// merging by id so nothing is lost or duplicated. Skipped mid-stream so an
    /// in-flight reply isn't disturbed.
    private func reloadActiveMessages() async {
        guard let api, let token, let id = activeConversationId, !isStreaming else { return }
        let detail: ServerConversationDetail
        do {
            detail = try await api.get("/api/conversations/\(id)", token: token)
        } catch {
            // Deleted from another device (or by the web): stop chasing it.
            if Self.isVanished(error), id == activeConversationId { dropRoom(id) }
            return
        }
        guard id == activeConversationId else { return } // room changed meanwhile
        // Same restraint as the list: a reconnect that missed nothing must not
        // rebuild every row of the thread.
        let thread = keepingUnsent(detail.messages, in: id)
        if !Self.sameThread(messages, thread) { messages = thread }
        participants = detail.participants ?? []
        if let events = detail.events, events != roomEvents { roomEvents = events }
        if detail.documents != documents { documents = detail.documents }
        knownIds = Set(detail.messages.map { $0.id })
        pendingSummon = false
    }

    /// The server's thread, with the member's question after it when the
    /// server does not hold it: re-reading a thread must not erase the only
    /// copy of a question whose request was lost.
    private func keepingUnsent(_ server: [ServerMessage], in convoId: String) -> [ServerMessage] {
        guard let question = unsent, question.convoId == convoId else { return server }
        let arrived = server.contains {
            $0.role == "user" && $0.author_id == session.activeUserId && !question.before.contains($0.id)
        }
        if arrived {
            // The server's copy is the one — and its reply too, if one followed.
            unsent = nil
            return server
        }
        return server + [question.message]
    }

    /// Whether two pages of the list are the same rows in the same order, as
    /// far as what is drawn goes (id, title, last activity, unread).
    private static func sameList(_ a: [ServerConversation], _ b: [ServerConversation]) -> Bool {
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) {
            if x.id != y.id || x.title != y.title || x.updated_at != y.updated_at
                || x.unread != y.unread || x.maurice_id != y.maurice_id || x.maurice_bound_by != y.maurice_bound_by
                || x.message_count != y.message_count || x.last_message_at != y.last_message_at
                || x.suggestions != y.suggestions || x.suggestions_kept != y.suggestions_kept
                || (x.participants?.count ?? 0) != (y.participants?.count ?? 0) { return false }
        }
        return true
    }

    /// Whether a re-read thread is the one on screen: same ids, same texts.
    private static func sameThread(_ a: [ServerMessage], _ b: [ServerMessage]) -> Bool {
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) {
            if x.id != y.id || x.content != y.content || x.data != y.data || x.usage != y.usage { return false }
        }
        return true
    }

    private func handle(_ event: RoomEvent) {
        switch event.type {
        case "message":
            if let m = event.message { mergeIncoming(m) }
        case "message_changed":
            if let m = event.message { showChanged(m) }
        case "message_removed":
            if let id = event.id { messages.removeAll { $0.id == id } }
        case "participants":
            if let p = event.participants { participants = p }
            // In company, the conversation is about no note.
            if aboutNote != nil { Task { await refreshAboutNote() } }
        case "note":
            Task { await refreshAboutNote() }
        case "event":
            if let e = event.event, !roomEvents.contains(where: { $0.id == e.id }) { roomEvents.append(e) }
        case "table":
            if let table = event.table { roomTable = table }
        case "document":
            if let d = event.document {
                var all = documents ?? []
                if let i = all.firstIndex(where: { $0.id == d.id }) { all[i] = d } else { all.append(d) }
                documents = all
            }
        case "document_removed":
            if let id = event.id {
                documents?.removeAll { $0.id == id }
                if shownDocumentId == id { shownDocumentId = nil }
            }
                case "summoned":
            // Observers (who didn't summon) get a "Maurice is thinking" hint.
            if !isStreaming { pendingSummon = true }
        default:
            break
        }
    }

    /// Fold a live message into the thread, de-duping the sender's own optimistic
    /// copy (temp id) and any echo of a message we already have.
    private func mergeIncoming(_ msg: ServerMessage) {
        if knownIds.contains(msg.id) { return }
        if msg.role == "user", msg.author_id == session.activeUserId,
           let idx = messages.lastIndex(where: {
               $0.role == "user" && $0.author_id == session.activeUserId && !knownIds.contains($0.id)
           }) {
            if messages[idx].id == unsent?.message.id { unsent = nil }
            messages[idx] = msg // reconcile optimistic → server version
        } else {
            messages.append(msg)
        }
        knownIds.insert(msg.id)
        if msg.role == "assistant" { pendingSummon = false }
    }

    // MARK: - Documents

    private struct DocumentAnswer: Decodable { let document: ServerDocument }
    private struct VersionsAnswer: Decodable { let versions: [ServerDocumentVersion] }
    struct DocumentVersionText: Decodable { let version: Int; let title: String; let content: String }
    struct KeptNote: Decodable { struct Note: Decodable { let id: String; let title: String }; let note: Note }
    private struct NoBody: Encodable {}

    private func documentPath(_ id: String) -> String? {
        activeConversationId.map { "/api/conversations/\($0)/documents/\(id)" }
    }

    /// The document with its text.
    func document(_ id: String) async throws -> ServerDocument {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        let a: DocumentAnswer = try await api.get(path, token: token)
        return a.document
    }

    /// Take it for changing by hand, or keep holding it.
    func holdDocument(_ id: String) async throws -> ServerDocument {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        let a: DocumentAnswer = try await api.post(path + "/editing", body: NoBody(), token: token)
        return a.document
    }

    func releaseDocument(_ id: String) async {
        guard let api, let token, let path = documentPath(id) else { return }
        try? await api.delete(path + "/editing", token: token)
    }

    func saveDocument(_ id: String, title: String, content: String, base: Int) async throws -> ServerDocument {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        struct Body: Encodable { let title: String; let content: String; let base_version: Int }
        let a: DocumentAnswer = try await api.put(path, body: Body(title: title, content: content, base_version: base), token: token)
        return a.document
    }

    func deleteDocument(_ id: String) async throws {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        try await api.delete(path, token: token)
    }

    func documentVersions(_ id: String) async throws -> [ServerDocumentVersion] {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        let a: VersionsAnswer = try await api.get(path + "/versions", token: token)
        return a.versions
    }

    func documentVersion(_ id: String, _ version: Int) async throws -> DocumentVersionText {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        return try await api.get(path + "/versions/\(version)", token: token)
    }

    func restoreDocument(_ id: String, version: Int, base: Int) async throws -> ServerDocument {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        struct Body: Encodable { let base_version: Int }
        let a: DocumentAnswer = try await api.post(path + "/versions/\(version)/restore", body: Body(base_version: base), token: token)
        return a.document
    }

    /// A copy in the member's own notes; answers the note's title.
    func keepDocument(_ id: String) async throws -> String {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        let a: KeptNote = try await api.post(path + "/keep", body: NoBody(), token: token)
        return a.note.title
    }

    /// The document as a file ("docx", "pdf" or "md"), downloaded.
    func exportDocument(_ id: String, format: String, title: String) async throws -> URL {
        guard let api, let token, let path = documentPath(id) else { throw APIError.requestFailed }
        return try await api.download(path + "/export?format=\(format)", token: token, fallbackName: "\(title.isEmpty ? "document" : title).\(format)")
    }

    // MARK: - The note it is about

    /// Show a note beside the thread. From the list it is read next to a blank
    /// page, where the first request will start a conversation of its own —
    /// unless the one on screen is about it already, or Maurice is answering:
    /// he is not cut short for a note one only wants to read.
    func openBeside(_ n: ServerGardenNote, following: Bool = false) async {
        if !following, let here = activeConversationId, aboutNote?.isAbout(n) != true, !isStreaming {
            let back = beforeNote ?? here
            await startNewConversation()
            beforeNote = back
        }
        besideWritable = true
        freshNoteChange = nil
        besideNote = n
    }

    func closeBeside() async {
        besideNote = nil
        let back = beforeNote
        beforeNote = nil
        guard activeConversationId == nil, messages.isEmpty, !isStreaming,
              let back, conversations.contains(where: { $0.id == back }) else { return }
        await selectConversation(back)
    }

    private func notePath(_ rest: String = "") -> String? { activeConversationId.map { "/api/conversations/\($0)/note\(rest)" } }

    func refreshAboutNote() async {
        guard let api, let token, let id = activeConversationId, let path = notePath() else { return }
        if let now: ServerNoteState = try? await api.get(path, token: token), id == activeConversationId { aboutNote = now }
    }

    /// Before a message goes: the conversation is about the note in view.
    /// False when that could not be told to the server, and the message waits.
    private func joinBesideNote(_ convoId: String) async -> Bool {
        guard let api, let token, let n = besideNote, besideWritable, !isRoom, aboutNote?.isAbout(n) != true else { return true }
        struct Body: Encodable { let owner_id: String; let slug: String }
        do {
            aboutNote = try await api.put("/api/conversations/\(convoId)/note", body: Body(owner_id: n.owner_id, slug: n.slug), token: token)
        } catch APIError.server(let status, _) where [403, 404, 409].contains(status) {
            // Not theirs to change after all: the message goes without it.
            besideWritable = false
        } catch {
            report(error)
            return false
        }
        return true
    }

    /// The conversation is no longer about it.
    func partFromNote() async {
        guard let api, let token, let path = notePath() else { return }
        do { try await api.delete(path, token: token) } catch { report(error) }
        await refreshAboutNote()
    }

    /// "undo", "accept" or "refuse" a change Maurice made or proposed.
    func settleNote(_ change: String, _ answer: String) async {
        guard let api, let token, let id = activeConversationId, let path = notePath("/changes/\(change)/\(answer)") else { return }
        do {
            let now: ServerNoteState = try await api.post(path, body: NoBody(), token: token)
            guard id == activeConversationId else { return }
            freshNoteChange = answer == "accept" ? change : nil
            aboutNote = now
        } catch {
            if case APIError.server(409, _) = error { self.error = L("note.change.too_late") } else { report(error) }
            await refreshAboutNote()
        }
    }

    // MARK: - Participants

    func loadRoster() async {
        guard let api, let token else { return }
        roster = (try? await api.get("/api/users", token: token)) ?? []
        // Refresh stale local profiles (avatar/color/name) from the live roster.
        session.reconcileDeviceUsers(from: roster)
    }

    func addParticipant(memberId: String) async {
        guard let api, let token, let convoId = activeConversationId else { return }
        struct Body: Encodable { let member_id: String }
        do {
            participants = try await api.post(
                "/api/conversations/\(convoId)/participants",
                body: Body(member_id: memberId),
                token: token
            )
        } catch {
            report(error)
        }
    }

    /// Remove a participant (e.g. one added by mistake). The room socket also
    /// pushes the authoritative roster; we drop it locally for an instant update.
    func removeParticipant(memberId: String) async {
        guard let api, let token, let convoId = activeConversationId else { return }
        do {
            try await api.delete("/api/conversations/\(convoId)/participants/\(memberId)", token: token)
            participants.removeAll { $0.member_id == memberId }
        } catch {
            report(error)
        }
    }

    // MARK: - Safety (report / block / leave / operator review)

    /// Report a message or member in the active (shared) room. Returns success.
    func report(targetType: String, targetId: String, reason: String, note: String?) async -> Bool {
        guard let api, let token, let convoId = activeConversationId else { return false }
        struct Body: Encodable { let target_type: String; let target_id: String; let reason: String; let note: String? }
        // A note of spaces is no note: the operator would receive an empty one.
        let note = (note?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        do {
            let _: OkResp = try await api.post(
                "/api/conversations/\(convoId)/reports",
                body: Body(target_type: targetType, target_id: targetId, reason: reason, note: note),
                token: token)
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Block a member — server-side hides their messages from you in shared rooms.
    /// Member↔member only; not protection from a hostile operator (use Leave).
    func block(memberId: String) async {
        guard let api, let token else { return }
        do {
            let _: OkResp = try await api.post("/api/users/\(memberId)/block", body: EmptyBody(), token: token)
            // Drop their messages locally for an instant effect.
            messages.removeAll { $0.author_id == memberId }
        } catch {
            report(error)
        }
    }

    func unblock(memberId: String) async {
        guard let api, let token else { return }
        try? await api.delete("/api/users/\(memberId)/block", token: token)
    }

    /// Leave the active room.
    func leaveRoom() async {
        guard let api, let token, let convoId = activeConversationId else { return }
        do {
            let _: OkResp = try await api.post("/api/conversations/\(convoId)/leave", body: EmptyBody(), token: token)
            // As for a conversation deleted: the next one opens with its thread.
            dropRoom(convoId)
        } catch {
            report(error)
        }
    }

    /// Operator-only: open reports (child_safety first). Nil when the queue
    /// could not be read — said, never shown as an empty queue: the admin must
    /// not take an unreadable queue for one where nobody reported anything.
    func loadOpenReports() async -> [ReportView]? {
        guard let api, let token else { return nil }
        do {
            return try await api.get("/api/reports?status=open", token: token)
        } catch {
            report(error)
            return nil
        }
    }

    func actionReport(_ id: String, removeMessage: Bool, ejectMember: Bool) async {
        guard let api, let token else { return }
        struct Body: Encodable { let remove_message: Bool; let eject_member: Bool }
        do {
            let _: ReportView = try await api.post(
                "/api/reports/\(id)/action",
                body: Body(remove_message: removeMessage, eject_member: ejectMember), token: token)
        } catch { report(error) }
    }

    func dismissReport(_ id: String) async {
        guard let api, let token else { return }
        do {
            let _: ReportView = try await api.post("/api/reports/\(id)/dismiss", body: EmptyBody(), token: token)
        } catch { report(error) }
    }

    // MARK: - Per-conversation tool families

    struct ConversationFamilies: Decodable {
        let selected: [String]
        let all: Bool
        let overridden: Bool
    }

    func conversationFamilies(_ id: String) async -> ConversationFamilies? {
        guard let api, let token else { return nil }
        return try? await api.get("/api/conversations/\(id)/tool-families", token: token)
    }

    /// Set (array) or clear (nil → inherit) the conversation's tool-family override.
    func setConversationFamilies(_ id: String, _ families: [String]?) async {
        guard let api, let token else { return }
        struct Body: Encodable { let families: [String]? }
        struct Ok: Decodable { let ok: Bool? }
        let _: Ok? = try? await api.patch(
            "/api/conversations/\(id)/tool-families",
            body: Body(families: families),
            token: token
        )
    }

    // MARK: - Send (Streaming)

    /// Called with a conversation `send` or `postBubble` just created, before
    /// its first turn: the composer carries its tray there (`carryTo`).
    @ObservationIgnored var onCreated: ((String) async -> Void)?

    /// Send a question to Maurice. False when it did not go — nothing to send
    /// it with, a reply already being written, a conversation that could not
    /// be created, ⏹ before it left: the caller still has the text and puts
    /// it back in the composer.
    @discardableResult
    func send(_ text: String, images: [Data] = [], links: [ServerLinkCard] = []) async -> Bool {
        guard api != nil, token != nil else { return false }
        // One at a time. A second question sent while the first was still
        // waiting for its conversation started a second follower.
        guard !isStreaming else { return false }

        if activeConversationId == nil {
            // Busy from here: creating the conversation can take as long as
            // the network lets it, and the composer must not offer to send.
            isStreaming = true
            opening = true
            openingStopped = false
            // A fresh thread inherits the armed Maurice (everyday if none).
            await createConversation(mauriceId: currentMauriceId)
            opening = false
            guard let id = activeConversationId, !openingStopped else {
                openingStopped = false
                isStreaming = false
                return false
            }
            await onCreated?(id)
        }
        guard let convoId = activeConversationId else { return false }
        guard await joinBesideNote(convoId) else { isStreaming = false; return false }

        // Remember who we just sent to, so the next new conversation arms them.
        defaultMauriceId = currentMauriceId

        // Build display content for the local message
        let displayContent = Self.displayContent(text, imageCount: images.count)

        let userMsg = ServerMessage(
            id: UUID().uuidString,
            role: "user",
            content: displayContent,
            model: nil,
            author_id: session.activeUserId,
            links: links.isEmpty ? nil : links,
            created_at: ISO8601DateFormatter().string(from: Date())
        )
        messages.append(userMsg)
        unsent = UnsentQuestion(convoId: convoId, message: userMsg, text: text, images: images,
                                links: links, before: knownIds)

        await runAssistantStream(convoId: convoId, content: text, imageDataUris: Self.dataUris(images),
                                 mauriceId: currentMauriceId, links: links.map(\.url))
        return true
    }

    /// 💬 — post a human-only turn to the room without summoning any Maurice.
    func postBubble(_ text: String, images: [Data] = [], links: [ServerLinkCard] = []) async {
        guard let api, let token else { return }
        if activeConversationId == nil {
            await createConversation()
            if let id = activeConversationId { await onCreated?(id) }
        }
        guard let convoId = activeConversationId else { return }

        messages.append(ServerMessage(
            id: UUID().uuidString, role: "user", content: Self.displayContent(text, imageCount: images.count),
            model: nil, author_id: session.activeUserId, links: links.isEmpty ? nil : links,
            created_at: ISO8601DateFormatter().string(from: Date())
        ))
        let _: OkResponse? = try? await api.post(
            "/api/conversations/\(convoId)/messages",
            body: BubblePost(content: text, summon: false, images: Self.dataUris(images), links: links.map(\.url)),
            token: token)
    }

    /// The local message shown until the server's copy arrives: one placeholder
    /// per photo — replaced by the stored URLs — then the text.
    private static func displayContent(_ text: String, imageCount: Int) -> String {
        let placeholders = Array(repeating: "![photo](pending)", count: imageCount).joined(separator: "\n")
        if placeholders.isEmpty { return text }
        return text.isEmpty ? placeholders : "\(placeholders)\n\n\(text)"
    }

    /// The composer's photos (already JPEG) as the data URIs the server takes.
    private static func dataUris(_ images: [Data]) -> [String] {
        images.map { "data:image/jpeg;base64," + $0.base64EncodedString() }
    }

    /// ⏹ — stop the in-flight generation. The server hears it first: a turn
    /// belongs to the conversation, not to the request, so dropping the
    /// request alone would leave Maurice writing. The partial reply (if any)
    /// comes back over the room socket.
    ///
    /// The composer is given back at once, whatever the server says and
    /// whether or not a follower is there to cancel: a stop button that does
    /// nothing leaves no way out but quitting the app.
    func stop() {
        requestServerStop()
        streamTask?.cancel()
        if opening { openingStopped = true }
        isStreaming = false
    }

    /// Cancel a running reply and wait for it to actually wind down.
    ///
    /// stop() only asks. Callers that go on to mutate the thread — starting a
    /// new one, switching member — need the stream's own bookkeeping to have
    /// run first, or `isStreaming` stays true and the composer of a brand-new
    /// conversation comes up disabled.
    func stopAndWait() async {
        guard let task = streamTask else {
            // Nothing followed, yet busy: a question waiting for its
            // conversation. It is not sent.
            if opening { openingStopped = true }
            isStreaming = false
            return
        }
        requestServerStop()
        task.cancel()
        _ = await task.value
        isStreaming = false
    }

    /// Fire-and-forget: the local follower is torn down regardless, and a stop
    /// that finds nothing running (404) has nothing to tell us.
    private func requestServerStop() {
        guard let api, let token,
              let convoId = followedTurn?.convoId ?? activeConversationId else { return }
        followedTurn = nil
        Task { try? await api.stopTurn(conversationId: convoId, token: token) }
    }

    /// Hide the error banner. Nothing else clears it any more: a refresh that
    /// happens to succeed says nothing about the failure being shown.
    func dismissError() {
        error = nil
        notice = nil
    }

    /// Re-answer the last user turn: drop the previous assistant message, if
    /// the thread ends on one, and stream a fresh response. A thread that ends
    /// on the member's own message — the reply failed, was refused, or was
    /// lost — has nothing to drop and is simply answered. No-op while
    /// streaming. Switch the model in the composer pill first to play the
    /// turn again on another one.
    ///
    /// When the thread ends on a question the server was never seen to hold,
    /// the thread is read again first: if the question is not there, it is
    /// sent — "answer again" on a thread without it had Maurice greet the
    /// member in reply.
    func regenerate() async {
        guard !isStreaming, let convoId = activeConversationId, let last = messages.last else { return }
        if let question = unsent, question.convoId == convoId, question.message.id == last.id {
            guard let api, let token else { return }
            isStreaming = true
            let detail: ServerConversationDetail
            do {
                detail = try await api.get("/api/conversations/\(convoId)", token: token, timeout: 20)
            } catch {
                isStreaming = false
                report(error)
                return
            }
            // The thread was left, or ⏹ came first.
            guard convoId == activeConversationId else { isStreaming = false; return }
            guard isStreaming else { return }
            let thread = keepingUnsent(detail.messages, in: convoId)
            messages = thread
            knownIds = Set(detail.messages.map { $0.id })
            if unsent != nil {
                // Not there: this is the sending of it.
                await runAssistantStream(convoId: convoId, content: question.text,
                                         imageDataUris: Self.dataUris(question.images),
                                         mauriceId: currentMauriceId)
                return
            }
            // It had arrived, and was answered while we were not looking:
            // the reply is on screen now, there is nothing to play again.
            if thread.last?.role != "user" {
                isStreaming = false
                return
            }
        } else if last.role == "assistant" {
            messages.removeLast()
        }
        // The thread's own Maurice: `maurice_id` is always sent, and a null
        // would re-arm the conversation to the everyday one, losing its
        // domain or reading companion.
        await runAssistantStream(convoId: convoId, content: "", imageDataUris: [], regenerate: true,
                                 mauriceId: currentMauriceId)
    }

    /// The thread ends on a member's message with no reply, and Maurice is not
    /// writing one: the turn can be played again (see `regenerate`). Only in
    /// a 1:1 — in a room, a human message last is the ordinary state.
    var lastTurnUnanswered: Bool {
        !isRoom && !isStreaming && !pendingSummon && messages.last?.role == "user"
    }

    // MARK: - A message sent to the room alone, changed or deleted

    /// The room's thread ends on a message of this member's that did not call
    /// Maurice: they can hand it to him as it stands.
    var canAskMaurice: Bool {
        isRoom && !isStreaming && !pendingSummon
            && messages.last?.role == "user" && messages.last?.author_id == session.activeUserId
    }

    /// Have Maurice answer the room's thread as it stands. The thread is read
    /// again first: someone may have called him since, and his reply not be on
    /// this screen yet. The server is told which message is meant, and refuses
    /// when the thread no longer ends on it.
    func askMaurice() async {
        guard canAskMaurice, let api, let token,
              let convoId = activeConversationId, let asked = messages.last else { return }
        let seen = knownIds
        isStreaming = true
        let detail: ServerConversationDetail
        do {
            detail = try await api.get("/api/conversations/\(convoId)", token: token, timeout: 20)
        } catch {
            isStreaming = false
            report(error)
            return
        }
        // The thread was left, or ⏹ came first.
        guard convoId == activeConversationId else { isStreaming = false; return }
        guard isStreaming else { return }
        // Its own id once the server's copy came; the local one until then.
        let target = detail.messages.last {
            $0.id == asked.id || (!seen.contains(asked.id) && !seen.contains($0.id)
                                  && $0.role == "user" && $0.author_id == asked.author_id)
        }
        guard let target else {
            isStreaming = false
            if seen.contains(asked.id) {
                // Deleted from another device meanwhile.
                messages = detail.messages
                knownIds = Set(detail.messages.map { $0.id })
            } else {
                // The room never received it: it stays on screen, with why.
                error = L("chat.error.unsent")
            }
            return
        }
        messages = detail.messages
        knownIds = Set(detail.messages.map { $0.id })
        guard detail.messages.last?.id == target.id else { isStreaming = false; return }
        await runAssistantStream(convoId: convoId, content: "", imageDataUris: [], regenerate: true,
                                 answerTo: target.id, mauriceId: currentMauriceId)
    }

    /// A message of this member's that Maurice has not answered: theirs to
    /// change or delete.
    func canChange(_ message: ServerMessage) -> Bool {
        guard messageChanges, !isStreaming, !pendingSummon,
              message.role == "user", message.author_id == session.activeUserId,
              knownIds.contains(message.id),
              let i = messages.lastIndex(where: { $0.id == message.id }) else { return false }
        return !messages[i...].contains { $0.role == "assistant" }
    }

    private struct ChangedMessage: Decodable { let message: ServerMessage }

    /// Replace the text of a message; the photos it was sent with stay. In a
    /// room, « @maurice » added to the last message calls him, as it would
    /// have when it was sent. False when it could not be saved.
    func changeMessage(_ message: ServerMessage, text: String, mayCall: Bool) async -> Bool {
        guard let api, let token, let convoId = activeConversationId else { return false }
        struct Body: Encodable { let content: String }
        do {
            let a: ChangedMessage = try await api.patch(
                "/api/conversations/\(convoId)/messages/\(message.id)", body: Body(content: text), token: token)
            guard convoId == activeConversationId else { return true }
            showChanged(a.message)
        } catch {
            await changeRefused(error)
            return false
        }
        if mayCall, !MauriceMention.calls(message.content), MauriceMention.calls(text),
           messages.last?.id == message.id, canAskMaurice {
            Task { await askMaurice() }
        }
        return true
    }

    func deleteMessage(_ message: ServerMessage) async {
        guard let api, let token, let convoId = activeConversationId else { return }
        do {
            try await api.delete("/api/conversations/\(convoId)/messages/\(message.id)", token: token)
            guard convoId == activeConversationId else { return }
            messages.removeAll { $0.id == message.id }
        } catch {
            await changeRefused(error)
        }
    }

    private func showChanged(_ message: ServerMessage) {
        guard let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[i] = message
    }

    /// The server said no: Maurice answered meanwhile, or is answering. The
    /// thread is read again, which shows it.
    private func changeRefused(_ e: Error) async {
        guard case APIError.server(let code, _) = e, code == 409 || code == 404 else { return report(e) }
        await reloadActiveMessages()
        error = L("chat.message.too_late")
    }

    /// Shared streaming pipeline for both send and regenerate.
    private func runAssistantStream(
        convoId: String,
        content: String,
        imageDataUris: [String],
        regenerate: Bool = false,
        answerTo: String? = nil,
        mauriceId: String? = nil,
        links: [String] = []
    ) async {
        guard let api, let token else { return }
        await followTurn(convoId: convoId, api: api, token: token) {
            try api.streamMessage(
                conversationId: convoId,
                content: content,
                images: imageDataUris,
                token: token,
                regenerate: regenerate,
                answerTo: answerTo,
                summon: true,
                mauriceId: mauriceId,
                links: links
            )
        }
    }

    /// How following a turn ended.
    private enum TurnOutcome {
        /// The turn ended on the server: its `done`, or nil after an `error`
        /// event (already shown).
        case ended(StreamEvent?)
        /// Nothing to follow (204): the reply is either persisted already or
        /// was never produced. Only a re-read of the thread tells which.
        case nothingRunning
        /// ⏹, a refusal, or a connection that could not be recovered — the
        /// banner says so where there is something to say.
        case abandoned
    }

    /// Follow one assistant turn to its end and fold the result into the
    /// thread. `open` makes the first stream (the POST that starts the turn);
    /// nil means pick up a turn already running (GET /turn).
    ///
    /// A stream that ends before its terminal event is a lost connection, not
    /// a lost reply: the server goes on without us. So it is re-attached,
    /// quietly — the activity line says "connection lost, Maurice continues"
    /// — and the red banner is kept for the cases where nothing more can be
    /// done. On iPhone the whole thing runs under a background grace, so a
    /// reply that is nearly there survives a few seconds in another app.
    private func followTurn(
        convoId: String,
        api: APIClient,
        token: String,
        open: (() throws -> AsyncThrowingStream<StreamEvent, Error>)?
    ) async {
        // Whatever was being followed gives way: this one owns the state now.
        streamTask?.cancel()
        followSerial += 1
        let serial = followSerial
        isStreaming = true
        turnSerial += 1
        streamingText = ""
        streamingData = []
        streamingUsage = nil
        finishing = nil
        activity = TurnActivity(startedAt: Date())
        error = nil
        followedTurn = (convoId, Date())
        #if os(iOS) && canImport(UIKit)
        let grace = BackgroundGrace()
        defer { grace.end() }
        #endif

        // Consume the stream in a cancellable child task (inherits this
        // @MainActor context). ⏹ Stop cancels it, which ends the loop and —
        // via the stream's onTermination — aborts the HTTP request.
        let task = Task { () -> TurnOutcome in
            var open = open
            // Consecutive failures of the re-attach request itself; reset
            // once a stream is obtained again.
            var attachFailures = 0
            // Streams that died mid-way, in total: a tunnel that drops every
            // re-attached stream must not be chased forever.
            var drops = 0
            while true {
                var attached = false
                // Whether this pass lost the connection (as opposed to being
                // told no): only then is the member told we are reconnecting.
                var lost = false
                do {
                    let stream: AsyncThrowingStream<StreamEvent, Error>
                    if let first = open {
                        open = nil
                        stream = try first()
                    } else if let picked = try await api.streamTurn(conversationId: convoId, token: token) {
                        stream = picked
                    } else {
                        return .nothingRunning
                    }
                    attached = true
                    attachFailures = 0
                    resumedFinished = false
                    if let terminal = try await pump(stream) {
                        return .ended(terminal.type == .done ? terminal : nil)
                    }
                    // A turn already over that had no terminal event to give:
                    // a server from before 21 October 2026 ended a reply
                    // without a word that way. Nothing more will come.
                    if resumedFinished { return .nothingRunning }
                    // The bytes ran out before done/error: the connection
                    // went, not the turn. (Also what a kicked pump looks like.)
                    if Task.isCancelled { return .abandoned }
                    drops += 1
                    lost = true
                } catch {
                    // Only ⏹ cancels this task; a CancellationError with the
                    // task still alive came from the pump and is a drop.
                    if Task.isCancelled { return .abandoned }
                    if case APIError.server(let code, _) = error {
                        // The thread went on without this screen: nothing was
                        // asked, and reading it again shows what came.
                        if code == 412 { return .nothingRunning }
                        if code == 409 {
                            // Not taken: Maurice is already answering here (an
                            // earlier request of ours, or another device).
                            // Follow that reply instead of pretending ours went.
                            dropUnconfirmedUserMessage()
                            self.error = L("chat.error.busy")
                        } else {
                            // The server answered, and no. That is final.
                            self.error = error.localizedDescription
                            return .abandoned
                        }
                    } else if !attached {
                        // The re-attach itself failed. A network error gets a
                        // few more tries; anything else is not going to mend.
                        attachFailures += 1
                        if attachFailures >= 3 || !Self.isNetworkError(error) {
                            self.error = L("chat.error.lost")
                            return .abandoned
                        }
                        lost = true
                    } else {
                        drops += 1
                        lost = true
                    }
                }
                if drops >= 6 {
                    self.error = L("chat.error.lost")
                    return .abandoned
                }
                if lost {
                    activity.phase = L("chat.activity.reconnecting")
                    isGeneratingImage = false
                }
                try? await Task.sleep(for: .seconds(attachFailures > 0 ? 2 : 1))
                if Task.isCancelled { return .abandoned }
            }
        }
        streamTask = task
        let outcome = await task.value
        // A newer follower began meanwhile: the state is its own.
        guard serial == followSerial else { return }
        streamTask = nil
        switch outcome {
        case .ended, .nothingRunning:
            if followedTurn?.convoId == convoId { followedTurn = nil }
        case .abandoned:
            break // ⏹ cleared it; a give-up keeps it for the next foreground
        }

        // Everything below belongs to the thread this stream was started for.
        // Cancelling does not stop it: we are suspended at `await task.value`
        // and resume at an unpredictable point, after startNewConversation has
        // cleared `messages` — so the old thread's finished reply would be
        // appended into the new, empty one, and knownIds having been cleared
        // too, the dedupe check could not catch it.
        guard activeConversationId == convoId else {
            // Nothing is followed any more: left true here, the composer of
            // the thread now on screen kept its stop button for good.
            isStreaming = false
            streamingText = ""
            streamingData = []
            streamingUsage = nil
            isGeneratingImage = false
            activity = TurnActivity()
            pendingSummon = false
            return
        }

        if case .ended(let event) = outcome, let event {
            // A reply was written: the server had the question.
            if unsent?.convoId == convoId { unsent = nil }
            let id = event.message_id ?? UUID().uuidString
            // The room socket may have already delivered this reply — only append
            // if it's not already in the thread.
            if !knownIds.contains(id) {
                let assistantMsg = ServerMessage(
                    id: id,
                    role: "assistant",
                    content: streamingText,
                    model: nil,
                    author_id: nil,
                    data: streamingData.isEmpty ? nil : streamingData,
                    usage: streamingUsage,
                    created_at: ISO8601DateFormatter().string(from: Date())
                )
                messages.append(assistantMsg)
                knownIds.insert(id)
            }
            // The recap stays under the reply, whether the message came from
            // this stream or reached the thread over the socket first.
            var done = activity
            done.finish()
            if !activity.steps.isEmpty {
                toolTrails[id] = done
            }
            if !streamingText.isEmpty {
                finishing = FinishingReply(id: id, conversationId: convoId, text: streamingText,
                                           blocks: streamingData, activity: done)
                // Should the row never get there (gone from screen, app
                // asleep), the message shows anyway.
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(10))
                    self?.finishReveal(id)
                }
            }
        }

        streamingText = ""
        streamingData = []
        streamingUsage = nil
        isStreaming = false
        isGeneratingImage = false
        activity = TurnActivity()
        pendingSummon = false
        if case .nothingRunning = outcome {
            // Persisted while we were away, or never made: the thread knows.
            await reloadActiveMessages()
            // Read again, and the question is not in it: it never arrived.
            if unsent?.convoId == convoId, activeConversationId == convoId, error == nil {
                error = L("chat.error.unsent")
            }
        }
        await loadConversations()
    }

    /// Render one stream's events until its terminal event. Returns that
    /// event, or nil when the bytes ran out first (a dropped connection).
    /// Runs in a task of its own so a re-attach can be forced from outside
    /// (`didBecomeActive`) without abandoning the turn being followed.
    private func pump(_ stream: AsyncThrowingStream<StreamEvent, Error>) async throws -> StreamEvent? {
        let task = Task { () throws -> StreamEvent? in
            for try await event in stream {
                if Task.isCancelled { return nil }
                render(event)
                if event.type == .done || event.type == .error { return event }
            }
            return nil
        }
        pumpTask = task
        defer { pumpTask = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// The streaming row has typed the finished reply out: its message takes
    /// its place.
    func finishReveal(_ id: String) {
        if finishing?.id == id { finishing = nil }
    }

    /// Show one event of a turn — the same whether it comes from the request
    /// that started the turn or from one re-attached to it.
    private func render(_ event: StreamEvent) {
        switch event.type {
        case .resume:
            // Everything the turn produced while we were not looking.
            resumedFinished = event.finished == true
            streamingText = event.text ?? ""
            streamingData = event.blocks ?? []
            streamingUsage = event.usage
            isGeneratingImage = false
            activity.resume(event.tool)
        case .text_delta:
            if let t = event.text {
                streamingText += t
            }
            // Visible text ends the "Thinking" phase (a tool label
            // is cleared by its own end event).
            if activity.phase == Self.thinkingLabel { activity.phase = nil }
        case .thinking:
            // Reasoning models go quiet for a while before the first
            // word; say so instead of showing a bare spinner.
            if activity.phase == nil && !activity.steps.contains(where: \.running) {
                activity.phase = Self.thinkingLabel
            }
        case .ping:
            break // keepalive — nothing to show
        case .image_loading:
            streamingText = ""
            isGeneratingImage = true
        case .image:
            isGeneratingImage = false
            if let url = event.image_url {
                let prompt = event.text ?? "image"
                streamingText = "![\(prompt)](\(url))"
            }
        case .tool_call:
            if event.status == "start", let tool = event.tool {
                activity.begin(tool)
            } else {
                activity.end(event.tool)
            }
        case .tool_data:
            if let data = event.data {
                streamingData.append(DataBlock(tool: event.tool ?? "tool", data: data))
                // Maurice wrote in a document: the list follows at once, even
                // where the socket has not said so yet (a conversation just
                // created), and the panel beside the thread reads it again.
                if data.cardKind == "note" {
                    freshNoteChange = data["change"]?.string("id")
                    Task { await refreshAboutNote() }
                }
                if data.cardKind == "document", let d = data["document"], let id = d["id"]?.stringValue {
                    let seen = ServerDocument(
                        id: id, title: d.string("title"), version: d.int("version"), chars: d.int("chars"),
                        content: nil, created_by: nil, updated_by: nil, updated_via: "maurice", updated_at: nil, editing: nil)
                    var all = documents ?? []
                    if let i = all.firstIndex(where: { $0.id == id }) {
                        if all[i].version < seen.version { all[i] = seen }
                    } else { all.append(seen) }
                    documents = all
                }
            }
        case .usage:
            streamingUsage = event.usage
        case .done:
            break // the follower takes it from here
        case .error:
            isGeneratingImage = false
            activity.phase = nil
            self.error = event.message ?? "Stream error"
        }
    }

    /// Take back the message the server refused: the optimistic copy send()
    /// appended, which no echo will ever reconcile.
    private func dropUnconfirmedUserMessage() {
        guard let i = messages.lastIndex(where: {
            $0.role == "user" && $0.author_id == session.activeUserId && !knownIds.contains($0.id)
        }) else { return }
        if messages[i].id == unsent?.message.id { unsent = nil }
        messages.remove(at: i)
    }

    /// Whether the network let us down (worth another try) rather than the
    /// server or the code.
    private static func isNetworkError(_ error: Error) -> Bool {
        if error is URLError { return true }
        if case APIError.requestFailed = error { return true }
        return (error as NSError).domain == NSPOSIXErrorDomain
    }

    /// Back in front. A suspension kills every connection: reconnect both
    /// sockets now rather than after their backoff, and if a reply was being
    /// followed, pick it up. Either the follower is still up — perhaps hung
    /// on a socket iOS closed without a word: kick it, it re-attaches — or it
    /// gave up while we were away and the same turn is followed afresh.
    private func didBecomeActive() async {
        let away = wentInactiveAt.map { Date().timeIntervalSince($0) } ?? 0
        // A glance at the app switcher leaves everything alive; only a real
        // absence is worth tearing connections down for.
        guard away >= 3 else { return }
        socket?.reconnectNow()
        userSocket?.reconnectNow()
        if streamTask != nil {
            pumpTask?.cancel()
            return
        }
        guard let turn = followedTurn, turn.convoId == activeConversationId,
              Date().timeIntervalSince(turn.startedAt) < 300,
              let api, let token else { return }
        await followTurn(convoId: turn.convoId, api: api, token: token, open: nil)
    }

    /// Activity label while a reasoning model thinks (see `.thinking` above).
    /// Computed, not a stored `let`: a stored one would freeze the string at
    /// first access, and the label is compared by value to clear the phase —
    /// after a language change the comparison would never match again.
    private static var thinkingLabel: String { L("chat.activity.thinking") }

    // MARK: - User Switch

    func onUserSwitch() async {
        switching = true
        defer { switching = false }
        socket?.disconnect()
        userSocket?.disconnect()
        userSocket = nil // reconnects for the new user via loadConversations()
        conversations = []
        listRead = nil
        messages = []
        roomEvents = []
        documents = nil
        shownDocumentId = nil
        aboutNote = nil
        besideNote = nil
        beforeNote = nil
        participants = []
        roster = []
        knownIds = []
        unread = []
        openProposals = []
        settledProposals = []
        proposalsUnseen = 0
        pendingSummon = false
        activeConversationId = nil
        activeEntry = nil
        followedTurn = nil
        unsent = nil
        streamingText = ""
        streamingData = []
        streamingUsage = nil
        finishing = nil
        activity = TurnActivity()
        toolTrails = [:]
        error = nil
        await loadConversations()
        // Open a conversation requested by a cross-household notification tap,
        // else fall back to the most recent.
        if let pid = pendingOpenConversation, conversations.contains(where: { $0.id == pid }) {
            pendingOpenConversation = nil
            await selectConversation(pid)
        } else if let first = conversations.first {
            await selectConversation(first.id)
        }
    }
}

private struct EmptyBody: Encodable {}

#if os(iOS) && canImport(UIKit)
/// Asks iOS to keep the app running a while after it leaves the screen, so a
/// reply that is nearly there finishes instead of dying with the suspension.
/// Ended explicitly by the follower, or by the system when its patience runs
/// out (the handler runs on the main thread, as documented).
@MainActor
private final class BackgroundGrace {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "chat.turn") { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

// MARK: - Room Socket
//
// Live channel for a single room. Subscribes to the server's per-conversation
// WebSocket (/api/conversations/:id/ws) and delivers authored messages,
// participant changes, and summon events. Clients can't set an Authorization
// header on a WebSocket, so the session token rides in the query.
//
// (Kept in this file rather than its own because the Xcode project lists its
// sources explicitly: a new file has to be added to project.pbxproj by hand.)

@MainActor
final class RoomSocket {
    private var task: URLSessionWebSocketTask?
    private var closed = false
    private let onEvent: (RoomEvent) -> Void
    private let onReconnect: () -> Void
    // Retained so we can transparently reconnect after a drop.
    private var baseURL = ""
    private var conversationId = ""
    private var token = ""
    private var backoff = 1            // seconds, doubles up to a cap
    /// Bumped on every (re)open + on disconnect so stale task callbacks are ignored.
    private var epoch = 0

    init(onEvent: @escaping (RoomEvent) -> Void, onReconnect: @escaping () -> Void = {}) {
        self.onEvent = onEvent
        self.onReconnect = onReconnect
    }

    func connect(baseURL: String, conversationId: String, token: String) {
        self.baseURL = baseURL
        self.conversationId = conversationId
        self.token = token
        backoff = 1
        openSocket()
    }

    func disconnect() {
        closed = true
        epoch &+= 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    /// Reopen now, backoff reset — for a return to the foreground, when the
    /// old connection is dead and the scheduled retry may be 30 s out.
    func reconnectNow() {
        guard !closed else { return }
        backoff = 1
        openSocket()
        onReconnect()
    }

    private func openSocket() {
        task?.cancel(with: .goingAway, reason: nil)
        closed = false
        epoch &+= 1
        let myEpoch = epoch
        guard let url = Self.socketURL(baseURL: baseURL, conversationId: conversationId, token: token) else {
            return
        }
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        t.resume()
        receive(myEpoch)
    }

    /// A drop (network blip, server restart, app resume…) must not silently end
    /// live updates: reconnect with capped backoff and let the owner refetch to
    /// catch up. Reset backoff once messages flow again.
    private func scheduleReconnect(_ myEpoch: Int) {
        guard !closed else { return }
        let delay = backoff
        backoff = min(backoff * 2, 30)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !self.closed, myEpoch == self.epoch else { return } // superseded
            self.openSocket()
            self.onReconnect()
        }
    }

    private func receive(_ myEpoch: Int) {
        task?.receive { [weak self] result in
            guard let self else { return }
            Task { @MainActor in
                guard !self.closed, myEpoch == self.epoch else { return }
                switch result {
                case .failure:
                    self.scheduleReconnect(myEpoch)
                case .success(let message):
                    self.backoff = 1 // healthy again
                    if case .string(let text) = message,
                       let data = text.data(using: .utf8),
                       let event = try? JSONDecoder().decode(RoomEvent.self, from: data) {
                        self.onEvent(event)
                    }
                    self.receive(myEpoch)
                }
            }
        }
    }

    private static func socketURL(baseURL: String, conversationId: String, token: String) -> URL? {
        var scheme = baseURL
        if scheme.hasPrefix("https") { scheme = "wss" + scheme.dropFirst("https".count) }
        else if scheme.hasPrefix("http") { scheme = "ws" + scheme.dropFirst("http".count) }
        let enc = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        return URL(string: "\(scheme)/api/conversations/\(conversationId)/ws?token=\(enc)")
    }
}

// MARK: - User Socket
//
// Global per-user channel (/api/me/ws): open regardless of which room is shown,
// so the member learns about new conversations and activity. Same reconnect
// behaviour as RoomSocket.

@MainActor
final class UserSocket {
    private var task: URLSessionWebSocketTask?
    private var closed = false
    private let onEvent: (UserEvent) -> Void
    private let onReconnect: () -> Void
    private var baseURL = ""
    private var token = ""
    private var backoff = 1
    private var epoch = 0

    init(onEvent: @escaping (UserEvent) -> Void, onReconnect: @escaping () -> Void = {}) {
        self.onEvent = onEvent
        self.onReconnect = onReconnect
    }

    func connect(baseURL: String, token: String) {
        self.baseURL = baseURL
        self.token = token
        backoff = 1
        openSocket()
    }

    func disconnect() {
        closed = true
        epoch &+= 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    /// See RoomSocket.reconnectNow.
    func reconnectNow() {
        guard !closed else { return }
        backoff = 1
        openSocket()
        onReconnect()
    }

    private func openSocket() {
        task?.cancel(with: .goingAway, reason: nil)
        closed = false
        epoch &+= 1
        let myEpoch = epoch
        guard let url = Self.socketURL(baseURL: baseURL, token: token) else { return }
        let t = URLSession.shared.webSocketTask(with: url)
        task = t
        t.resume()
        receive(myEpoch)
    }

    private func scheduleReconnect(_ myEpoch: Int) {
        guard !closed else { return }
        let delay = backoff
        backoff = min(backoff * 2, 30)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !self.closed, myEpoch == self.epoch else { return }
            self.openSocket()
            self.onReconnect()
        }
    }

    private func receive(_ myEpoch: Int) {
        task?.receive { [weak self] result in
            guard let self else { return }
            Task { @MainActor in
                guard !self.closed, myEpoch == self.epoch else { return }
                switch result {
                case .failure:
                    self.scheduleReconnect(myEpoch)
                case .success(let message):
                    self.backoff = 1
                    if case .string(let text) = message,
                       let data = text.data(using: .utf8),
                       let event = try? JSONDecoder().decode(UserEvent.self, from: data) {
                        self.onEvent(event)
                    }
                    self.receive(myEpoch)
                }
            }
        }
    }

    private static func socketURL(baseURL: String, token: String) -> URL? {
        var scheme = baseURL
        if scheme.hasPrefix("https") { scheme = "wss" + scheme.dropFirst("https".count) }
        else if scheme.hasPrefix("http") { scheme = "ws" + scheme.dropFirst("http".count) }
        let enc = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        return URL(string: "\(scheme)/api/me/ws?token=\(enc)")
    }
}

// MARK: - Local notifications

@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()
    /// Open a conversation when its notification is tapped (conversationId,
    /// householdTag) — the tag (remote pushes only) routes to the right household.
    /// Set once the conversations are loaded; a tap or a link that came before
    /// (the app launched by it) waits in `pendingTap` and is delivered then.
    var onTap: ((String, String?) -> Void)? {
        didSet {
            if let onTap, let (id, tag) = pendingTap {
                pendingTap = nil
                onTap(id, tag)
            }
        }
    }
    private var pendingTap: (String, String?)?

    /// Open an entry when its notification is tapped (entry, householdTag):
    /// the same waiting as `onTap` for a tap that launched the app.
    var onEntryTap: ((String, String?) -> Void)? {
        didSet {
            if let onEntryTap, let (ref, tag) = pendingEntryTap {
                pendingEntryTap = nil
                onEntryTap(ref, tag)
            }
        }
    }
    private var pendingEntryTap: (String, String?)?

    func openEntry(_ ref: String, household tag: String?) {
        if let onEntryTap { onEntryTap(ref, tag) } else { pendingEntryTap = (ref, tag) }
    }

    /// Open a project, on one of its screens or not, when the notification of an
    /// action that ran by itself is tapped (project, screen, householdTag).
    var onProjectTap: ((String, String?, String?) -> Void)? {
        didSet {
            if let onProjectTap, let (id, screen, tag) = pendingProjectTap {
                pendingProjectTap = nil
                onProjectTap(id, screen, tag)
            }
        }
    }
    private var pendingProjectTap: (String, String?, String?)?
    /// One came while the app was in front: its badges may have changed.
    var onProjectNews: ((String) -> Void)?

    func openProject(_ id: String, screen: String?, household tag: String?) {
        if let onProjectTap { onProjectTap(id, screen, tag) } else { pendingProjectTap = (id, screen, tag) }
    }

    /// Open a page of the settings when the notification of a tool server added
    /// to the account is tapped (page, householdTag).
    var onSettingsTap: ((String, String?) -> Void)? {
        didSet {
            if let onSettingsTap, let (page, tag) = pendingSettingsTap {
                pendingSettingsTap = nil
                onSettingsTap(page, tag)
            }
        }
    }
    private var pendingSettingsTap: (String, String?)?

    func openSettings(_ page: String, household tag: String?) {
        if let onSettingsTap { onSettingsTap(page, tag) } else { pendingSettingsTap = (page, tag) }
    }

    /// Open this conversation — now, or once the app is ready to.
    /// `maurice://conversations/<id>` (Carnet, a kept note's link) and a
    /// tapped notification both come through here.
    func open(_ id: String, household tag: String?) {
        if let onTap { onTap(id, tag) } else { pendingTap = (id, tag) }
    }
    /// The APNs device token (hex), once the system grants it; uploaded by ChatService.
    private(set) var deviceToken: String?
    /// Called when the device token arrives (ChatService uploads it to the server).
    var onDeviceToken: ((String) -> Void)?
    private var requested = false

    func requestAuthorizationOnce() {
        guard !requested else { return }
        requested = true
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            Task { @MainActor in self.registerForRemotePush() }
        }
    }

    private func registerForRemotePush() {
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #elseif os(macOS)
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }

    /// Called by the app delegate with the raw APNs token.
    func setDeviceToken(_ token: String) {
        deviceToken = token
        onDeviceToken?(token)
    }

    func notify(title: String, body: String, conversationId: String?) {
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? "Maurice" : title
        content.body = body
        content.sound = .default
        if let id = conversationId { content.userInfo = ["conversationId": id] }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // Show banners even when the app is in the foreground.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // A push about an entry while the app is open: the list of entries
        // reads itself again, so what was shared is there at once.
        if notification.request.content.userInfo["entry"] is String {
            Task { @MainActor in AppSections.shared.entriesChanged() }
        }
        if let project = notification.request.content.userInfo["project"] as? String {
            Task { @MainActor in NotificationManager.shared.onProjectNews?(project) }
        }
        completionHandler([.banner, .sound])
    }

    // Tapping a notification opens the conversation, the entry, the project or
    // the page of the settings it is about.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let id = info["conversationId"] as? String
        let entry = info["entry"] as? String
        let project = info["project"] as? String, screen = info["screen"] as? String
        let settings = info["settings"] as? String
        let tag = info["householdTag"] as? String
        Task { @MainActor in
            if let id { NotificationManager.shared.open(id, household: tag) }
            else if let entry { NotificationManager.shared.openEntry(entry, household: tag) }
            else if let project { NotificationManager.shared.openProject(project, screen: screen, household: tag) }
            else if let settings { NotificationManager.shared.openSettings(settings, household: tag) }
        }
        completionHandler()
    }
}

/// One frame from the room channel. `type` is one of:
///   "message"      → a new authored message (human or Maurice)
///   "participants" → the room roster changed
///   "summoned"     → someone @-mentioned Maurice; he's about to reply
///   "event"        → a line of the thread that is not a message
///   "table"        → the room's table changed
///   "document"     → a document of the conversation was written or changed
///   "document_removed" → one was taken away
struct RoomEvent: Decodable {
    let type: String
    let message: ServerMessage?
    let participants: [ServerParticipant]?
    let by: String?
    let event: ServerRoomEvent?
    let table: [ServerTableEntry]?
    /// "document": one was written or changed, or taken for editing by hand.
    let document: ServerDocument?
    /// "document_removed", "message_removed": which one.
    let id: String?
}

/// Events on the global per-user channel (/api/me/ws): you were added to a
/// conversation, Maurice opened one for you, or there's activity in a room
/// you may not be viewing.
struct UserEvent: Decodable {
    let type: String          // "conversation_added" | "conversation_opened" | "conversations_changed" | "activity"
    let conversationId: String?
    let title: String?
    let author: String?       // activity: who spoke ("Maurice" for replies)
    let preview: String?      // activity: short message preview
    let by: String?           // conversation_added: who added you
    let change: String?       // conversations_changed: "created" | "renamed" | "deleted" | "left"
    let count: Int?           // suggestions: how many wait on your word
    let kept: Int?            // suggestions: how many you kept
    let muted: Bool?          // activity: you silenced this conversation
}

/// What a conversation offers you to keep in your garden, as two numbers.
struct SuggestionCount: Equatable {
    var pending = 0
    var kept = 0
    var isEmpty: Bool { pending == 0 && kept == 0 }
}

// MARK: - Safety models

private struct OkResp: Decodable { let ok: Bool? }

/// The five report reasons (raw values mirror the server enum). `child_safety`
/// is prioritized server-side and shows an authority notice on submit.
enum ReportReason: String, CaseIterable, Identifiable {
    case spam
    case harassment_or_bullying
    case sexual_content
    case child_safety
    case other
    var id: String { rawValue }
    var label: String { L("report.reason.\(rawValue)") }
}

/// Why a reply of Maurice's is reported (ReportSheet, `ai_reply`).
enum AIReplyReason: String, CaseIterable, Identifiable {
    case harmful_or_misleading
    case sexual_content
    case harassment_or_bullying
    case child_safety
    case other
    var id: String { rawValue }
    var label: String { L("report.ai.reason.\(rawValue)") }
}

/// Operator view of a report (from GET /api/reports): shared-room content, or
/// the copy of a reported reply of Maurice's (`ai_reply`) with the question
/// before it — never a private 1:1 itself.
/// Only what identifies a report is required: a report missing a detail is
/// still shown, and never takes the rest of the queue down with it.
struct ReportView: Decodable, Identifiable {
    let id: String
    let room_id: String?
    let target_type: String
    let target_id: String?
    let reason: String
    let note: String?
    let status: String?
    let created_at: String?
    let reporter_display_name: String?
    let room_title: String?
    let reported_message: ReportedMessage?
    let reported_member: ReportedMember?
    let reported_question: String?
}

struct ReportedMessage: Decodable {
    let id: String
    let content: String
    let author_id: String?
    let created_at: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        author_id = try c.decodeIfPresent(String.self, forKey: .author_id)
        created_at = try c.decodeIfPresent(String.self, forKey: .created_at)
    }
    private enum CodingKeys: String, CodingKey { case id, content, author_id, created_at }
}

struct ReportedMember: Decodable {
    let id: String
    let display_name: String
    let username: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        display_name = try c.decodeIfPresent(String.self, forKey: .display_name) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username)
    }
    private enum CodingKeys: String, CodingKey { case id, display_name, username }
}
