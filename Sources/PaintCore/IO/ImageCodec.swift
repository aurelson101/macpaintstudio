import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Import / export of flat image formats through ImageIO (and Core Graphics for PDF).
public enum ImageCodec {
    public enum CodecError: LocalizedError {
        case unreadable, unsupportedType(String), tooLarge(Int, Int), encodeFailed
        public var errorDescription: String? {
            switch self {
            case .unreadable: return "Le fichier n'est pas une image lisible."
            case .unsupportedType(let t): return "Format non pris en charge : \(t)"
            case .tooLarge(let w, let h): return "Image trop grande (\(w) × \(h)). Limite : \(ImageCodec.maxDimension) px de côté et \(ImageCodec.maxPixels / 1_000_000) mégapixels."
            case .encodeFailed: return "L'encodage de l'image a échoué."
            }
        }
    }

    /// Hard limits to protect memory against malicious / huge files.
    public static let maxDimension = 32_768
    public static let maxPixels = 268_435_456 // 256 MP (≈1 GiB RGBA)

    public struct Loaded {
        public let image: CGImage
        public let dpi: Double
        public let colorSpace: WorkingColorSpace
        /// Number of frames (animated GIF / multi-page TIFF / PDF pages). Only frame 0 is loaded.
        public let frameCount: Int
        public let typeIdentifier: String
        public let properties: [String: Any]
    }

    /// Formats this machine can actually decode / encode (queried from ImageIO at runtime).
    public static var readableTypes: [UTType] {
        let ids = (CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []
        return ids.compactMap { UTType($0) } + [.pdf]
    }

    public static var writableTypes: [UTType] {
        let ids = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return ids.compactMap { UTType($0) }
    }

    public static func canWrite(_ type: UTType) -> Bool {
        type == .pdf || writableTypes.contains(type)
    }

    /// Types offered in the "Save as" panel, in a user-friendly order, filtered by runtime capability.
    public static var preferredExportTypes: [UTType] {
        let wanted: [UTType] = [.png, .jpeg, .bmp, .gif, .tiff, .heic, .heif, .webP, .ico, .pdf]
        return wanted.filter { canWrite($0) }
    }

    public static func load(url: URL) throws -> Loaded {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try load(data: data, typeHint: UTType(filenameExtension: url.pathExtension))
    }

    public static func load(data: Data, typeHint: UTType? = nil) throws -> Loaded {
        if typeHint == .pdf || data.starts(with: Array("%PDF".utf8)) { return try loadPDF(data: data) }
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts), CGImageSourceGetCount(src) > 0 else {
            throw CodecError.unreadable
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]) ?? [:]
        let pw = props[kCGImagePropertyPixelWidth as String] as? Int ?? 0
        let ph = props[kCGImagePropertyPixelHeight as String] as? Int ?? 0
        try checkSize(pw, ph)
        // Decode with EXIF orientation applied.
        let thumbOpts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(pw, ph, 1),
        ] as CFDictionary
        let image: CGImage
        let orientation = props[kCGImagePropertyOrientation as String] as? Int ?? 1
        if orientation != 1, let t = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts) {
            image = t
        } else if let i = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            image = i
        } else { throw CodecError.unreadable }
        try checkSize(image.width, image.height)
        let dpi = sanitizedDPI(props[kCGImagePropertyDPIWidth as String] as? Double)
        return Loaded(image: image, dpi: dpi, colorSpace: .matching(image.colorSpace),
                      frameCount: CGImageSourceGetCount(src),
                      typeIdentifier: CGImageSourceGetType(src) as String? ?? "public.image", properties: props)
    }

    public static func checkSize(_ w: Int, _ h: Int) throws {
        if w > maxDimension || h > maxDimension || w.multipliedReportingOverflow(by: h).partialValue > maxPixels || w < 0 || h < 0 {
            throw CodecError.tooLarge(w, h)
        }
    }

    /// True when a w × h canvas is within the memory limits.
    public static func fits(_ w: Int, _ h: Int) -> Bool { w > 0 && h > 0 && (try? checkSize(w, h)) != nil }

    /// DPI values from files are untrusted: keep them finite and plausible.
    public static func sanitizedDPI(_ d: Double?) -> Double {
        guard let d, d.isFinite, d >= 1, d <= 100_000 else { return 72 }
        return d
    }

    /// Rasterises the first page of a PDF at 150 DPI.
    static func loadPDF(data: Data, dpi: Double = 150) throws -> Loaded {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              let page = doc.page(at: 1) else { throw CodecError.unreadable }
        let box = page.getBoxRect(.cropBox).intersection(page.getBoxRect(.mediaBox))
        let swapsAxes = page.rotationAngle % 180 != 0
        let pageRect = CGRect(x: 0, y: 0, width: swapsAxes ? box.height : box.width,
                              height: swapsAxes ? box.width : box.height)
        let scale = dpi / 72
        // Malformed PDFs can declare NaN / astronomically large boxes: Int() would trap.
        let fw = Double(pageRect.width) * scale, fh = Double(pageRect.height) * scale
        guard fw.isFinite, fh.isFinite, fw >= 1, fh >= 1, fw <= Double(maxDimension), fh <= Double(maxDimension) else {
            throw fw.isFinite && fh.isFinite && fw >= 1 && fh >= 1 ? CodecError.tooLarge(Int(min(fw, 1e9)), Int(min(fh, 1e9))) : CodecError.unreadable
        }
        let w = Int(fw.rounded()), h = Int(fh.rounded())
        try checkSize(w, h)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: RasterLayer.bitmapInfo)
        else { throw CodecError.unreadable }
        let target = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(target)
        ctx.scaleBy(x: target.width / pageRect.width, y: target.height / pageRect.height)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: pageRect, rotate: 0, preserveAspectRatio: false))
        ctx.clip(to: box)
        ctx.drawPDFPage(page)
        guard let img = ctx.makeImage() else { throw CodecError.unreadable }
        return Loaded(image: img, dpi: dpi, colorSpace: .sRGB, frameCount: doc.numberOfPages, typeIdentifier: UTType.pdf.identifier, properties: [:])
    }

    /// Builds a single-layer canvas from a decoded image.
    public static func canvas(from loaded: Loaded) -> Canvas {
        let c = Canvas(width: loaded.image.width, height: loaded.image.height, background: nil, colorSpace: loaded.colorSpace)
        c.layers[0].draw { $0.drawUpright(loaded.image, in: CGRect(x: 0, y: 0, width: loaded.image.width, height: loaded.image.height)) }
        c.dpi = loaded.dpi
        return c
    }

    // MARK: Export

    public struct ExportOptions {
        /// 0...1, used by JPEG / HEIC / WebP.
        public var quality: Double = 0.9
        /// Color painted under transparent areas for formats without alpha.
        public var matte: RGBAColor = .white
        public init(quality: Double = 0.9, matte: RGBAColor = .white) { self.quality = quality; self.matte = matte }
    }

    public static func formatSupportsAlpha(_ t: UTType) -> Bool {
        ![UTType.jpeg, .bmp].contains(t)
    }

    public static func export(_ canvas: Canvas, as type: UTType, options: ExportOptions = ExportOptions()) throws -> Data {
        let bg: RGBAColor? = formatSupportsAlpha(type) ? nil : options.matte
        guard let image = canvas.compositeImage(background: bg) else { throw CodecError.encodeFailed }
        if type == .pdf { return try exportPDF(image, dpi: canvas.dpi) }
        return try encode(image, as: type, dpi: canvas.dpi, quality: options.quality)
    }

    public static func encode(_ image: CGImage, as type: UTType, dpi: Double = 72, quality: Double = 0.9) throws -> Data {
        guard canWrite(type) else { throw CodecError.unsupportedType(type.localizedDescription ?? type.identifier) }
        var img = image
        if type == .ico, max(img.width, img.height) > 256 { img = try scaledToFit(img, max: 256) }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else {
            throw CodecError.unsupportedType(type.identifier)
        }
        var props: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        if [UTType.jpeg, .heic, .heif, .webP].contains(type) { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CodecError.encodeFailed }
        return out as Data
    }

    static func scaledToFit(_ img: CGImage, max m: Int) throws -> CGImage {
        let s = Double(m) / Double(max(img.width, img.height))
        let w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: RasterLayer.bitmapInfo)
        else { throw CodecError.encodeFailed }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let r = ctx.makeImage() else { throw CodecError.encodeFailed }
        return r
    }

    static func exportPDF(_ image: CGImage, dpi: Double) throws -> Data {
        let out = NSMutableData()
        let scale = 72 / max(1, dpi)
        var box = CGRect(x: 0, y: 0, width: Double(image.width) * scale, height: Double(image.height) * scale)
        guard let consumer = CGDataConsumer(data: out), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw CodecError.encodeFailed
        }
        ctx.beginPDFPage(nil)
        ctx.draw(image, in: box)
        ctx.endPDFPage()
        ctx.closePDF()
        return out as Data
    }
}
