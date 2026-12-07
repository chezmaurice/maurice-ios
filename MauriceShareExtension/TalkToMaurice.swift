import UIKit

/// The other thing the share sheet does: instead of keeping the page, talk
/// about it. Nothing is asked here — the conversation is the app's, its
/// composer, its Maurice — so the page is only carried across: into the app
/// group's inbox (ShareInbox), then `maurice://share`, where a new
/// conversation opens with the article as a card above the field.
enum TalkToMaurice {
    enum Outcome { case opened, waiting, nothing, failed }

    static func hand(_ items: [NSExtensionItem], from responder: UIResponder, completion: @escaping (Outcome) -> Void) {
        SharedPageLoader.load(from: items) { page in
            guard let page else { return completion(.nothing) }
            do {
                try ShareInbox.put(page)
            } catch {
                return completion(.failed)
            }
            // Not opened: the page is in the inbox all the same, and the app
            // takes it the next time it comes to the front.
            completion(openApp(ShareInbox.openURL, from: responder) ? .opened : .waiting)
        }
    }

    /// Open the containing app.
    ///
    /// `extensionContext.open` does nothing from a share extension, and
    /// `UIApplication.open` is marked unavailable to extensions — but the
    /// application object is on the responder chain all the same. Its method is
    /// called through its implementation, since the compiler will not let the
    /// call be written.
    private static func openApp(_ url: URL, from start: UIResponder) -> Bool {
        var responder: UIResponder? = start
        while let current = responder {
            if let app = current as? UIApplication {
                let selector = NSSelectorFromString("openURL:options:completionHandler:")
                guard app.responds(to: selector) else { return false }
                typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                let open = unsafeBitCast(app.method(for: selector), to: Open.self)
                open(app, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }
}
