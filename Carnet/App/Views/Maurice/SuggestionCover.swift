import SwiftUI

// A suggestion's poster and kind, as the Maurice app draws them
// (maurice/app/Maurice/Views/CarnetSuggestions.swift: SuggestionCover, KindPill).

enum SuggestionKind {
    static let known: Set<String> = ["movies", "series", "books", "music", "podcasts", "games", "people", "articles", "posts"]

    static func label(_ kind: String) -> String {
        known.contains(kind) ? L("suggest.kind.\(kind)") : L("ask.kind.entry")
    }

    /// The glyph that stands in for a cover.
    static func symbol(_ kind: String) -> String {
        switch kind {
        case "movies": return "film"
        case "series": return "tv"
        case "books": return "book"
        case "music": return "music.note"
        case "podcasts": return "mic"
        case "games": return "gamecontroller"
        case "people": return "person"
        case "articles": return "doc.text"
        default: return "doc"
        }
    }
}

/// A portrait round, a sleeve square, a poster 2:3; the kind's glyph until it
/// loads, or when there is none.
struct SuggestionCover: View {
    let image: String?
    let kind: String
    var width: CGFloat = 46

    private var url: URL? {
        guard let image, !image.isEmpty else { return nil }
        if image.hasPrefix("http") { return URL(string: image) }
        return URL(string: CarnetAPI.baseURL + image)
    }

    private var height: CGFloat { kind == "music" || kind == "podcasts" || kind == "people" ? width : width * 3 / 2 }

    var body: some View {
        Group {
            if let url {
                SessionImage(url: url) { image in
                    if let image {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: width, height: height)
        .clipShape(kind == "people" ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 5)))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            CarnetTheme.inkMute.opacity(0.12)
            Image(systemName: SuggestionKind.symbol(kind))
                .font(.system(size: width * 0.36))
                .foregroundStyle(CarnetTheme.inkMute)
        }
    }
}

/// A picture fetched with the member's session when it is on the household's
/// own server (a garden cover, which a household may keep to those its entry
/// was shown to), without it anywhere else. AsyncImage cannot send a header.
struct SessionImage<Content: View>: View {
    let url: URL
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var image: UIImage?
    @State private var loadedFor: URL?

    var body: some View {
        content(loadedFor == url ? image : nil)
            .task(id: url) {
                var request = CarnetAPI.householdRequest(url: url)
                request.timeoutInterval = 15
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let img = UIImage(data: data) else { return }
                image = img
                loadedFor = url
            }
    }
}

/// The kind of entry, written out, with its glyph: two offers can share a title.
struct SuggestionKindPill: View {
    let kind: String

    var body: some View {
        Label(SuggestionKind.label(kind), systemImage: SuggestionKind.symbol(kind))
            .labelStyle(.titleAndIcon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(CarnetTheme.inkSoft)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(CarnetTheme.inkMute.opacity(0.12)))
            .fixedSize()
    }
}
