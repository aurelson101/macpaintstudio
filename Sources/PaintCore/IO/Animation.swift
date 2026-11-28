import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Multi-frame images (animated GIF / APNG / multi-page TIFF): one frame ↔ one layer.
public enum Animation {
    public struct Frame {
        public let image: CGImage
        /// Seconds.
        public let delay: Double
    }

    public static let maxFrames = 500
    /// Total pixels over all frames (≈ 2 GiB of RGBA): a small GIF can declare huge frames × many frames.
    public static let maxTotalPixels = 512 * 1024 * 1024

    public static func frames(from data: Data) throws -> [Frame] {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { throw ImageCodec.CodecError.unreadable }
        let n = min(CGImageSourceGetCount(src), maxFrames)
        guard n > 0 else { throw ImageCodec.CodecError.unreadable }
        var out: [Frame] = []
        var total = 0
        for i in 0..<n {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            try ImageCodec.checkSize(img.width, img.height)
            total += img.width * img.height
            if total > maxTotalPixels { throw ImageCodec.CodecError.tooLarge(img.width, img.height * (i + 1)) }
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any] ?? [:]
            var delay = 0.1
            if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif[kCGImagePropertyGIFDelayTime] as? Double) ?? delay
            } else if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
                delay = (png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double) ?? (png[kCGImagePropertyAPNGDelayTime] as? Double) ?? delay
            }
            out.append(Frame(image: img, delay: delay > 0.01 ? delay : 0.1))
        }
        return out
    }

    /// Builds a canvas with one layer per frame (bottom = first frame). Only the first frame is visible.
    public static func canvas(from frames: [Frame], colorSpace: WorkingColorSpace = .sRGB) -> Canvas? {
        guard let first = frames.first else { return nil }
        let w = frames.map(\.image.width).max() ?? first.image.width, h = frames.map(\.image.height).max() ?? first.image.height
        guard ImageCodec.fits(w, h), w * h * frames.count <= maxTotalPixels else { return nil }
        let layers: [RasterLayer] = frames.enumerated().map { i, f in
            let l = RasterLayer(width: w, height: h, name: String(format: "Image %d (%d ms)", i + 1, Int((f.delay * 1000).rounded())), colorSpace: colorSpace)
            l.draw { $0.drawUpright(f.image, in: CGRect(x: 0, y: 0, width: f.image.width, height: f.image.height)) }
            l.isVisible = i == 0
            return l
        }
        let c = Canvas(width: w, height: h, layers: layers, colorSpace: colorSpace)
        c.activeLayerIndex = 0
        return c
    }

    /// Encodes layers (bottom → top) as an animated GIF. Hidden layers are included: every layer is a frame.
    public static func encodeGIF(_ canvas: Canvas, delay: Double, loopCount: Int = 0, background: RGBAColor? = nil) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, canvas.layers.count, nil) else {
            throw ImageCodec.CodecError.encodeFailed
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]] as CFDictionary)
        for layer in canvas.layers {
            let frame = RasterLayer(width: canvas.width, height: canvas.height, name: "frame", colorSpace: canvas.colorSpace)
            if let background { frame.fill(background) }
            if let img = layer.makeImage() {
                frame.draw { $0.setAlpha(CGFloat(layer.opacity)); $0.drawUpright(img, in: frame.bounds.cgRect) }
            }
            guard let fi = frame.makeImage() else { throw ImageCodec.CodecError.encodeFailed }
            CGImageDestinationAddImage(dest, fi, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: max(0.02, delay)]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw ImageCodec.CodecError.encodeFailed }
        return out as Data
    }
}
