import SwiftUI
import QuickLook
import WebKit

// A screen of a project (26 December 2026): a page the server makes from what
// the project's folder holds, complete in itself. It is shown from its text,
// in a web view that may go nowhere and is given no token; what it asks — to
// open one of the member's documents — the app does, after its own request.

struct ProjectScreen: Equatable, Identifiable { let id: String; let title: String }

struct ProjectScreenSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment
    let projectId: String
    let screen: ProjectScreen
    let accent: Color

    @State private var html: String?
    @State private var failed = false
    @State private var opening = false
    @State private var gone = false
    @State private var preview: URL?

    var body: some View {
        NavigationStack {
            ZStack {
                theme.surface.ignoresSafeArea()
                if let html {
                    PageView(html: html, open: { open($0) }).ignoresSafeArea(edges: .bottom)
                } else if failed {
                    VStack(spacing: 12) {
                        Text(session.localized("project.screen.failed")).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                            .multilineTextAlignment(.center)
                        Button(session.localized("project.screen.retry")) { Task { await load() } }.tint(accent.legible(onDark: theme.isDark))
                    }
                    .padding(24)
                } else {
                    ProgressView()
                }
                if opening { ProgressView().padding(18).background(RoundedRectangle(cornerRadius: 12).fill(theme.surfaceAlt)) }
            }
            .navigationTitle(screen.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.localized("common.done")) { dismiss() }.tint(theme.ink)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 860, minHeight: 520, idealHeight: 760)
        #endif
        .quickLookPreview($preview)
        .alert(session.localized("library.gone"), isPresented: $gone) { Button("OK") {} }
        .task(id: theme.isDark) { await load() }
    }

    private func hex(_ c: Color) -> String {
        let r = c.resolve(in: environment)
        return [r.red, r.green, r.blue].map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    private func load() async {
        guard let url = session.serverURL else { failed = true; return }
        failed = false
        let colours = "bg=\(hex(theme.surface))&ink=\(hex(theme.ink))&accent=\(hex(accent))"
        do {
            let file = try await APIClient(baseURL: url).download("/api/projects/\(projectId)/screens/\(screen.id)?\(colours)", token: session.tokenForActiveUser, fallbackName: "screen.html")
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            html = try String(contentsOf: file, encoding: .utf8)
        } catch is CancellationError {
        } catch { failed = html == nil }
    }

    private func open(_ d: PageView.Document) {
        guard !opening, let url = session.serverURL else { return }
        opening = true
        Task {
            do { preview = try await APIClient(baseURL: url).download("/api/files/\(d.id)/raw?download=1\(d.pdf ? "&as=pdf" : "")", token: session.tokenForActiveUser, fallbackName: "document") }
            catch { gone = true }
            opening = false
        }
    }
}

// MARK: - The web view

private struct PageView {
    struct Document { let id: String; let pdf: Bool }
    let html: String
    let open: (Document) -> Void

    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    private func make(_ c: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(c, name: "maurice")
        let v = WKWebView(frame: .zero, configuration: config)
        v.navigationDelegate = c
        #if os(iOS)
        v.isOpaque = false
        v.backgroundColor = .clear
        #else
        v.setValue(false, forKey: "drawsBackground")
        #endif
        return v
    }

    @MainActor
    private func update(_ v: WKWebView, _ c: Coordinator) {
        c.open = open
        guard c.shown != html else { return }
        c.shown = html
        c.loading = true
        v.loadHTMLString(html, baseURL: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var shown: String?
        var loading = false
        var open: (Document) -> Void = { _ in }

        /// The page itself, once each time it is given; nothing else, ever.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard loading, action.navigationType == .other, action.targetFrame?.isMainFrame == true else { return .cancel }
            loading = false
            return .allow
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let d = (message.body as? [String: Any])?["open"] as? [String: Any],
                  let id = d["id"] as? String, UUID(uuidString: id) != nil else { return }
            open(Document(id: id, pdf: d["pdf"] as? Bool ?? false))
        }

        /// The system ended its process: shown again rather than left blank.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard let shown else { return }
            loading = true
            webView.loadHTMLString(shown, baseURL: nil)
        }
    }
}

#if os(macOS)
extension PageView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ v: WKWebView, context: Context) { update(v, context.coordinator) }
    static func dismantleNSView(_ v: WKWebView, coordinator: Coordinator) { v.configuration.userContentController.removeAllScriptMessageHandlers() }
}
#else
extension PageView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ v: WKWebView, context: Context) { update(v, context.coordinator) }
    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) { v.configuration.userContentController.removeAllScriptMessageHandlers() }
}
#endif
