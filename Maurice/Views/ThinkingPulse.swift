import SwiftUI

// MARK: - Thinking pulse

/// The one progress mark of a turn — the animation that used to be a wave of
/// three dots: a dot breathing, with a ring that ripples out of it and fades.
/// (Four candidates were tried from Settings; this one was kept.)
struct ThinkingPulse: View {
    var color: Color = .secondary
    var size: CGFloat = 16

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            // A 1.6 s cycle: the ring leaves the dot at 0 and is gone by 1.
            let phase = (t / 1.6).truncatingRemainder(dividingBy: 1)
            let breath = 0.85 + 0.15 * sin(t * 2 * .pi / 1.6)
            ZStack {
                Circle()
                    .strokeBorder(color.opacity(0.7 * (1 - phase)), lineWidth: 1.2)
                    .frame(width: size * (0.35 + 0.65 * phase), height: size * (0.35 + 0.65 * phase))
                Circle()
                    .fill(color)
                    .frame(width: size * 0.38 * breath, height: size * 0.38 * breath)
            }
            .frame(width: size * 1.5, height: size)
        }
    }
}
