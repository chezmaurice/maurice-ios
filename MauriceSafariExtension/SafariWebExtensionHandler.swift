import AppKit
import Foundation
import SafariServices

/// The native half of the Safari extension (the web half is
/// clients/web-clipper, the same code as in Chrome and Firefox). Its popup
/// asks two things:
///
/// - `{type: "session"}` — answered with the name of the app it is part of
///   and the session the app published (BrowserSession), or the name alone
///   when no one is signed in: the popup then says so and offers to open the
///   app. It never asks for a code in Safari.
/// - `{type: "open"}` — brings the app forward, for that button. The Mac app
///   has no address of its own to open it by; an extension may launch the app
///   that contains it.
///
/// The popup can only ask because the manifest lists `nativeMessaging`:
/// without that permission Safari leaves `sendNativeMessage` out.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any]

        var reply: [String: Any] = ["app": "Maurice"]
        switch message?["type"] as? String {
        case "session":
            if let session = BrowserSession.read() {
                reply["serverUrl"] = session.serverUrl
                reply["token"] = session.token
                if let household = session.household { reply["household"] = household }
                if let member = session.member {
                    var who: [String: Any] = ["name": member.name]
                    if let color = member.color { who["color"] = color }
                    reply["member"] = who
                }
            }
        case "open":
            // …/Maurice.app/Contents/PlugIns/MauriceSafariExtension.appex
            let app = Bundle.main.bundleURL
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            if app.pathExtension == "app" {
                NSWorkspace.shared.openApplication(at: app, configuration: .init(), completionHandler: nil)
            }
        default:
            break
        }

        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}
