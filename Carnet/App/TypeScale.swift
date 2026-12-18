import SwiftUI
import Observation
#if os(iOS)
import UIKit
#endif

// MARK: - The member's text size

/// The text size the member chose in iOS (Settings → Display → Text Size, or
/// Accessibility → Larger Text), applied to the app's own point sizes.
///
/// The screens are drawn in explicit sizes (`.scaled(size: 12.5)`), tuned at
/// the standard setting; each is multiplied by what the system's body style
/// does at the member's setting, so the whole page keeps its proportions.
/// A view that asks for a size while its body runs is redrawn when the
/// setting changes: `revision` is what it reads.
///
/// On the Mac there is no such setting and a size is returned as it is.
@Observable
final class TypeScale {
    static let shared = TypeScale()

    /// Moves when the member changes the text size or Bold Text.
    private(set) var revision = 0

    private init() {
        #if os(iOS)
        for name in [UIContentSizeCategory.didChangeNotification,
                     UIAccessibility.boldTextStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.revision += 1
            }
        }
        #endif
    }

    /// Bold Text (Settings → Accessibility → Display). The system draws its
    /// own fonts heavier by itself; this is for what keeps laid-out text.
    static var boldText: Bool {
        #if os(iOS)
        _ = shared.revision
        return UIAccessibility.isBoldTextEnabled
        #else
        return false
        #endif
    }

    #if os(iOS)
    /// Where the labels, lists and controls stop growing. Past it the
    /// screens' fixed parts (icons in their boxes, rows of several columns)
    /// no longer hold the text; the text of a conversation goes on growing.
    static let chromeLimit: UIContentSizeCategory = .accessibilityMedium
    #endif

    /// `size` at the member's setting. `unbounded` is for running text that
    /// wraps freely (a reply, a note): it follows the largest accessibility
    /// sizes too.
    func value(_ size: CGFloat, unbounded: Bool = false) -> CGFloat {
        #if os(iOS)
        _ = revision
        var category = UIScreen.main.traitCollection.preferredContentSizeCategory
        if !unbounded, category > Self.chromeLimit { category = Self.chromeLimit }
        return UIFontMetrics(forTextStyle: .body).scaledValue(
            for: size, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        #else
        return size
        #endif
    }

    /// A point size at the member's setting, outside a `Font`: a line
    /// spacing, the height of a row that holds one line of text.
    static func scaled(_ size: CGFloat, unbounded: Bool = false) -> CGFloat {
        shared.value(size, unbounded: unbounded)
    }
}

extension Font {
    /// The system font at `size` points at the standard text size, larger or
    /// smaller with the member's setting. Use it wherever text is set;
    /// `.system(size:)` stays for a glyph sized to a fixed box.
    static func scaled(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        .system(size: TypeScale.shared.value(size), weight: weight, design: design)
    }
}
