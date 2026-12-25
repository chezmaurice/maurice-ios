import SwiftUI

// The "Evolution" tab of the themes (25 December 2026): a board, where a
// theme's area is the attention it received in a period; a map, the same
// subjects for everyone, lit by the member's own conversations; and a slider
// that moves both through time. Every figure opens on the items it rests on.

// MARK: - Colours

/// Tints for the board. A tile always carries its name, so the tint helps to
/// follow it from one quarter to the next and never has to be recognised alone.
enum EvolutionTint {
    static let all: [Color] = [0x8fd3ff, 0xff9fb8, 0xffd166, 0x9be3c0, 0xc9b6ff, 0xffb38a, 0x5fb4e8,
                               0xf3e9a8, 0xe79ad8, 0x7fd1c7, 0xc4ccd8, 0xf58b7a, 0xa9c46c].map(rgb)
    static func of(_ i: Int) -> Color { all[((i % all.count) + all.count) % all.count] }
    static let ink = rgb(0x071b30)
    static let night = rgb(0x0a2540)
    static let light = rgb(0x8fd3ff)
    static func rgb(_ v: Int) -> Color {
        Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

// MARK: - The board's geometry

/// A treemap whose cuts are decided once, on the whole history: from one
/// quarter to the next a tile grows or shrinks where it is, it does not jump.
struct SteadyBoard {
    private indirect enum Node { case leaf(Int), cut(Node, Node) }
    private let root: Node?
    private let whole: [Double]

    init(whole: [Double]) {
        self.whole = whole.map { max($0, 0.0001) }
        root = whole.isEmpty ? nil : Self.tree(Array(whole.indices).sorted { whole[$0] > whole[$1] }, self.whole)
    }

    private static func tree(_ ids: [Int], _ w: [Double]) -> Node {
        if ids.count == 1 { return .leaf(ids[0]) }
        let total = ids.reduce(0) { $0 + w[$1] }
        var sum = 0.0, k = 0
        while k < ids.count - 1, k == 0 || sum + w[ids[k]] / 2 < total / 2 { sum += w[ids[k]]; k += 1 }
        return .cut(tree(Array(ids[..<k]), w), tree(Array(ids[k...]), w))
    }

    private func weight(_ n: Node, _ w: [Double]) -> Double {
        switch n { case .leaf(let i): w[i]; case .cut(let a, let b): weight(a, w) + weight(b, w) }
    }

    func frames(_ w: [Double], in size: CGSize) -> [CGRect] {
        var out = Array(repeating: CGRect.zero, count: whole.count)
        guard let root, weight(root, w) > 0 else { return out }
        let all = CGRect(origin: .zero, size: size)
        lay(root, w, all, all, &out)
        return out
    }

    private func lay(_ n: Node, _ w: [Double], _ r: CGRect, _ ref: CGRect, _ out: inout [CGRect]) {
        guard case .cut(let a, let b) = n else {
            if case .leaf(let i) = n { out[i] = r }
            return
        }
        let total = weight(n, w)
        let f = total > 0 ? weight(a, w) / total : 0.5
        let g = weight(a, whole) / weight(n, whole)
        let across = ref.width >= ref.height
        func cut(_ r: CGRect, _ f: Double) -> (CGRect, CGRect) {
            across ? r.divided(atDistance: r.width * f, from: .minXEdge) : r.divided(atDistance: r.height * f, from: .minYEdge)
        }
        let (ra, rb) = cut(r, f), (fa, fb) = cut(ref, g)
        lay(a, w, ra, fa, &out)
        lay(b, w, rb, fb, &out)
    }
}

struct BoardTile: Identifiable {
    let id: String
    let name: String
    let tint: Color
    /// Per quarter.
    let values: [Double]
}

/// The tiles for one position of the slider. `period` nil = the whole history.
struct EvolutionBoard: View {
    let tiles: [BoardTile]
    let period: Int?
    var onTap: ((BoardTile) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.mauriceTheme) private var theme

    /// The quarter counts double, its neighbours half: one quiet month does
    /// not empty a theme.
    static func value(_ v: [Double], _ q: Int?) -> Double {
        guard let q else { return v.reduce(0, +) }
        return (q > 0 ? v[q - 1] / 2 : 0) + v[q] + (q + 1 < v.count ? v[q + 1] / 2 : 0)
    }

    var body: some View {
        let now = tiles.map { Self.value($0.values, period) }
        let total = now.reduce(0, +)
        GeometryReader { geo in
            let frames = SteadyBoard(whole: tiles.map { Self.value($0.values, nil) }).frames(now, in: geo.size)
            ZStack(alignment: .topLeading) {
                ForEach(Array(tiles.enumerated()), id: \.element.id) { i, tile in
                    let r = frames[i]
                    let share = total > 0 ? now[i] / total : 0
                    Button { onTap?(tile) } label: { label(tile, share: share, size: r.size) }
                        .buttonStyle(.plain)
                        .allowsHitTesting(onTap != nil)
                        .frame(width: max(0, r.width - 2), height: max(0, r.height - 2))
                        // The lighter tints of a theme are cut with white, on a dark screen too.
                        .background(tile.tint).background(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .opacity(share > 0 ? 1 : 0)
                        .offset(x: r.minX + 1, y: r.minY + 1)
                        .accessibilityLabel(Text("\(tile.name), \(share.formatted(.percent.precision(.fractionLength(0))))"))
                        .accessibilityHidden(share == 0)
                        .help(tile.name)
                }
            }
            .animation(still ? nil : .easeInOut(duration: 0.6), value: period)
        }
        .background(theme.surfaceAlt)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    /// The name where there is room to read it; the list below has them all.
    private func label(_ tile: BoardTile, share: Double, size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if size.width > 62, size.height > 26 {
                Text(tile.name)
                    .font(.system(size: size.width > 150 && size.height > 70 ? 16 : 12, weight: .semibold))
                    .lineLimit(size.height > 60 ? 3 : 1).minimumScaleFactor(0.8)
                if size.height > 54 {
                    Text(share.formatted(.percent.precision(.fractionLength(0)))).font(.system(size: 11))
                }
            }
        }
        .foregroundStyle(EvolutionTint.ink)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 7).padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }
}

/// A theme's quarters as thin bars, the one shown in full ink.
struct QuarterBars: View {
    let values: [Double]
    let period: Int?
    let tint: Color
    var body: some View {
        let top = max(values.max() ?? 0, 0.001)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(values.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(tint.opacity(period == nil || period == i ? 1 : 0.35))
                    .frame(height: max(1, 26 * values[i] / top))
            }
        }
        .frame(height: 26, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

// MARK: - The map

struct EvolutionMapView: View {
    let map: EvolutionMap
    let period: Int?
    /// 0 conversations, 1 reading, 2 mail
    let shown: Set<Int>
    @Binding var topic: Int?
    @Environment(SessionStore.self) private var session

    private static func layer(_ kind: Double) -> Int { kind == 0 ? 0 : kind == 3 ? 2 : 1 }
    private static let inset: CGFloat = 26

    /// How many conversations and readings of the period stand nearest to each
    /// subject: which names are worth writing.
    private func lit(_ points: [[Double]]) -> [Int] {
        var n = Array(repeating: 0, count: map.topics.count)
        for p in points {
            var best = 0, at = Double.infinity
            for (i, t) in map.topics.enumerated() {
                let d = (t.x - p[0]) * (t.x - p[0]) + (t.y - p[1]) * (t.y - p[1])
                if d < at { at = d; best = i }
            }
            n[best] += 1
        }
        return n
    }

    private func place(_ x: Double, _ y: Double, _ size: CGSize) -> CGPoint {
        CGPoint(x: Self.inset + x * (size.width - 2 * Self.inset), y: Self.inset + y * (size.height - 2 * Self.inset))
    }

    var body: some View {
        let points = map.points.filter { p in
            p.count == 6 && shown.contains(Self.layer(p[5])) && (period == nil || period == Int(p[2]))
        }
        let counts = lit(points)
        GeometryReader { geo in
            Canvas { ctx, size in
                for t in map.topics {
                    let c = place(t.x, t.y, size)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 1, y: c.y - 1, width: 2, height: 2)), with: .color(.white.opacity(0.28)))
                }
                let faint = points.count > 1500 ? 0.16 : points.count > 300 ? 0.32 : 0.6
                for p in points where p[5] == 0 || p[5] == 3 {
                    let c = place(p[0], p[1], size), r = 1.4 + p[4] * 0.45
                    let color = p[5] == 0 ? EvolutionTint.light : EvolutionTint.rgb(0xffd166)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(color.opacity(faint)))
                }
                // Reading is another nature: another mark, not another tint.
                for p in points where p[5] == 1 || p[5] == 2 {
                    let c = place(p[0], p[1], size), r = p[5] == 2 ? 4.0 : 3.0
                    var d = Path()
                    d.move(to: CGPoint(x: c.x, y: c.y - r)); d.addLine(to: CGPoint(x: c.x + r, y: c.y))
                    d.addLine(to: CGPoint(x: c.x, y: c.y + r)); d.addLine(to: CGPoint(x: c.x - r, y: c.y)); d.closeSubpath()
                    ctx.fill(d, with: .color(.white.opacity(0.9)))
                }
                write(ctx, size, counts)
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                let near = map.topics.indices.min { a, b in
                    distance(map.topics[a], tap.location, geo.size) < distance(map.topics[b], tap.location, geo.size)
                }
                topic = near.flatMap { distance(map.topics[$0], tap.location, geo.size) < 44 ? $0 : nil }
            })
        }
        .background(EvolutionTint.night)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(Text(session.localized("evolution.map")))
    }

    private func distance(_ t: EvolutionMap.Topic, _ p: CGPoint, _ size: CGSize) -> CGFloat {
        let c = place(t.x, t.y, size)
        return hypot(c.x - p.x, c.y - p.y)
    }

    /// The names of the most lit subjects, those that fit without touching
    /// another; the chosen one always.
    private func write(_ ctx: GraphicsContext, _ size: CGSize, _ counts: [Int]) {
        var taken: [CGRect] = []
        let order = counts.indices.filter { counts[$0] > 0 && $0 != topic }.sorted { counts[$0] > counts[$1] }
        for (rank, i) in ((topic.map { [$0] } ?? []) + order).prefix(60).enumerated() {
            let t = map.topics[i], chosen = i == topic
            let text = ctx.resolve(Text(t.name).font(.system(size: chosen ? 13 : 11, weight: chosen || rank < 6 ? .semibold : .regular))
                .foregroundStyle(chosen ? EvolutionTint.rgb(0xff9fb8) : .white))
            let s = text.measure(in: CGSize(width: 130, height: 40))
            var c = place(t.x, t.y, size)
            c.x = min(max(c.x, s.width / 2 + 4), size.width - s.width / 2 - 4)
            c.y = min(max(c.y - s.height / 2 - 4, s.height / 2 + 2), size.height - s.height / 2 - 2)
            let r = CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
            guard chosen || !taken.contains(where: { $0.intersects(r.insetBy(dx: -5, dy: -2)) }) else { continue }
            taken.append(r)
            ctx.fill(Path(roundedRect: r.insetBy(dx: -4, dy: -1), cornerRadius: 4), with: .color(EvolutionTint.night.opacity(0.72)))
            ctx.draw(text, in: r)
        }
    }
}

// MARK: - The tab

struct EvolutionTab: View {
    let store: EvolutionStore
    /// Called once a conversation is chosen: the sheet closes, the chat shows.
    var onOpen: () -> Void
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    @State private var onMap = false
    /// The slider: a quarter, or one past the last for the whole history.
    @State private var step = 0.0
    @State private var placed = false
    @State private var playing = false
    @State private var open: String?
    @State private var topic: Int?
    @State private var layers: Set<Int> = [0, 1]
    @State private var renaming: (id: String, name: String)?
    @State private var starting = false
    /// The items to show, from a tile of the board.
    @State private var asked: EvolutionQuery?

    var body: some View {
        Group {
            switch store.evolution?.state {
            case "ready": ready
            case "pending", "running": waiting
            default: EvolutionTooLittle(history: store.evolution?.history)
            }
        }
        .navigationDestination(item: $asked) { EvolutionItemsPage(query: $0, store: store, onOpen: onOpen) }
        .task(id: store.evolution?.state) { await store.follow() }
        .task(id: playing) { await play() }
        .alert(session.localized("evolution.rename"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(session.localized("evolution.rename"), text: Binding(get: { renaming?.name ?? "" }, set: { renaming?.name = $0 }))
            Button(session.localized("common.cancel"), role: .cancel) {}
            Button(session.localized("common.save")) {
                if let r = renaming { Task { await store.rename(r.id, to: r.name) } }
            }
        }
    }

    // MARK: Before the first calculation

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.localized("evolution.pending")).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if store.evolution?.state == "running" || starting {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(session.localized("evolution.running")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
                }
            } else {
                Button(session.localized("evolution.start")) {
                    starting = true
                    Task { await store.start(); starting = false }
                }
                .glassProminentButton()
            }
        }
    }

    // MARK: The view

    private var themes: [EvolutionTheme] { store.evolution?.themes ?? [] }
    private var quarters: [EvolutionQuarter] { store.evolution?.quarters ?? [] }
    private var period: Int? { Int(step) >= quarters.count ? nil : Int(step) }
    private var byMail: Bool { store.evolution?.lead == "mail" }
    private var opened: EvolutionTheme? { themes.first { $0.id == open } }

    private func values(_ s: EvolutionSub) -> [Double] { byMail ? s.received.map(Double.init) : s.asked }
    private func values(_ t: EvolutionTheme) -> [Double] {
        t.subs.reduce(into: Array(repeating: 0, count: quarters.count)) { sum, s in
            for (i, v) in values(s).enumerated() where i < sum.count { sum[i] += v }
        }
    }

    private var tiles: [BoardTile] {
        if let t = opened {
            let tint = EvolutionTint.of(t.color)
            return t.subs.enumerated().map { i, s in
                BoardTile(id: s.id, name: s.name, tint: tint.opacity(1 - 0.5 * Double(i) / Double(max(t.subs.count, 1))), values: values(s))
            }
        }
        return themes.map { BoardTile(id: $0.id, name: $0.name, tint: EvolutionTint.of($0.color), values: values($0)) }
    }

    private func label(_ q: EvolutionQuarter) -> String { String(format: session.localized("evolution.quarter"), q.quarter, String(q.year)) }
    private var periodLabel: String { period.map { label(quarters[$0]) } ?? session.localized("evolution.all") }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 14) {
            if store.evolution?.map != nil {
                Picker("", selection: $onMap) {
                    Text(session.localized("evolution.board")).tag(false)
                    Text(session.localized("evolution.map")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            time
            if onMap, let map = store.evolution?.map { mapPart(map) } else { boardPart }
            changes
            if let run = store.evolution?.run, let next = parseServerDate(run.next_at), let at = parseServerDate(run.at) {
                Text(String(format: session.localized("evolution.rhythm"), at.formatted(date: .abbreviated, time: .omitted), next.formatted(date: .abbreviated, time: .omitted)))
                    .font(.scaled(size: 12)).foregroundStyle(theme.inkMute).fixedSize(horizontal: false, vertical: true)
            }
            if let letters = store.evolution?.letters {
                Toggle(isOn: Binding(get: { letters }, set: { on in Task { await store.setLetters(on) } })) {
                    Text(session.localized("evolution.letters")).font(.scaled(size: 13)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.switch)
            }
        }
        .onAppear {
            if !placed { step = Double(quarters.count); placed = true }
        }
    }

    private var time: some View {
        HStack(spacing: 12) {
            Button { if !playing, period == nil { step = 0 }; playing.toggle() } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.scaled(size: 14)).frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(theme.ink)
            .accessibilityLabel(Text(session.localized(playing ? "evolution.pause" : "evolution.play")))
            Slider(value: $step, in: 0...Double(max(quarters.count, 1)), step: 1) { editing in if editing { playing = false } }
                .accessibilityLabel(Text(session.localized("evolution.period")))
                .accessibilityValue(Text(periodLabel))
            Text(periodLabel).font(.scaled(size: 13, weight: .medium)).foregroundStyle(theme.ink)
                .monospacedDigit().frame(width: 92, alignment: .trailing).lineLimit(2).multilineTextAlignment(.trailing)
        }
    }

    private func play() async {
        while playing, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(still ? 1.8 : 1.1))
            guard playing, !Task.isCancelled else { return }
            if Int(step) >= quarters.count { playing = false } else { step += 1 }
        }
    }

    @ViewBuilder private var boardPart: some View {
        if let t = opened {
            VStack(alignment: .leading, spacing: 4) {
                Button { withAnimation(still ? nil : .easeInOut(duration: 0.25)) { open = nil } } label: {
                    Label(session.localized("evolution.back"), systemImage: "chevron.left").font(.scaled(size: 13))
                }
                .buttonStyle(.plain).foregroundStyle(theme.inkSoft).frame(minHeight: 32)
                Text(t.name).font(.scaled(size: 19, weight: .semibold)).foregroundStyle(theme.ink)
                Text(t.text).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).fixedSize(horizontal: false, vertical: true)
            }
        }
        EvolutionBoard(tiles: tiles, period: period) { tile in
            if opened != nil { asked = query(tile.name, node: tile.id) }
            else { withAnimation(still ? nil : .easeInOut(duration: 0.25)) { open = tile.id } }
        }
        .frame(height: 330)
        Text(session.localized("evolution.board_hint")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
            .fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 0) {
            if let t = opened {
                ForEach(t.subs) { s in
                    NavigationLink(value: query(s.name, node: s.id)) {
                        row(s.name, note: tally([s]), values: values(s), tint: EvolutionTint.of(t.color))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button(session.localized("evolution.rename")) { renaming = (s.id, s.name) } }
                }
            } else {
                ForEach(themes) { t in
                    Button { withAnimation(still ? nil : .easeInOut(duration: 0.25)) { open = t.id } } label: {
                        row(t.name, note: tally(t.subs), values: values(t), tint: EvolutionTint.of(t.color))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { Button(session.localized("evolution.rename")) { renaming = (t.id, t.name) } }
                }
            }
        }
    }

    private func query(_ title: String, node: String? = nil, topic: Int? = nil) -> EvolutionQuery {
        let q = period.map { quarters[$0] }
        return EvolutionQuery(title: title, node: node, topic: topic, year: q?.year, quarter: q?.quarter)
    }

    /// The three natures apart: what one asks, reads and receives.
    private func tally(_ subs: [EvolutionSub]) -> String {
        func n(_ v: [Int]) -> Int { period.map { $0 < v.count ? v[$0] : 0 } ?? v.reduce(0, +) }
        let asked = subs.reduce(0) { $0 + n($1.conversations) }
        let read = subs.reduce(0) { $0 + n($1.read) }
        let mail = subs.reduce(0) { $0 + n($1.received) }
        var parts = [String(format: session.localized("evolution.n_conversations"), asked)]
        if read > 0 { parts.append(String(format: session.localized("evolution.n_read"), read)) }
        if mail > 0 { parts.append(String(format: session.localized("evolution.n_mail"), mail)) }
        return parts.joined(separator: " · ")
    }

    private func row(_ name: String, note: String, values: [Double], tint: Color) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 10, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(2)
                Text(note).font(.scaled(size: 11)).foregroundStyle(theme.inkMute).lineLimit(2)
            }
            Spacer(minLength: 8)
            QuarterBars(values: values, period: period, tint: tint).frame(width: 96)
            Image(systemName: "chevron.right").font(.scaled(size: 10, weight: .semibold)).foregroundStyle(theme.inkMute)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { theme.rule.frame(height: 0.5) }
        .contentShape(Rectangle())
    }

    @ViewBuilder private func mapPart(_ map: EvolutionMap) -> some View {
        EvolutionMapView(map: map, period: period, shown: layers, topic: $topic)
            .aspectRatio(0.95, contentMode: .fit)
            .frame(maxHeight: 520)
        FlowRow(spacing: 8) {
            layerToggle(0, "evolution.layer.asked", "circle.fill")
            layerToggle(1, "evolution.layer.read", "diamond.fill")
            if (store.evolution?.counts?["mail"] ?? 0) > 0 { layerToggle(2, "evolution.layer.received", "envelope.fill") }
        }
        if let i = topic, i < map.topics.count {
            NavigationLink(value: query(map.topics[i].name, topic: i)) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(map.topics[i].name).font(.scaled(size: 15, weight: .semibold)).foregroundStyle(theme.ink)
                        Text(session.localized("evolution.topic_open")).font(.scaled(size: 12)).foregroundStyle(theme.inkSoft)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(theme.inkMute)
                }
                .padding(12)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.ruleHard, lineWidth: 0.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        Text(session.localized("evolution.map_hint")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func layerToggle(_ i: Int, _ key: String, _ symbol: String) -> some View {
        let on = layers.contains(i)
        return Button { if on { layers.remove(i) } else { layers.insert(i) } } label: {
            Label(session.localized(key), systemImage: symbol).font(.scaled(size: 12))
                .foregroundStyle(on ? theme.ink : theme.inkMute)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .background(Capsule().fill(on ? theme.surfaceAlt : .clear))
                .overlay(Capsule().strokeBorder(theme.ruleHard, lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var changes: some View {
        if let list = store.evolution?.changes, !list.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(session.localized("evolution.changes")).font(.scaled(size: 14, weight: .semibold)).foregroundStyle(theme.ink)
                ForEach(list.prefix(8), id: \.id) { c in
                    Text(sentence(c)).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func sentence(_ c: EvolutionChange) -> String {
        if c.type == "split" || c.type == "merged" {
            return String(format: session.localized("evolution.change.\(c.type)"), c.name, c.other_name ?? "")
        }
        return String(format: session.localized("evolution.change.\(c.type)"), c.name)
    }
}

/// Chips that wrap.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        walk(subviews, proposal.width ?? .infinity) { _, _ in }
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = walk(subviews, bounds.width) { i, p in
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }
    private func walk(_ views: Subviews, _ width: CGFloat, _ put: (Int, CGPoint) -> Void) -> CGSize {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for (i, v) in views.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += line + spacing; line = 0 }
            put(i, CGPoint(x: x, y: y))
            x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + line)
    }
}

// MARK: - What a figure rests on

struct EvolutionItemsPage: View {
    let query: EvolutionQuery
    let store: EvolutionStore
    var onOpen: () -> Void
    @Environment(ChatService.self) private var chat
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @State private var found: EvolutionItems?
    @State private var failed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let found {
                    if found.items.isEmpty {
                        Text(session.localized("evolution.items.none")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
                    }
                    ForEach(found.items) { item in
                        if let action = action(item) {
                            Button(action: action) { row(item, opens: true) }.buttonStyle(.plain)
                        } else {
                            row(item, opens: false)
                        }
                    }
                    if found.total > found.items.count {
                        Text(String(format: session.localized("evolution.items.more"), found.items.count, found.total))
                            .font(.scaled(size: 12)).foregroundStyle(theme.inkMute).padding(.top, 12)
                    }
                } else if failed {
                    Text(session.localized("evolution.items.failed")).font(.scaled(size: 13)).foregroundStyle(theme.inkSoft)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                }
            }
            .padding(18)
        }
        .background(theme.surface)
        .navigationTitle(query.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { found = await store.items(query); failed = found == nil }
    }

    /// A conversation opens in the chat, an entry of the garden in Carnet.
    /// The mail's digests and the library's books have no page to go to here.
    private func action(_ item: EvolutionItem) -> (() -> Void)? {
        if item.kind == "conversation" {
            return { onOpen(); Task { await chat.selectConversation(item.id) } }
        }
        if AppSections.holdsCarnet, item.kind == "article" || item.kind == "book", !item.id.hasPrefix("library/") {
            return { onOpen(); AppSections.shared.openEntry(item.id) }
        }
        return nil
    }

    private func row(_ item: EvolutionItem, opens: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: ["conversation": "bubble.left", "article": "doc.text", "book": "book", "mail": "envelope"][item.kind] ?? "circle")
                .font(.scaled(size: 12)).foregroundStyle(theme.inkMute).frame(width: 18)
            Text(item.title.isEmpty ? session.localized("chat.new_conversation") : item.title)
                .font(.scaled(size: 14)).foregroundStyle(theme.ink).lineLimit(2)
            Spacer(minLength: 8)
            if let at = parseServerDate(item.at + " 12:00:00") {
                Text(at.formatted(date: .abbreviated, time: .omitted)).font(.scaled(size: 11)).foregroundStyle(theme.inkMute)
            }
        }
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { theme.rule.frame(height: 0.5) }
        .contentShape(Rectangle())
    }
}

// MARK: - Not enough yet

/// Bring what one already said elsewhere, or one's mail: the two ways to have
/// a history here at once. In both tabs when there is too little.
struct EvolutionImportButtons: View {
    @Environment(SessionStore.self) private var session
    @Environment(BudgetStore.self) private var budget
    @Environment(StoreStore.self) private var storeFront
    @Environment(\.mauriceTheme) private var theme
    @State private var pane: SettingsView.Pane?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            button("evolution.import.chats", "square.and.arrow.down", .importChats)
            button("evolution.import.mail", "envelope", .mail)
            Text(session.localized("evolution.import.mail_note")).font(.scaled(size: 12)).foregroundStyle(theme.inkMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: Binding(get: { pane != nil }, set: { if !$0 { pane = nil } })) {
            SettingsView(initialPane: pane)
                .environment(session).environment(budget).environment(storeFront)
                .environment(\.mauriceTheme, theme)
        }
    }

    private func button(_ key: String, _ symbol: String, _ to: SettingsView.Pane) -> some View {
        Button { pane = to } label: {
            Label(session.localized(key), systemImage: symbol).font(.scaled(size: 14)).frame(maxWidth: .infinity, minHeight: 30)
        }
        .glassBorderedButton()
        .tint(theme.ink)
    }
}

struct EvolutionTooLittle: View {
    let history: EvolutionHistory?
    @Environment(SessionStore.self) private var session
    @Environment(\.mauriceTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var quarter = 0

    /// An invented person: six interests over eight quarters.
    private static let example: [(String, [Double])] = [
        ("evolution.example.garden", [9, 7, 3, 2, 6, 9, 3, 2]),
        ("evolution.example.italian", [0, 1, 4, 8, 9, 7, 5, 4]),
        ("evolution.example.work", [8, 8, 7, 6, 4, 3, 5, 6]),
        ("evolution.example.cooking", [3, 3, 4, 4, 5, 4, 3, 4]),
        ("evolution.example.astronomy", [0, 0, 0, 1, 2, 5, 8, 9]),
        ("evolution.example.parents", [2, 2, 3, 3, 2, 3, 4, 4]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.localized("evolution.little.title")).font(.scaled(size: 18, weight: .semibold)).foregroundStyle(theme.ink)
            Text(session.localized("evolution.little.body")).font(.scaled(size: 14)).foregroundStyle(theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let h = history, let have = h.counts["conversation"] {
                Text(String(format: session.localized("evolution.little.have"), have, max(0, h.span_days / 30)))
                    .font(.scaled(size: 13)).foregroundStyle(theme.inkMute).fixedSize(horizontal: false, vertical: true)
            }
            EvolutionImportButtons()
            VStack(alignment: .leading, spacing: 8) {
                Text(session.localized("evolution.example")).font(.scaled(size: 12, weight: .semibold)).foregroundStyle(theme.inkSoft)
                EvolutionBoard(tiles: Self.example.enumerated().map { i, e in
                    BoardTile(id: e.0, name: session.localized(e.0), tint: EvolutionTint.of(i), values: e.1)
                }, period: still ? nil : quarter)
                .frame(height: 210)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(session.localized("evolution.example")))
            }
            .padding(.top, 6)
        }
        .task {
            guard !still else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { quarter = (quarter + 1) % 8 }
            }
        }
    }
}
