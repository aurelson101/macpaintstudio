import CoreGraphics
import Foundation

/// A selected region in image coordinates.
public struct SelectionRegion {
    public var path: CGPath
    /// Use even-odd filling (needed for inverted selections).
    public var evenOdd: Bool
    /// Optional grayscale mask (canvas-sized, white = selected) used by smart selections.
    /// When present, the path is just the mask's bounding box.
    public var mask: CGImage?

    public init(rect: CGRect) { path = CGPath(rect: rect.integral, transform: nil); evenOdd = false }
    public init(path: CGPath, evenOdd: Bool = false) { self.path = path; self.evenOdd = evenOdd }
    public init(mask: CGImage, bounds: CGRect) {
        self.mask = mask; path = CGPath(rect: bounds.integral, transform: nil); evenOdd = false
    }

    public var bounds: CGRect { path.boundingBoxOfPath.integral }
    public var isRectangle: Bool { mask == nil && !evenOdd && path.isRect(nil) }

    public func pixelBounds(clippedTo canvas: PixelRect) -> PixelRect { PixelRect(bounds).intersection(canvas) }

    /// The selection inverted with respect to the canvas.
    public func inverted(canvas: PixelRect) -> SelectionRegion {
        if let mask, let inv = SelectionRegion.invert(mask: mask) {
            return SelectionRegion(mask: inv, bounds: canvas.cgRect)
        }
        let p = CGMutablePath()
        p.addRect(canvas.cgRect)
        p.addPath(path)
        return SelectionRegion(path: p, evenOdd: true)
    }

    /// Clips a flipped (top-left origin), canvas-sized context to the selection.
    public func clip(_ ctx: CGContext) {
        if let mask {
            // clip(to:mask:) maps the image in user space; undo the flip so it stays upright.
            let h = CGFloat(mask.height)
            ctx.translateBy(x: 0, y: h); ctx.scaleBy(x: 1, y: -1)
            ctx.clip(to: CGRect(x: 0, y: 0, width: CGFloat(mask.width), height: h), mask: mask)
            ctx.scaleBy(x: 1, y: -1); ctx.translateBy(x: 0, y: -h)
            return
        }
        ctx.addPath(path)
        ctx.clip(using: evenOdd ? .evenOdd : .winding)
    }

    static func invert(mask: CGImage) -> CGImage? {
        let w = mask.width, h = mask.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        for i in 0..<(w * h) { p[i] = 255 - p[i] }
        return ctx.makeImage()
    }
}

/// Pixels lifted out of a layer, which can be moved / scaled / rotated before being committed.
public struct FloatingPixels {
    public var image: CGImage
    /// Current placement (image coordinates). Scaling = changing this rect's size.
    public var rect: CGRect
    /// Rotation in radians around the rect center.
    public var rotation: CGFloat = 0

    public init(image: CGImage, rect: CGRect) { self.image = image; self.rect = rect }

    /// Transform mapping the unit image space into canvas space.
    public var transform: CGAffineTransform {
        CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: rotation)
    }

    /// Axis-aligned bounds of the placed pixels (for invalidation and history).
    public var outerBounds: CGRect {
        let hw = rect.width / 2, hh = rect.height / 2
        let corners = [CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh), CGPoint(x: hw, y: hh), CGPoint(x: -hw, y: hh)]
            .map { $0.applying(transform) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// Draws the floating pixels into a flipped (top-left) context.
    public func draw(in ctx: CGContext, quality: CGInterpolationQuality = .high) {
        ctx.saveGState()
        ctx.interpolationQuality = quality
        ctx.concatenate(transform)
        ctx.drawUpright(image, in: CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    public func hitTest(_ p: CGPoint) -> Bool {
        let local = p.applying(transform.inverted())
        return abs(local.x) <= rect.width / 2 && abs(local.y) <= rect.height / 2
    }

    public mutating func flip(horizontal: Bool) {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: image.width * 4, space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: RasterLayer.bitmapInfo) else { return }
        if horizontal { ctx.translateBy(x: CGFloat(image.width), y: 0); ctx.scaleBy(x: -1, y: 1) }
        else { ctx.translateBy(x: 0, y: CGFloat(image.height)); ctx.scaleBy(x: 1, y: -1) }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if let i = ctx.makeImage() { image = i }
    }
}

public enum SelectionOps {
    /// Copies the pixels of `layer` inside `region` into an image cropped to the region bounds.
    /// - Parameter transparentColor: when set, pixels close to this color become transparent ("transparent selection").
    public static func extract(from layer: RasterLayer, region: SelectionRegion, transparentColor: RGBAColor? = nil) -> (CGImage, PixelRect)? {
        let r = region.pixelBounds(clippedTo: layer.bounds)
        guard !r.isEmpty, let full = layer.makeImage() else { return nil }
        let out = RasterLayer(width: r.width, height: r.height, name: "selection", colorSpace: layer.colorSpace)
        out.draw { ctx in
            ctx.translateBy(x: CGFloat(-r.x), y: CGFloat(-r.y))
            region.clip(ctx)
            ctx.drawUpright(full, in: layer.bounds.cgRect)
        }
        if let t = transparentColor { makeTransparent(out, color: t, tolerance: 8) }
        guard let img = out.makeImage() else { return nil }
        return (img, r)
    }

    /// Clears (or fills with `fill`) the region on a layer.
    public static func erase(_ layer: RasterLayer, region: SelectionRegion, fill: RGBAColor? = nil) {
        layer.draw { ctx in
            region.clip(ctx)
            if let fill {
                ctx.setBlendMode(.copy)
                ctx.setFillColor(fill.cgColor(in: layer.colorSpace.cgColorSpace))
                ctx.fill(layer.bounds.cgRect)
            } else {
                ctx.clear(layer.bounds.cgRect)
            }
        }
    }

    /// Sets alpha to 0 for every pixel within `tolerance` (0...255) of `color`.
    public static func makeTransparent(_ layer: RasterLayer, color: RGBAColor, tolerance: Int) {
        let p = layer.pixels
        let cr = Int(color.r8), cg = Int(color.g8), cb = Int(color.b8)
        for i in stride(from: 0, to: layer.byteCount, by: 4) {
            let a = Int(p[i + 3])
            guard a == 255 else { continue }
            if abs(Int(p[i]) - cr) <= tolerance && abs(Int(p[i + 1]) - cg) <= tolerance && abs(Int(p[i + 2]) - cb) <= tolerance {
                p[i] = 0; p[i + 1] = 0; p[i + 2] = 0; p[i + 3] = 0
            }
        }
    }

    /// Builds a selection path from a free-form list of points.
    public static func lassoPath(_ points: [CGPoint]) -> CGPath {
        let p = CGMutablePath()
        guard let first = points.first else { return p }
        p.move(to: first)
        p.addLines(between: points)
        p.closeSubpath()
        return p
    }
}
