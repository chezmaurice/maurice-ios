import SwiftUI

/// What an action of a project would send: shown in the app's own window, whole,
/// for the view that asked may have been misled by what it shows.
@MainActor final class SendsAsked: Identifiable {
    struct Message: Identifiable {
        let id: String; let account: String; let to: [String]; let cc: [String]; let subject: String; let text: String; let reply: Bool
        init?(_ m: [String: Any]) {
            guard let token = m["token"] as? String, UUID(uuidString: token) != nil, let to = m["to"] as? [String], let text = m["text"] as? String else { return nil }
            id = token; self.to = to; self.text = text
            account = m["account"] as? String ?? ""; cc = m["cc"] as? [String] ?? []; subject = m["subject"] as? String ?? ""; reply = m["reply"] as? Bool ?? false
        }
    }
    let messages: [Message]
    private var answer: CheckedContinuation<Bool, Never>?
    init(messages: [Message], answer: CheckedContinuation<Bool, Never>) { self.messages = messages; self.answer = answer }
    func settle(_ yes: Bool) { answer?.resume(returning: yes); answer = nil }
}

struct SendsSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    let messages: [SendsAsked.Message]
    let done: (Bool) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(messages.count == 1 ? session.localized("send.title") : session.localized("send.title_many", messages.count))
                        .font(.scaled(size: 24, design: .serif)).foregroundStyle(theme.ink)
                    ForEach(messages) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            line("send.to", m.to.joined(separator: ", "))
                            if !m.cc.isEmpty { line("send.cc", m.cc.joined(separator: ", ")) }
                            if !m.account.isEmpty { line("send.from", m.account) }
                            line("send.subject", m.subject.isEmpty ? session.localized(m.reply ? "send.reply" : "send.no_subject") : m.subject)
                            Text(verbatim: m.text).font(.scaled(size: 15)).foregroundStyle(theme.ink).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                .background(RoundedRectangle(cornerRadius: 10).fill(theme.surfaceAlt))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
            .background(theme.surface)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(session.localized("send.no")) { done(false) }.tint(theme.ink) }
                ToolbarItem(placement: .confirmationAction) { Button(session.localized("send.yes")) { done(true) }.tint(theme.ink) }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 540, minHeight: 380, idealHeight: 520)
        #endif
    }

    private func line(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(session.localized(key)).font(.scaled(size: 13)).foregroundStyle(theme.inkMute)
            Text(verbatim: value).font(.scaled(size: 15)).foregroundStyle(theme.ink).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}
