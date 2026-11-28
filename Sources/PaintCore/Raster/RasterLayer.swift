import CoreGraphics
import Foundation

/// Integer pixel rectangle in image coordinates (origin top‑left).
public struct PixelRect: Equatable, Hashable, Codable, Sendable {
    public var x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = max(0, width); self.height = max(0, height)
    }
    public init(_ r: CGRect) {
        let s = r.standardized
        let limit = 1_000_000.0   // far beyond any canvas; keeps Int conversion safe
        guard !s.isNull, !s.isInfinite, s.minX.isFinite, s.minY.isFinite, s.maxX.isFinite, s.maxY.isFinite else {
            self.init(x: 0, y: 0, width: 0, height: 0); return
        }
        func c(_ v: CGFloat) -> Double { Swift.min(limit, Swift.max(-limit, Double(v))) }
        let x0 = Int(floor(c(s.minX))), y0 = Int(floor(c(s.minY)))
        let x1 = Int(ceil(c(s.maxX))), y1 = Int(ceil(c(s.maxY)))
        self.init(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
    public var isEmpty: Bool { width == 0 || height == 0 }
    public var maxX: Int { x + width }
    public var maxY: Int { y + height }
    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    public var area: Int { width * height }

    public func intersection(_ o: PixelRect) -> PixelRect {
        let x0 = max(x, o.x), y0 = max(y, o.y), x1 = min(maxX, o.maxX), y1 = min(maxY, o.maxY)
        return x1 > x0 && y1 > y0 ? PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : PixelRect(x: 0, y: 0, width: 0, height: 0)
    }
    public func union(_ o: PixelRect) -> PixelRect {
        if isEmpty { return o }
        if o.isEmpty { return self }
        let x0 = min(x, o.x), y0 = min(y, o.y), x1 = max(maxX, o.maxX), y1 = max(maxY, o.maxY)
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
    public func insetBy(_ d: Int) -> PixelRect { PixelRect(x: x + d, y: y + d, width: width - 2 * d, height: height - 2 * d) }
}

/// Supported working color spaces.
public enum WorkingColorSpace: String, Codable, Sendable, CaseIterable {
    case sRGB, displayP3
    public var cgColorSpace: CGColorSpace {
        switch self {
        case .sRGB: return CGColorSpace(name: CGColorSpace.sRGB)!
        case .displayP3: return CGColorSpace(name: CGColorSpace.displayP3)!
        }
    }
    public static func matching(_ space: CGColorSpace?) -> WorkingColorSpace {
        guard let name = space?.name as String? else { return .sRGB }
        return name.contains("P3") ? .displayP3 : .sRGB
    }
}

/// A single 8‑bit RGBA premultiplied bitmap. Pixel memory is owned by the layer.
/// The CGContext is flipped so drawing uses top‑left image coordinates,
/// and memory row `y` is image row `y`.
public final class RasterLayer {
    public let id: UUID
    public var name: String
    public var isVisible: Bool = true
    public var isLocked: Bool = false
    /// 0...1
    public var opacity: Double = 1
    public private(set) var width: Int
    public private(set) var height: Int
    public let colorSpace: WorkingColorSpace
    public private(set) var context: CGContext

    public static let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    public init(width: Int, height: Int, name: String, colorSpace: WorkingColorSpace = .sRGB, id: UUID = UUID()) {
        precondition(width > 0 && height > 0, "Layer must have a positive size")
        self.id = id; self.name = name; self.width = width; self.height = height; self.colorSpace = colorSpace
        self.context = RasterLayer.makeContext(width: width, height: height, space: colorSpace)
    }

    static func makeContext(width: Int, height: Int, space: WorkingColorSpace) -> CGContext {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: space.cgColorSpace,
                                  bitmapInfo: RasterLayer.bitmapInfo) else {
            fatalError("Unable to allocate a \(width)x\(height) bitmap")
        }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx
    }

    public var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }
    public var byteCount: Int { width * height * 4 }

    public var pixels: UnsafeMutablePointer<UInt8> {
        context.data!.assumingMemoryBound(to: UInt8.self)
    }

    public func makeImage() -> CGImage? { context.makeImage() }

    /// Zero-copy image over the live pixel memory, for immediate on-screen drawing only.
    /// Must not be retained past the current draw call (pixels keep changing).
    public func liveImage() -> CGImage? {
        guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: byteCount, releaseData: { _, _, _ in }) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: colorSpace.cgColorSpace, bitmapInfo: CGBitmapInfo(rawValue: RasterLayer.bitmapInfo),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Runs `body` with the drawing state saved / restored.
    public func draw(_ body: (CGContext) -> Void) {
        context.saveGState()
        body(context)
        context.restoreGState()
    }

    public func fill(_ color: RGBAColor) {
        draw { c in
            c.setBlendMode(.copy)
            c.setFillColor(color.cgColor(in: colorSpace.cgColorSpace))
            c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    public func clear() { draw { $0.clear(CGRect(x: 0, y: 0, width: width, height: height)) } }

    // MARK: Pixel access (premultiplied RGBA8)

    @inline(__always) public func offset(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }

    public func pixel(x: Int, y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
        let p = pixels, o = offset(x, y)
        return (p[o], p[o + 1], p[o + 2], p[o + 3])
    }

    /// Straight (un-premultiplied) color at a pixel.
    public func color(x: Int, y: Int) -> RGBAColor {
        guard x >= 0, y >= 0, x < width, y < height else { return .clear }
        let (r, g, b, a) = pixel(x: x, y: y)
        guard a > 0 else { return .clear }
        let af = Double(a)
        return RGBAColor(r: Double(r) / af, g: Double(g) / af, b: Double(b) / af, a: af / 255)
    }

    // MARK: Region snapshots (used by history)

    public func copyRegion(_ rect: PixelRect) -> Data {
        let r = rect.intersection(bounds)
        var data = Data(count: r.width * r.height * 4)
        guard !r.isEmpty else { return data }
        let src = pixels, rowBytes = r.width * 4
        data.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            let d = dst.baseAddress!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<r.height {
                memcpy(d + row * rowBytes, src + offset(r.x, r.y + row), rowBytes)
            }
        }
        return data
    }

    public func writeRegion(_ rect: PixelRect, data: Data) {
        let r = rect.intersection(bounds)
        guard !r.isEmpty, r == rect, data.count == r.width * r.height * 4 else { return }
        let dst = pixels, rowBytes = r.width * 4
        data.withUnsafeBytes { (srcBuf: UnsafeRawBufferPointer) in
            let s = srcBuf.baseAddress!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<r.height {
                memcpy(dst + offset(r.x, r.y + row), s + row * rowBytes, rowBytes)
            }
        }
    }

    private init(sharing other: RasterLayer) {
        id = other.id; name = other.name; isVisible = other.isVisible; isLocked = other.isLocked; opacity = other.opacity
        width = other.width; height = other.height; colorSpace = other.colorSpace; context = other.context
    }

    /// New layer object sharing this layer's pixel buffer. Only valid when the clone's buffer is
    /// about to be replaced (`rebuild` / `replace`), which is what geometry operations do: the
    /// original then keeps the old pixels for undo, with no copy at all.
    public func shallowClone() -> RasterLayer { RasterLayer(sharing: self) }

    /// True while both objects still use the same pixel buffer.
    public func sharesStorage(with other: RasterLayer) -> Bool { context === other.context }

    /// Full copy (pixels + properties).
    public func duplicate(name: String? = nil, keepID: Bool = false) -> RasterLayer {
        let l = RasterLayer(width: width, height: height, name: name ?? self.name, colorSpace: colorSpace, id: keepID ? id : UUID())
        memcpy(l.pixels, pixels, byteCount)
        l.isVisible = isVisible; l.isLocked = isLocked; l.opacity = opacity
        return l
    }

    /// Replaces the pixel buffer (used by resize / rotate operations).
    public func replace(with image: CGImage?, width newW: Int, height newH: Int) {
        let ctx = RasterLayer.makeContext(width: newW, height: newH, space: colorSpace)
        if let image {
            ctx.saveGState()
            // Undo the flip to draw the CGImage upright.
            ctx.translateBy(x: 0, y: CGFloat(newH)); ctx.scaleBy(x: 1, y: -1)
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
            ctx.restoreGState()
        }
        context = ctx; width = newW; height = newH
    }

    /// Replaces the buffer with a new size, letting the caller draw into the new context.
    public func rebuild(width newW: Int, height newH: Int, _ body: (CGContext) -> Void) {
        let ctx = RasterLayer.makeContext(width: newW, height: newH, space: colorSpace)
        ctx.saveGState(); body(ctx); ctx.restoreGState()
        context = ctx; width = newW; height = newH
    }

    /// Bounding box of non-transparent pixels, or nil if fully transparent.
    public func opaqueBounds() -> PixelRect? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        let p = pixels
        for y in 0..<height {
            var o = offset(0, y) + 3
            for x in 0..<width {
                if p[o] != 0 {
                    if x < minX { minX = x }; if x > maxX { maxX = x }
                    if y < minY { minY = y }; if y > maxY { maxY = y }
                }
                o += 4
            }
        }
        return maxX < 0 ? nil : PixelRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}

public extension CGContext {
    /// Draws a CGImage at a rect in a flipped (top-left origin) context without turning it upside down.
    func drawUpright(_ image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: rect.minX, y: rect.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        restoreGState()
    }
}
