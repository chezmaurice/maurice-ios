import SwiftUI

// "My devices" — a pane of the settings (26 November 2026): the devices signed
// in as this member, and the way to sign one out from another — a phone lost
// or sold. The server's side is routes/me.ts (GET /api/me/sessions,
// DELETE /api/me/sessions/:id, POST /api/me/sessions/close-others) and
// services/auth.ts. A device signed out here is answered 401 at its next
// request and goes back to its member picker (SessionStore.sessionRejected).

/// One sign-in of the member's, as GET /api/me/sessions gives it. `id` names
/// the session to close it and opens nothing.
private struct OwnSession: Decodable, Identifiable {
    struct Device: Decodable {
        let platform: String?
        let model: String?
        let app: String?
        let app_version: String?
    }
    let id: String
    let created_at: String
    let last_used_at: String?
    let current: Bool
    /// A session the app's link opened in a browser; absent from an older server.
    let browser: Bool?
    /// What the device last said of itself; nil when it never did.
    let device: Device?

    /// "iPhone", "iPad", "Mac"… from the platform the device reported; nil
    /// when it reported none.
    var family: String? {
        guard let platform = device?.platform, !platform.isEmpty else { return nil }
        let p = platform.lowercased()
        if p.contains("ipad") { return "iPad" }
        if p.contains("ios") || p.contains("iphone") { return "iPhone" }
        if p.contains("mac") { return "Mac" }
        if p.contains("android") { return "Android" }
        if p.contains("windows") { return "Windows" }
        if p.contains("linux") { return "Linux" }
        return platform
    }

    var icon: String {
        if browser == true { return "safari" }
        switch family {
        case "iPhone", "Android": return "iphone"
        case "iPad": return "ipad"
        case "Mac": return "laptopcomputer"
        case nil: return "questionmark.circle"
        default: return "desktopcomputer"
        }
    }

    /// "Maurice 1.4 (212) · iPhone17,1" — the app and its version, then the
    /// maker's code, which tells two phones of the same family apart.
    var detail: String? {
        var parts: [String] = []
        if let app = device?.app, !app.isEmpty {
            let name = app.prefix(1).uppercased() + app.dropFirst()
            parts.append([name, device?.app_version].compactMap { $0 }.joined(separator: " "))
        }
        if let model = device?.model, !model.isEmpty { parts.append(model) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The `maurice` command on somebody's own machine, let in to work on the
/// projects they have here (GET /api/me/terminals): it reaches nothing else.
private struct OwnTerminal: Decodable, Identifiable { let id: String; let name: String; let created_at: String; let last_used_at: String? }
private struct OwnTerminalsAnswer: Decodable { let terminals: [OwnTerminal] }
private struct TerminalCode: Encodable { let code: String }
/// Who asks, when and from where. An older server tells the name alone.
private struct TerminalAsking: Decodable { let name: String; let asked_seconds: Int?; let address: String?; let same_network: Bool? }
private struct TerminalLetIn: Decodable { let ok: Bool }

/// What Maurice CLI may spend of the household's budget in a month, the admin's
/// to set (GET, PUT /api/admin/terminal-budget). `available`: false on a free trial.
private struct TerminalBudget: Decodable { let available: Bool; let monthly_eur: Double?; let spent_eur: Double }
private struct TerminalBudgetBody: Encodable {
    let monthly_eur: Double?
    enum Key: CodingKey { case monthly_eur }
    /// Nil is said, not left out: it closes the budget.
    func encode(to encoder: Encoder) throws { var c = encoder.container(keyedBy: Key.self); try c.encode(monthly_eur, forKey: .monthly_eur) }
}

private struct OwnSessionsAnswer: Decodable { let sessions: [OwnSession] }
private struct ClosedOthersAnswer: Decodable { let closed: Int }
private struct NoBody: Encodable {}

struct DevicesView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(ProjectsStore.self) private var projects: ProjectsStore?
    let accent: Color

    @State private var sessions: [OwnSession]?
    @State private var failed = false
    @State private var busy: String?
    @State private var closing: OwnSession?
    @State private var confirmOthers = false
    @State private var closingOthers = false
    @State private var othersClosed = false
    /// Nil for a server that lets none in.
    @State private var terminals: [OwnTerminal]?
    @State private var code = ""
    @State private var asking: TerminalAsking?
    @State private var codeWrong = false
    @State private var lettingIn = false
    /// Nil for a member who is not the admin, and for an older server.
    @State private var budget: TerminalBudget?
    @State private var budgetFailed = false

    private var hasProjects: Bool { projects?.available ?? true }
    private var api: APIClient? { session.serverURL.map { APIClient(baseURL: $0) } }
    private var token: String? { session.tokenForActiveUser }
    private var locale: Locale { Locale(identifier: session.localeIdentifier ?? Locale.current.identifier) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(session.localized("mydevices.caption"))
                .font(.scaled(size: 12.5)).foregroundStyle(theme.inkSoft).lineSpacing(2)

            if let sessions {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(sessions.enumerated()), id: \.element.id) { index, s in
                        if index > 0 { Rectangle().fill(theme.rule).frame(height: 0.5) }
                        row(s)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surfaceAlt, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))

                if sessions.contains(where: { !$0.current }) {
                    Button { confirmOthers = true } label: {
                        HStack(spacing: 6) {
                            if closingOthers { ProgressView().controlSize(.small) }
                            Image(systemName: "rectangle.portrait.and.arrow.right").font(.scaled(size: 12))
                            Text(session.localized("mydevices.close_others")).font(.scaled(size: 12, weight: .medium))
                        }
                        .foregroundStyle(Color.red.opacity(0.85))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.red.opacity(0.7), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(closingOthers)
                } else {
                    note(session.localized(othersClosed ? "mydevices.others_closed" : "mydevices.only_this"), ok: othersClosed)
                }
            } else if !failed {
                ProgressView().controlSize(.small)
            }
            if failed { note(session.localized("mydevices.failed"), bad: true) }
            // A server without projects has nothing a terminal could work on.
            if let terminals, hasProjects || !terminals.isEmpty { terminalsBlock(terminals) }
            if let budget, hasProjects || budget.monthly_eur != nil { budgetBlock(budget) }
        }
        .alert(session.localized("terminal.ask", asking?.name ?? ""), isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button(session.localized("terminal.let_in")) { Task { await letIn() } }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { Text(askedFrom + session.localized("terminal.ask.body")) }
        .task { await load(); await loadTerminals(); await loadBudget() }
        .confirmationDialog(session.localized("mydevices.disconnect.confirm"),
                            isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }),
                            titleVisibility: .visible, presenting: closing) { s in
            Button(session.localized("mydevices.disconnect"), role: .destructive) { Task { await close(s) } }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: { _ in
            Text(session.localized("mydevices.disconnect.body"))
        }
        .confirmationDialog(session.localized("mydevices.close_others.confirm"),
                            isPresented: $confirmOthers, titleVisibility: .visible) {
            Button(session.localized("mydevices.close_others"), role: .destructive) { Task { await closeOthers() } }
            Button(session.localized("common.cancel"), role: .cancel) {}
        } message: {
            Text(session.localized("mydevices.close_others.body"))
        }
    }

    // MARK: - Terminals

    @ViewBuilder private func terminalsBlock(_ terminals: [OwnTerminal]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(session.localized("terminal.title")).font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.ink)
            Text(session.localized("terminal.caption")).font(.scaled(size: 12.5)).foregroundStyle(theme.inkSoft).lineSpacing(2)
            HStack(spacing: 10) {
                TextField("XXXX-XXXX", text: $code)
                    .textFieldStyle(.plain).font(.scaled(size: 15, design: .monospaced)).foregroundStyle(theme.ink)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
                    .accessibilityLabel(session.localized("terminal.code"))
                    .padding(10).frame(maxWidth: 180)
                    .background(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.ruleHard, lineWidth: 0.5))
                    .onSubmit { Task { await lookUp() } }
                Button { Task { await lookUp() } } label: {
                    Text(session.localized("terminal.connect")).font(.scaled(size: 13, weight: .medium)).foregroundStyle(accent.legible(onDark: theme.isDark))
                }
                .buttonStyle(.plain).disabled(lettingIn || code.filter(\.isLetter).count != 8)
            }
            if codeWrong { note(session.localized("terminal.wrong"), bad: true) }
            ForEach(terminals) { t in
                HStack(alignment: .firstTextBaseline, spacing: 11) {
                    Image(systemName: "terminal").font(.scaled(size: 13)).foregroundStyle(accent.legible(onDark: theme.isDark))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.name).font(.scaled(size: 13.5, weight: .medium)).foregroundStyle(theme.ink)
                        if let used = parseServerDate(t.last_used_at ?? t.created_at) {
                            Text(session.localized(t.last_used_at == nil ? "mydevices.signed_in" : "mydevices.last_used", when(used))).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute)
                        }
                    }
                    Spacer(minLength: 8)
                    Button { Task { await end(t) } } label: { Text(session.localized("mydevices.disconnect")).font(.scaled(size: 12, weight: .medium)).foregroundStyle(Color.red.opacity(0.85)) }
                        .buttonStyle(.plain).disabled(busy != nil)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }

    private func euros(_ n: Double) -> String { n.formatted(.currency(code: "EUR").precision(.fractionLength(n == n.rounded() ? 0 : 2)).locale(locale)) }

    @ViewBuilder private func budgetBlock(_ b: TerminalBudget) -> some View {
        // Another amount, set elsewhere, keeps its place in the list.
        let amounts = ([5, 10, 20, 50, 100] + [b.monthly_eur].compactMap { $0 }).reduce(into: [Double]()) { if !$0.contains($1) { $0.append($1) } }.sorted()
        VStack(alignment: .leading, spacing: 10) {
            Text(session.localized("terminal.budget.title")).font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.ink)
            Text(session.localized("terminal.budget.caption")).font(.scaled(size: 12.5)).foregroundStyle(theme.inkSoft).lineSpacing(2)
            if b.available {
                Picker(session.localized("terminal.budget.title"), selection: Binding(get: { b.monthly_eur }, set: { v in Task { await setBudget(v) } })) {
                    Text(session.localized("terminal.budget.closed")).tag(Double?.none)
                    ForEach(amounts, id: \.self) { Text(session.localized("terminal.budget.monthly", euros($0))).tag(Double?.some($0)) }
                }
                .labelsHidden().pickerStyle(.menu).tint(accent.legible(onDark: theme.isDark)).fixedSize()
                #if os(iOS)
                .padding(.leading, -12)   // the menu's own margin: its text lines up with the rest
                #endif
                if b.monthly_eur != nil || b.spent_eur > 0 { note(session.localized("terminal.budget.spent", b.spent_eur.formatted(.currency(code: "EUR").locale(locale)))) }
            } else { note(session.localized("terminal.budget.trial")) }
            if budgetFailed { note(session.localized("mydevices.failed"), bad: true) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }
    private func loadBudget() async {
        guard session.activeDeviceUser?.role == "admin", let api, let token else { return }
        budget = try? await api.get("/api/admin/terminal-budget", token: token)
    }
    private func setBudget(_ eur: Double?) async {
        guard let api, let token else { return }
        do { budget = try await api.put("/api/admin/terminal-budget", body: TerminalBudgetBody(monthly_eur: eur), token: token); budgetFailed = false }
        catch { budgetFailed = true }
    }

    /// When and from where the code was asked: a code may be somebody else's.
    private var askedFrom: String {
        guard let a = asking, let s = a.asked_seconds else { return "" }
        var said = [s < 60 ? session.localized("terminal.asked.now") : session.localized("terminal.asked.minutes", s / 60)]
        if a.same_network == true { said.append(session.localized("terminal.asked.same")) }
        else if let from = a.address { said.append(session.localized(a.same_network == false ? "terminal.asked.other" : "terminal.asked.address", from)) }
        return said.joined(separator: " ") + "\n\n"
    }

    /// Who is asking is shown before they are let in.
    private func lookUp() async {
        guard let api, let token, !lettingIn else { return }
        lettingIn = true; codeWrong = false
        defer { lettingIn = false }
        do { let a: TerminalAsking = try await api.post("/api/me/terminals/look", body: TerminalCode(code: code), token: token); asking = a }
        catch { codeWrong = true }
    }
    private func letIn() async {
        guard let api, let token else { return }
        do { let _: TerminalLetIn = try await api.post("/api/me/terminals/let-in", body: TerminalCode(code: code), token: token); code = "" }
        catch { codeWrong = true }
        // It appears once the terminal has come for its key.
        for _ in 0..<3 { try? await Task.sleep(for: .seconds(2)); await loadTerminals() }
    }
    private func end(_ t: OwnTerminal) async {
        guard let api, let token else { return }
        busy = t.id
        defer { busy = nil }
        do { try await api.delete("/api/me/terminals/\(t.id)", token: token); failed = false } catch { failed = true }
        await loadTerminals()
    }
    private func loadTerminals() async {
        guard let api, let token else { return }
        if let a: OwnTerminalsAnswer = try? await api.get("/api/me/terminals", token: token) { terminals = a.terminals }
    }

    // MARK: - Pieces

    private func row(_ s: OwnSession) -> some View {
        HStack(alignment: .top, spacing: 11) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accent.opacity(0.14)).frame(width: 26, height: 26)
                .overlay(Image(systemName: s.icon).font(.scaled(size: 13)).foregroundStyle(accent.legible(onDark: theme.isDark)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(s.family ?? session.localized(s.browser == true ? "mydevices.browser" : "mydevices.unknown"))
                        .font(.scaled(size: 13.5, weight: .medium)).foregroundStyle(theme.ink)
                    if s.current {
                        Text(session.localized("mydevices.this"))
                            .font(.scaled(size: 10.5, weight: .medium))
                            .foregroundStyle(accent.legible(onDark: theme.isDark))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                }
                if let detail = s.detail {
                    Text(detail).font(.scaled(size: 11.5)).foregroundStyle(theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(usage(s)).font(.scaled(size: 11.5)).foregroundStyle(theme.inkMute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !s.current {
                Button { closing = s } label: {
                    HStack(spacing: 5) {
                        if busy == s.id { ProgressView().controlSize(.small) }
                        Text(session.localized("mydevices.disconnect")).font(.scaled(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .disabled(busy != nil || closingOthers)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    private func note(_ text: String, ok: Bool = false, bad: Bool = false) -> some View {
        Text(text).font(.scaled(size: 11.5)).foregroundStyle(bad ? .red : ok ? .green : theme.inkSoft)
    }

    /// "Last used 3 days ago" — or, for a session never used since it was
    /// opened, the day it signed in.
    private func usage(_ s: OwnSession) -> String {
        if let used = s.last_used_at, let date = parseServerDate(used) {
            return session.localized("mydevices.last_used", when(date))
        }
        let opened = parseServerDate(s.created_at).map(when) ?? s.created_at
        return session.localized("mydevices.signed_in", opened)
    }

    /// Relative within the week ("3 days ago"), a date beyond it.
    private func when(_ date: Date) -> String {
        let age = Date().timeIntervalSince(date)
        if age < 7 * 86_400 {
            let f = RelativeDateTimeFormatter()
            f.locale = locale
            f.unitsStyle = .full
            // Never "in 0 seconds" for a clock a little ahead of the server's.
            return f.localizedString(for: min(date, Date().addingTimeInterval(-1)), relativeTo: Date())
        }
        return date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale))
    }

    // MARK: - Work

    private func load() async {
        guard let api, let token else { return }
        do {
            let a: OwnSessionsAnswer = try await api.get("/api/me/sessions", token: token)
            sessions = a.sessions
            failed = false
        } catch {
            failed = true
        }
    }

    private func close(_ s: OwnSession) async {
        guard let api, let token else { return }
        busy = s.id
        defer { busy = nil }
        do {
            try await api.delete("/api/me/sessions/\(s.id)", token: token)
            failed = false
        } catch APIError.server(404, _) {
            // Already closed from elsewhere: the list says so once reloaded.
            failed = false
        } catch {
            failed = true
            return
        }
        await load()
    }

    private func closeOthers() async {
        guard let api, let token else { return }
        closingOthers = true
        defer { closingOthers = false }
        do {
            let _: ClosedOthersAnswer = try await api.post("/api/me/sessions/close-others", body: NoBody(), token: token)
            othersClosed = true
            failed = false
        } catch {
            failed = true
            return
        }
        await load()
    }
}
