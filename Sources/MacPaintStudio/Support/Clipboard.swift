import AppKit
import PaintCore
import UniformTypeIdentifiers

/// NSPasteboard integration. The pasteboard is only read on explicit user action
/// (paste / drop) — it is never monitored in the background.
enum Clipboard {
    /// Writes an image with alpha (PNG + TIFF) so other apps get transparency.
    static func write(_ image: CGImage, dpi: Double = 72) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        if let png = try? ImageCodec.encode(image, as: .png, dpi: dpi) { item.setData(png, forType: .png) }
        if let tiff = try? ImageCodec.encode(image, as: .tiff, dpi: dpi) { item.setData(tiff, forType: .tiff) }
        pb.writeObjects([item])
    }

    static var hasImage: Bool {
        let pb = NSPasteboard.general
        if pb.canReadItem(withDataConformingToTypes: [UTType.image.identifier]) { return true }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true,
                                                                          .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL] {
            return !urls.isEmpty
        }
        return false
    }

    /// Reads an image from any pasteboard: file URLs (Finder), PNG/TIFF/JPEG data (browsers,
    /// screenshots, graphics apps), or anything NSImage understands.
    static func image(from pb: NSPasteboard = .general) -> CGImage? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let u = urls.first, let loaded = try? ImageCodec.load(url: u) {
            return loaded.image
        }
        for t in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier),
                  NSPasteboard.PasteboardType(UTType.heic.identifier), NSPasteboard.PasteboardType(UTType.webP.identifier)] {
            if let d = pb.data(forType: t), let loaded = try? ImageCodec.load(data: d) { return loaded.image }
        }
        if let ns = NSImage(pasteboard: pb) {
            let s = ns.size
            guard s.width.isFinite, s.height.isFinite, ImageCodec.fits(Int(min(s.width, 1e6)), Int(min(s.height, 1e6))) else { return nil }
            var r = NSRect(origin: .zero, size: s)
            return ns.cgImage(forProposedRect: &r, context: nil, hints: nil)
        }
        return nil
    }
}
