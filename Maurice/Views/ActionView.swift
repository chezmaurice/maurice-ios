import SwiftUI
import QuickLook
import WebKit

// What an action of a project shows under Maurice's answer (26 December 2026):
// an MCP App (io.modelcontextprotocol/ui, 2026-01-26). The view is a page of
// the project's own, not of Maurice's: it is held in a sandboxed frame inside
// a web view of ours, reaches no address, is given no token, and speaks to the
// app by the protocol's messages only. The tools it may call are open_document,
// for a document the app fetches itself, and the actions of its own project. It
// may also ask for a link to be opened, outside it (ViewLinks).

struct ActionCard: View {
    @Environment(\.mauriceTheme) private var theme
    let data: JSONValue

    @State private var height: CGFloat = 0

    /// Kept for the session: scrolling back to an answer does not make it jump.
    @MainActor private static var heights: [Int: CGFloat] = [:]

    var body: some View {
        let result = data["result"] ?? .null, key = result.json.hashValue, known = height > 0 ? height : Self.heights[key] ?? 0
        ActionFrame(html: data.string("view"), result: result, project: URL(string: data.string("resourceUri"))?.host() ?? "",
                    resized: { height = $0; Self.heights[key] = $0 })
            .frame(height: max(known, 44))
            .overlay { if known == 0 { ProgressView().controlSize(.small) } }
            .padding(12)
            .frame(maxWidth: 760, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(theme.rule, lineWidth: 0.5))
    }
}

/// A view and what it may ask of the app, whatever shows it: an answer, at the
/// view's own height, or a screen of the project, which has the whole pane and
/// scrolls in it.
struct ActionFrame: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.self) private var environment
    let html: String
    let result: JSONValue
    let project: String
    var full = false
    /// Counts what is given to the same view again.
    var turn = 0
    var resized: (CGFloat) -> Void = { _ in }
    /// The view ran an action: what the project keeps may have changed.
    var ran: () -> Void = {}

    @State private var opening = false
    @State private var gone = false
    @State private var notShown = false
    @State private var preview: URL?
    @State private var asked: LinkAsked?
    @State private var toSend: SendsAsked?

    var body: some View {
        ActionPage(html: html, result: result, context: context, full: full, turn: turn, resized: resized, open: open, link: link, run: { try await run($0, $1, pressed: $2) }, library: library)
            .overlay { if opening { ProgressView().padding(18).background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceAlt)) } }
            .quickLookPreview($preview)
            .onChange(of: preview) { was, now in
                if now == nil, let was { try? FileManager.default.removeItem(at: was.deletingLastPathComponent()) }
            }
            .alert(session.localized("library.gone"), isPresented: $gone) { Button("OK") {} }
            .alert(session.localized("chat.activity.action.not_shown"), isPresented: $notShown) { Button("OK") {} }
            // Each button answers; leaving the view does too.
            .alert(asked.map { session.localized("view.link.title", $0.url.host() ?? session.localized("view.link.mail")) } ?? "",
                   isPresented: Binding(get: { asked != nil }, set: { _ in }), presenting: asked) { a in
                Button(session.localized("view.link.open")) { settle(a, true) }
                if ViewLinks.site(a.url) != nil {
                    Button(session.localized("view.link.always")) {
                        ViewLinks.allow(a.url, member: session.activeUserId, project: project)
                        settle(a, true)
                    }
                }
                Button(session.localized("common.cancel"), role: .cancel) { settle(a, false) }
            } message: { a in Text(verbatim: a.url.absoluteString) }
            .sheet(item: $toSend, onDismiss: { toSend = nil }) { a in
                SendsSheet(messages: a.messages) { yes in a.settle(yes); toSend = nil }
                    // Put away in any way is a no.
                    .onDisappear { a.settle(false) }
            }
            .onDisappear { if let asked { settle(asked, false) }; toSend?.settle(false) }
    }

    /// Opens outside the app, once the member has said yes: now, or for the site.
    private func link(_ url: URL, _ pressed: Bool) async -> Bool {
        guard asked == nil else { return false }
        if !pressed || !ViewLinks.allows(url, member: session.activeUserId, project: project) {
            guard await withCheckedContinuation({ asked = LinkAsked(url: url, answer: $0) }) else { return false }
        }
        return await ViewLinks.open(url)
    }

    private func settle(_ a: LinkAsked, _ yes: Bool) {
        guard asked?.id == a.id else { return }
        asked = nil
        a.answer.resume(returning: yes)
    }

    /// The host context of the protocol: the theme's colours, under its names.
    private var context: [String: Any] {
        func css(_ c: Color) -> String {
            let r = c.resolve(in: environment)
            return "rgba(" + [r.red, r.green, r.blue].map { String(Int((min(max($0, 0), 1) * 255).rounded())) }.joined(separator: ",") + ",\(r.opacity))"
        }
        let link = (session.activeDeviceUser?.color ?? .blue).legible(onDark: theme.isDark)
        return [
            "theme": theme.isDark ? "dark" : "light",
            "locale": session.resolvedLocale.identifier.replacingOccurrences(of: "_", with: "-"),
            "displayMode": full ? "fullscreen" : "inline", "availableDisplayModes": [full ? "fullscreen" : "inline"],
            "platform": Self.platform,
            "styles": ["variables": [
                "--color-background-primary": css(full ? theme.bg : theme.surface), "--color-background-secondary": css(theme.surfaceAlt),
                "--color-text-primary": css(theme.ink), "--color-text-secondary": css(theme.inkSoft),
                "--color-border-primary": css(theme.rule), "--color-text-info": css(link),
                "--color-text-success": css(Color(hex: "1a7f45").legible(onDark: theme.isDark)),
                "--color-text-warning": css(Color(hex: "a65f00").legible(onDark: theme.isDark)),
                "--color-text-danger": css(Color(hex: "b3382c").legible(onDark: theme.isDark)),
            ]],
        ]
    }
    #if os(macOS)
    private static let platform = "desktop"
    #else
    private static let platform = "mobile"
    #endif

    /// An action of the project the view comes from, and of no other.
    private func run(_ slug: String, _ input: [String: Any], pressed: Bool) async throws -> [String: Any] {
        guard let url = session.serverURL, UUID(uuidString: project) != nil else { throw APIError.requestFailed }
        defer { ran() }
        let api = APIClient(baseURL: url), token = session.tokenForActiveUser
        var answer = try await api.postJSON("/api/projects/\(project)/actions/\(slug)", ["input": input, "pressed": pressed], token: token, timeout: 120)
        // Messages it puts forward: shown here, in our own words, and sent on a yes.
        guard let given = answer.removeValue(forKey: "confirm") as? [[String: Any]], !given.isEmpty else { return answer }
        let messages = given.compactMap(SendsAsked.Message.init)
        guard messages.count == given.count else { return answer }
        let yes = toSend == nil ? await withCheckedContinuation { toSend = SendsAsked(messages: messages, answer: $0) } : false
        var sends: [[String: Any]] = []
        for m in messages {
            let r = yes ? try? await api.postJSON("/api/projects/\(project)/sends/\(m.id)", [:], token: token, timeout: 120) : nil
            sends.append(["to": m.to, "subject": m.subject, "sent": r?["sent"] as? Bool ?? false, "summary": r?["summary"] as? String ?? ""])
        }
        var said = answer["structuredContent"] as? [String: Any] ?? [:]
        said["sends"] = sends
        answer["structuredContent"] = said
        return answer
    }

    /// What the view draws with, Chart.js or D3, asked of the server once.
    @MainActor private static var libraries: [String: String] = [:]
    private func library(_ name: String) async -> String? {
        if let known = Self.libraries[name] { return known }
        guard let url = session.serverURL, let js = try? await APIClient(baseURL: url).text("/api/projects/libraries/\(name)", token: session.tokenForActiveUser) else { return nil }
        Self.libraries[name] = js
        return js
    }

    private func open(_ id: String) async -> Bool {
        guard !opening, let url = session.serverURL else { return false }
        opening = true
        defer { opening = false }
        do {
            preview = try await APIClient(baseURL: url).downloadToShow("/api/files/\(id)/raw?download=1&as=pdf", token: session.tokenForActiveUser, fallbackName: "document", plainOnly: true)
            notShown = preview == nil
            return !notShown
        } catch { gone = true; return false }
    }
}

private extension JSONValue {
    /// For JSONSerialization.
    var foundation: Any {
        switch self {
        case .string(let v): return v
        case .number(let v): return v
        case .bool(let v): return v
        case .array(let v): return v.map(\.foundation)
        case .object(let v): return Dictionary(v.map { ($0.key, $0.value.foundation) }, uniquingKeysWith: { a, _ in a })
        case .null: return NSNull()
        }
    }
    var json: String {
        (try? JSONSerialization.data(withJSONObject: foundation, options: [.sortedKeys, .fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

// MARK: - The host

private struct ActionPage {
    let html: String
    let result: JSONValue
    let context: [String: Any]
    let full: Bool
    let turn: Int
    let resized: (CGFloat) -> Void
    let open: (String) async -> Bool
    /// An address, and whether a lasting yes counts for it.
    let link: (URL, Bool) async -> Bool
    let run: (String, [String: Any], Bool) async throws -> [String: Any]
    let library: (String) async -> String?

    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    /// Ours: it holds the frame and passes messages, and does nothing else.
    /// The view's own script runs in an origin of its own, apart from it.
    private static let shell = """
    <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <style>html,body{margin:0;height:100%;background:transparent;overflow:hidden}iframe{border:0;width:100%;height:100%;display:block;background:transparent}</style>
    <script>
    let frame;
    function show(html, dark) { if (typeof RTCPeerConnection !== "undefined") return; document.documentElement.style.colorScheme = dark ? "dark" : "light"; if (frame) frame.remove(); frame = document.createElement("iframe"); frame.sandbox = "allow-scripts"; frame.style.colorScheme = dark ? "dark" : "light"; frame.srcdoc = html; document.body.append(frame); }
    function scheme(dark) { for (const e of [document.documentElement, frame]) if (e) e.style.colorScheme = dark ? "dark" : "light"; }
    function deliver(m) { if (frame) frame.contentWindow.postMessage(JSON.parse(m), "*"); }
    addEventListener("message", (e) => { if (frame && e.source === frame.contentWindow) webkit.messageHandlers.maurice.postMessage(JSON.stringify(e.data)); });
    </script><body></body>
    """

    /// The page's policy closes every address to a view, but WebKit opens some
    /// connections outside it (`<link rel="preconnect">`), whose very name may
    /// say something. This list stops every request before it is made; without
    /// it no view is loaded.
    @MainActor static var closed: WKContentRuleList?
    @MainActor static func close() async -> WKContentRuleList? {
        if closed == nil {
            closed = try? await WKContentRuleListStore.default()?.compileContentRuleList(
                forIdentifier: "maurice.view.closed", encodedContentRuleList: #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#)
        }
        return closed
    }

    /// Neither counts WebRTC: a connection names the server it asks, and what
    /// it says to it. So it is taken away, before anything runs, from our page
    /// and from every frame within; `show` draws nothing where it is still there.
    static let noWebRTC = """
    for (const n of Object.getOwnPropertyNames(window)) if (/^(webkit)?RTC|^WebTransport/.test(n)) {
      try { delete window[n]; } catch {}
      try { Object.defineProperty(window, n, { value: undefined, writable: false, configurable: false }); } catch {}
    }
    """

    /// Keeps when the member last pressed in the view. The page cannot tell:
    /// WebKit counts what we run in it, and so each answer we deliver, as a
    /// press of the member's.
    final class Web: WKWebView {
        private var pressedAt: TimeInterval = -.infinity
        var pressed: Bool { ProcessInfo.processInfo.systemUptime - pressedAt < 5 }
        private func press() { pressedAt = ProcessInfo.processInfo.systemUptime }
        #if os(macOS)
        /// The conversation scrolls, not the card; a screen scrolls by itself.
        var full = false
        override func scrollWheel(with event: NSEvent) { if full { super.scrollWheel(with: event) } else { nextResponder?.scrollWheel(with: event) } }
        override func mouseDown(with event: NSEvent) { press(); super.mouseDown(with: event) }
        override func keyDown(with event: NSEvent) { press(); super.keyDown(with: event) }
        #else
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if event?.type == .touches { press() }
            return super.hitTest(point, with: event)
        }
        #endif
    }

    @MainActor
    private func make(_ c: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(c, name: "maurice")
        config.userContentController.addUserScript(WKUserScript(source: Self.noWebRTC, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let v = Web(frame: .zero, configuration: config)
        v.navigationDelegate = c
        #if os(iOS)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.isScrollEnabled = false
        v.scrollView.contentInsetAdjustmentBehavior = .never
        #else
        v.setValue(false, forKey: "drawsBackground")
        v.full = full
        #endif
        c.web = v
        return v
    }

    @MainActor
    private func update(_ v: WKWebView, _ c: Coordinator) {
        c.resized = resized
        c.open = open
        c.link = link
        c.run = run
        c.library = library
        c.result = result
        let was = c.context as NSDictionary
        c.context = context
        if c.html != html {
            c.html = html
            c.turn = turn
            c.start()
        } else if c.turn != turn {
            c.turn = turn
            c.resultChanged()
        } else if !was.isEqual(to: context) {
            c.contextChanged()
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var web: Web?
        var html: String?
        var turn = 0
        var result: JSONValue = .null
        var context: [String: Any] = [:]
        var resized: (CGFloat) -> Void = { _ in }
        var open: (String) async -> Bool = { _ in false }
        var link: (URL, Bool) async -> Bool = { _, _ in false }
        /// Said no to what it asked by itself: it does not ask so again.
        private var refused = false
        var run: (String, [String: Any], Bool) async throws -> [String: Any] = { _, _, _ in [:] }
        var library: (String) async -> String? = { _ in nil }
        private var starting = false
        private var ready = false
        private var closing = false
        private var dark: Bool { context["theme"] as? String == "dark" }

        func start() {
            guard let closed = ActionPage.closed else {
                guard !closing else { return }
                closing = true
                Task { if await ActionPage.close() != nil { closing = false; start() } }
                return
            }
            // Once in the list, adding it again changes nothing.
            web?.configuration.userContentController.add(closed)
            starting = true
            ready = false
            web?.loadHTMLString(ActionPage.shell, baseURL: nil)
        }

        func contextChanged() {
            web?.callAsyncJavaScript("scheme(dark)", arguments: ["dark": dark], in: nil, in: .page)
            if ready { send(["method": "ui/notifications/host-context-changed", "params": context]) }
        }

        func resultChanged() { if ready { send(["method": "ui/notifications/tool-result", "params": result.foundation]) } }

        /// The shell once, and the text given to its frame; nothing else, ever.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let frame = action.targetFrame else { return .cancel }
            if frame.isMainFrame {
                guard starting, action.navigationType == .other else { return .cancel }
                starting = false
                return .allow
            }
            return action.request.url?.absoluteString == "about:srcdoc" ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let html else { return }
            Task {
                let page = await filled(html)
                guard self.html == html else { return }
                webView.callAsyncJavaScript("show(html, dark)", arguments: ["html": page, "dark": dark], in: nil, in: .page)
            }
        }

        /// The libraries the view names, in their place: it has no address to
        /// fetch them from. One that does not come is left out, and the
        /// components show the figures themselves.
        private func filled(_ html: String) async -> String {
            var page = "", rest = html[...]
            while let m = rest.firstMatch(of: /<script src="maurice:([a-z0-9.]+@[0-9.]+)"><\/script>/) {
                page += rest[..<m.range.lowerBound]
                if let js = await library(String(m.1)) { page += "<script>\(js)</script>" }
                rest = rest[m.range.upperBound...]
            }
            return page + rest
        }

        /// The system ended its process: shown again rather than left blank.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { start() }

        private func send(_ message: [String: Any]) {
            var m = message
            m["jsonrpc"] = "2.0"
            guard let d = try? JSONSerialization.data(withJSONObject: m) else { return }
            web?.callAsyncJavaScript("deliver(m)", arguments: ["m": String(decoding: d, as: UTF8.self)], in: nil, in: .page)
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // A frame could reach this handler too: only what our shell passes on is heard.
            guard message.frameInfo.isMainFrame, let s = message.body as? String,
                  let m = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any],
                  m["jsonrpc"] as? String == "2.0", let method = m["method"] as? String else { return }
            let params = m["params"] as? [String: Any] ?? [:]
            guard let id = m["id"], id is NSNumber || id is String else { return note(method, params) }
            switch method {
            case "ui/initialize":
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                send(["id": id, "result": [
                    "protocolVersion": "2026-01-26",
                    "hostInfo": ["name": "Maurice", "version": version],
                    "hostCapabilities": ["serverTools": [String: Any](), "openLinks": [String: Any]()],
                    "hostContext": context,
                ]])
            case "ping":
                send(["id": id, "result": [String: Any]()])
            case "tools/call":
                let name = params["name"] as? String ?? "", given = params["arguments"] as? [String: Any] ?? [:]
                func say(_ text: String, wrong: Bool) { send(["id": id, "result": ["content": [["type": "text", "text": text]], "isError": wrong]]) }
                if name == "open_document" {
                    guard let file = given["id"] as? String, UUID(uuidString: file) != nil else { return say("open_document takes the id of a document.", wrong: true) }
                    Task { let done = await open(file); say(done ? "Opened." : "It could not be opened.", wrong: !done) }
                } else if name.wholeMatch(of: /[a-z0-9_]{1,48}/) != nil {
                    // Of a press in it, and not of what it does by itself: what changes
                    // a mailbox or a note waits for one.
                    let pressed = web?.pressed == true
                    Task {
                        do { send(["id": id, "result": try await run(name, given, pressed)]) }
                        catch APIError.server(404, _) { say("No action named \(name) in this project.", wrong: true) }
                        catch { say(L("chat.activity.action.failed"), wrong: true) }
                    }
                } else { say("No tool named \(name).", wrong: true) }
            case "ui/open-link":
                // A lasting yes counts just after a press only: without one the
                // member is asked, once, so that no view opens a page by itself.
                let pressed = web?.pressed == true
                guard pressed || !refused, let url = ViewLinks.url(params["url"] as? String ?? "") else {
                    return send(["id": id, "result": ["isError": true]])
                }
                Task {
                    let done = await link(url, pressed)
                    if !done, !pressed { refused = true }
                    send(["id": id, "result": ["isError": !done]])
                }
            default:
                send(["id": id, "error": ["code": -32601, "message": "Not offered here: \(method)"]])
            }
        }

        private func note(_ method: String, _ params: [String: Any]) {
            switch method {
            case "ui/notifications/initialized":
                ready = true
                send(["method": "ui/notifications/tool-input", "params": ["arguments": [String: Any]()]])
                send(["method": "ui/notifications/tool-result", "params": result.foundation])
            case "ui/notifications/size-changed":
                // Bounded: a page may ask for any height.
                if let h = params["height"] as? Double, h > 0 { resized(min(CGFloat(h), 12_000)) }
            default: break
            }
        }
    }
}

#if os(macOS)
extension ActionPage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ v: WKWebView, context: Context) { update(v, context.coordinator) }
    static func dismantleNSView(_ v: WKWebView, coordinator: Coordinator) { v.configuration.userContentController.removeAllScriptMessageHandlers() }
}
#else
extension ActionPage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ v: WKWebView, context: Context) { update(v, context.coordinator) }
    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) { v.configuration.userContentController.removeAllScriptMessageHandlers() }
}
#endif

// MARK: - A project's screen

/// What a project shows by itself, without a question asked (30 December 2026):
/// one of its actions, run as the screen opens, whose view has the main pane.
struct ScreenPage: View {
    @Environment(SessionStore.self) private var session
    @Environment(ProjectsStore.self) private var projects
    @Environment(\.mauriceTheme) private var theme
    let screen: ProjectsStore.OpenScreen
    var onOpenSidebar: () -> Void = {}
    var onToggleSidebar: () -> Void = {}

    @State private var shown: ProjectsStore.ScreenAnswer?
    @State private var turn = 0
    @State private var loading = false
    @State private var failure: String?

    private var badges: [ScreenBadge] { projects.screens[screen.project]?.first { $0.slug == screen.slug }?.badges ?? [] }
    private var barInWindow: Bool {
        #if os(macOS)
        true
        #else
        Platform.isPad
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            if !barInWindow {
                HStack(spacing: 10) { leading; Spacer(minLength: 8); trailing }.padding(.horizontal, 14).frame(minHeight: 56)
            }
            if let failure {
                VStack(spacing: 14) {
                    Text(session.localized("project.screen.failed")).font(.scaled(size: 16, weight: .semibold)).foregroundStyle(theme.ink)
                    if !failure.isEmpty { Text(failure).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).textSelection(.enabled) }
                    Button(session.localized("project.screen.reload")) { load() }.disabled(loading)
                }
                .multilineTextAlignment(.center).padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let shown {
                ActionFrame(html: shown.view, result: shown.result, project: screen.project, full: true, turn: turn, ran: { projects.screensMayHaveChanged(in: screen.project) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.bg)
        .modifier(PageBar(on: barInWindow, column: false, leading: { leading }, trailing: { trailing }))
        // Not `.task`, as for a note: a phone takes the pane down while it slides in.
        .onAppear { if shown == nil { load() } }
    }

    private var leading: some View {
        HStack(spacing: 8) {
            #if os(iOS)
            if Platform.isPad { SidebarToggle(action: onToggleSidebar) } else {
                Button(action: onOpenSidebar) { Image(systemName: "chevron.left").font(.scaled(size: 15, weight: .medium)).foregroundStyle(theme.ink).frame(width: 38, height: 38).contentShape(Circle()) }
                    .buttonStyle(.plain).accessibilityLabel(session.localized("note.back"))
            }
            #endif
            Text(shown?.title ?? screen.title).font(.scaled(size: 17, weight: .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            ScreenBadges(badges: badges)
        }
        .padding(.leading, barInWindow ? 4 : 0)
    }

    private var trailing: some View {
        Button(action: load) {
            Image(systemName: "arrow.clockwise").font(.scaled(size: 14, weight: .medium)).foregroundStyle(theme.ink)
                .opacity(loading ? 0 : 1).overlay { if loading { ProgressView().controlSize(.small) } }
                .frame(width: 38, height: 38).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(loading)
        .help(session.localized("project.screen.reload")).accessibilityLabel(session.localized("project.screen.reload"))
    }

    private func load() {
        guard !loading else { return }
        loading = true
        Task {
            let answer = await projects.open(screen)
            loading = false
            guard let answer else { failure = ""; return }
            if answer.result["isError"]?.isTrue == true { failure = answer.words; return }
            failure = nil
            shown = answer
            turn += 1
        }
    }
}

/// Beside a screen's title, in the column and in its bar.
struct ScreenBadges: View {
    @Environment(\.mauriceTheme) private var theme
    let badges: [ScreenBadge]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(badges.enumerated()), id: \.offset) { _, b in
                let ink = b.tone == "good" ? Color(hex: "1a7f45").legible(onDark: theme.isDark) : b.tone == "warn" ? Color(hex: "a65f00").legible(onDark: theme.isDark) : b.tone == "bad" ? Color(hex: "b3382c").legible(onDark: theme.isDark) : theme.inkSoft
                Text(b.text).font(.scaled(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(ink).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 1.5)
                    .background(ink.opacity(0.13), in: Capsule())
            }
        }
        .fixedSize()
    }
}

private extension JSONValue { var isTrue: Bool { if case .bool(true) = self { true } else { false } } }
