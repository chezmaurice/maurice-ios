import Foundation

/// The line above an empty conversation: written in advance, chosen here from
/// the hour and from when the member last wrote. No model, nothing sent.
///
/// The plain greeting comes back about every other time, so that the others
/// keep their charm; none of these comes twice running; and none remarks on
/// the member's habits (an hour, an absence), which would say we keep watch.
enum Greeting {
    enum Band: String { case morning, afternoon, evening, night }

    /// What the conversation list says of the member's pace; nil where the
    /// list could not be read: only the hour speaks then.
    struct Pace: Equatable {
        /// No conversation has a message yet.
        var first = false
        /// When they last wrote, in any conversation.
        var last: Date?
        /// When they last wrote alone with Maurice: in a shared one it may have been somebody else.
        var lastAlone: Date?
        /// Conversations begun today, alone with Maurice.
        var today = 0
    }

    /// The evening begins when it does in that language: "buenas noches" at six is early.
    static func band(hour: Int, language: String) -> Band {
        switch hour {
        case 5..<12: return .morning
        case 12..<(["es": 20, "pt": 19][language] ?? 18): return .afternoon
        case 12..<23: return .evening
        default: return .night
        }
    }

    /// The key of a line. `before`: the line shown last, a variant of which is not given again at once.
    static func key(band: Band, pace: Pace?, now: Date, before: String?, plain: Bool = .random()) -> String {
        let base = "chat.greeting."
        if let pace {
            if pace.first { return base + "welcome" }
            if let last = pace.last, now.timeIntervalSince(last) > 7 * 86_400 { return base + "return" }
        }
        var lines: [String] = []
        if let pace {
            if let last = pace.lastAlone, now.timeIntervalSince(last) < 2 * 3_600 { lines += ["back.1", "back.2"] }
            if pace.today >= 2 { lines += ["again.1", "again.2"] }
        }
        if lines.isEmpty { lines = [band.rawValue + ".2"] }
        guard !plain, let line = lines.map({ base + $0 }).filter({ $0 != before }).randomElement() else { return base + band.rawValue }
        return line
    }
}
