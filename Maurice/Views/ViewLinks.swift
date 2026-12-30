import SwiftUI

/// The addresses a project's view may ask the app to open. The view opens
/// nothing itself: an address can carry out what the view has read. So it is
/// shown whole and asked about, unless the member said yes to that site for
/// that project.
enum ViewLinks {
    /// What the browser or the mail app opens. Nothing that would start another
    /// app, no name and password in the address, no address too long to be read.
    static func url(_ text: String) -> URL? {
        guard text.count <= 2_000, let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "https", "http": return url.host()?.isEmpty == false && url.user() == nil && url.password() == nil ? url : nil
        case "mailto": return url
        default: return nil
        }
    }

    /// What a lasting yes is given to: a site reached securely, by its full
    /// name. Mail and plain http are asked about every time.
    static func site(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return url.port.map { $0 == 443 ? host : "\(host):\($0)" } ?? host
    }

    private static let key = "view.links.sites"
    private static func place(_ member: String?, _ project: String) -> String { "\(member ?? "")|\(project)" }
    private static func all(_ store: UserDefaults) -> [String: [String]] { store.dictionary(forKey: key) as? [String: [String]] ?? [:] }

    static func sites(member: String?, project: String, store: UserDefaults = .standard) -> [String] {
        all(store)[place(member, project)] ?? []
    }
    static func allows(_ url: URL, member: String?, project: String, store: UserDefaults = .standard) -> Bool {
        site(url).map { sites(member: member, project: project, store: store).contains($0) } ?? false
    }
    static func allow(_ url: URL, member: String?, project: String, store: UserDefaults = .standard) {
        guard let site = site(url) else { return }
        var now = all(store)
        now[place(member, project)] = Array(Set(now[place(member, project)] ?? []).union([site])).sorted()
        store.set(now, forKey: key)
    }
    static func forget(member: String?, project: String, store: UserDefaults = .standard) {
        var now = all(store)
        now[place(member, project)] = nil
        store.set(now, forKey: key)
    }

    @MainActor static func open(_ url: URL) async -> Bool {
        #if os(iOS)
        await UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }
}

/// An address waiting for the member's yes.
struct LinkAsked: Identifiable {
    let id = UUID()
    let url: URL
    let answer: CheckedContinuation<Bool, Never>
}
