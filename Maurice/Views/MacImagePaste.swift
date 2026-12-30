#if os(macOS)
import AppKit
import ObjectiveC
import SwiftUI
import UniformTypeIdentifiers

/// What the clipboard offers the composer as photos.
enum ClipboardImages {
    /// Files copied in the Finder, which also puts their name (as text) and
    /// their icon (as an image) on the clipboard: neither is what was copied.
    private static func files(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self],
                                options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    private static func isImage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: .image) ?? false
    }

    /// Whether the clipboard holds an image: pixels, or a file that is one.
    static func available(on pasteboard: NSPasteboard = .general) -> Bool {
        let files = files(on: pasteboard)
        guard files.isEmpty else { return files.contains(where: isImage) }
        return pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    /// Whether Paste means the image. Text wins when the clipboard holds both
    /// (a spreadsheet's cells come with their picture), unless the text is only
    /// the image's own address, which Safari adds to an image it copies.
    static func pasteMeansImage(on pasteboard: NSPasteboard = .general) -> Bool {
        guard available(on: pasteboard) else { return false }
        guard files(on: pasteboard).isEmpty,
              let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return true }
        guard let address = pasteboard.string(forType: .URL) else { return false }
        return text == address || URL(string: text) == URL(string: address)
    }

    static func read(from pasteboard: NSPasteboard = .general) -> [Data] {
        let files = files(on: pasteboard)
        guard files.isEmpty else { return files.filter(isImage).compactMap { try? Data(contentsOf: $0) } }
        let image = pasteboard.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage
        return [image?.tiffRepresentation].compactMap { $0 }
    }
}

/// Lets the composer field's Paste (⌘V, Edit > Paste, the context menu) take an
/// image. SwiftUI's field editor refuses `paste:` unless the clipboard holds
/// text, and being the first responder it is the only one asked:
/// `onPasteCommand` on the field is never called. So the editor is given a
/// subclass that accepts the command when it means an image; everything else
/// goes to the original implementation. The iOS counterpart is
/// `ImagePasteEnabler`.
struct MacImagePasteEnabler: NSViewRepresentable {
    var pasteboard: NSPasteboard = .general
    let onPaste: () -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        updateNSView(probe, context: context)
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.pasteboard = pasteboard
        probe.onPaste = onPaste
    }

    /// Sits behind the field, and prepares its editor each time it takes the
    /// keyboard.
    final class Probe: NSView {
        var pasteboard: NSPasteboard = .general
        var onPaste: () -> Void = {}
        private var observation: NSKeyValueObservation?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
                // The editor is placed over its field after it becomes first responder.
                DispatchQueue.main.async { self?.attach() }
            }
        }

        private func attach() {
            guard let editor = window?.firstResponder as? NSTextView, isBehind(editor) else { return }
            ImagePasteFieldEditor.enable(editor, for: self)
        }

        /// A window may lend one editor to several fields in turn: the paste is
        /// ours only while the editor lies over this field.
        fileprivate func isBehind(_ editor: NSTextView) -> Bool {
            guard let window, editor.window === window else { return false }
            let visible = editor.convert(editor.visibleRect, to: nil)
            return convert(bounds, to: nil).contains(NSPoint(x: visible.midX, y: visible.midY))
        }
    }
}

private enum ImagePasteFieldEditor {
    private static let prefix = "MauriceImagePaste_"
    private static var probeKey: UInt8 = 0

    private final class WeakProbe {
        weak var probe: MacImagePasteEnabler.Probe?
        init(_ probe: MacImagePasteEnabler.Probe) { self.probe = probe }
    }

    static func enable(_ editor: NSTextView, for probe: MacImagePasteEnabler.Probe) {
        objc_setAssociatedObject(editor, &probeKey, WeakProbe(probe), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        guard let current = object_getClass(editor),
              !NSStringFromClass(current).hasPrefix(prefix),
              let subclass = subclass(of: current) else { return }
        object_setClass(editor, subclass)
    }

    /// The probe to hand the paste to, when it means an image for its field.
    private static func taker(_ object: AnyObject) -> MacImagePasteEnabler.Probe? {
        guard let editor = object as? NSTextView, editor.isEditable,
              let probe = (objc_getAssociatedObject(editor, &probeKey) as? WeakProbe)?.probe,
              probe.isBehind(editor),
              ClipboardImages.pasteMeansImage(on: probe.pasteboard) else { return nil }
        return probe
    }

    private static func subclass(of base: AnyClass) -> AnyClass? {
        let name = prefix + NSStringFromClass(base)
        if let existing = NSClassFromString(name) { return existing }
        let paste = #selector(NSText.paste(_:))
        let validate = #selector(NSTextView.validateUserInterfaceItem(_:))
        guard let pasteMethod = class_getInstanceMethod(base, paste),
              let validateMethod = class_getInstanceMethod(base, validate),
              let subclass = objc_allocateClassPair(base, name, 0) else { return nil }

        typealias Paste = @convention(c) (AnyObject, Selector, Any?) -> Void
        let superPaste = unsafeBitCast(method_getImplementation(pasteMethod), to: Paste.self)
        let pasteBlock: @convention(block) (AnyObject, Any?) -> Void = { this, sender in
            if let probe = taker(this) { probe.onPaste() } else { superPaste(this, paste, sender) }
        }
        class_addMethod(subclass, paste, imp_implementationWithBlock(pasteBlock),
                        method_getTypeEncoding(pasteMethod))

        typealias Validate = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        let superValidate = unsafeBitCast(method_getImplementation(validateMethod), to: Validate.self)
        let validateBlock: @convention(block) (AnyObject, AnyObject) -> Bool = { this, item in
            if (item as? NSValidatedUserInterfaceItem)?.action == paste, taker(this) != nil { return true }
            return superValidate(this, validate, item)
        }
        class_addMethod(subclass, validate, imp_implementationWithBlock(validateBlock),
                        method_getTypeEncoding(validateMethod))

        objc_registerClassPair(subclass)
        return subclass
    }
}
#endif
