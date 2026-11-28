import CoreGraphics
import Foundation

/// The image being edited: an ordered stack of layers (index 0 = bottom).
public final class Canvas {
    public private(set) var width: Int
    public private(set) var height: Int
    public var layers: [RasterLayer]
    public var activeLayerIndex: Int
    public var dpi: Double = 96
    public let colorSpace: WorkingColorSpace
    /// Free-form string metadata kept in the native project (author, comment…).
    public var metadata: [String: String] = [:]

    public init(width: Int, height: Int, background: RGBAColor? = .white, colorSpace: WorkingColorSpace = .sRGB) {
        self.width = max(1, width); self.height = max(1, height); self.colorSpace = colorSpace
        let base = RasterLayer(width: self.width, height: self.height, name: Canvas.defaultLayerName(1), colorSpace: colorSpace)
        if let background { base.fill(background) }
        layers = [base]; activeLayerIndex = 0
    }

    /// Builds a canvas from an existing set of layers (all must share the canvas size).
    public init(width: Int, height: Int, layers: [RasterLayer], colorSpace: WorkingColorSpace) {
        precondition(!layers.isEmpty)
        self.width = width; self.height = height; self.layers = layers; self.colorSpace = colorSpace
        activeLayerIndex = layers.count - 1
    }

    /// Localizable by the app (e.g. "Layer %d").
    nonisolated(unsafe) public static var layerNameFormat = "Calque %d"
    nonisolated(unsafe) public static var copySuffix = " copie"
    public static func defaultLayerName(_ n: Int) -> String { String(format: layerNameFormat, n) }

    public var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }
    public var activeLayer: RasterLayer { layers[activeLayerIndex] }

    public func index(of id: UUID) -> Int? { layers.firstIndex { $0.id == id } }
    public func layer(id: UUID) -> RasterLayer? { layers.first { $0.id == id } }

    /// Changes the stored size; callers are responsible for having rebuilt the layers.
    public func setSize(width w: Int, height h: Int) { width = w; height = h }

    public func nextLayerName() -> String {
        var n = layers.count + 1
        while layers.contains(where: { $0.name == Canvas.defaultLayerName(n) }) { n += 1 }
        return Canvas.defaultLayerName(n)
    }

    // MARK: Compositing

    /// Renders all visible layers (with their opacity) into a new image.
    /// - Parameter background: optional color painted under the layers (e.g. white for JPEG).
    public func compositeImage(background: RGBAColor? = nil, extra: ((CGContext, Int) -> Void)? = nil) -> CGImage? {
        let out = RasterLayer(width: width, height: height, name: "composite", colorSpace: colorSpace)
        if let background { out.fill(background) }
        compose(into: out.context, extra: extra)
        return out.makeImage()
    }

    /// Draws visible layers into a flipped context sized like the canvas.
    /// `extra(context, layerIndex)` is invoked right after each layer (used for live stroke previews).
    public func compose(into ctx: CGContext, rect: CGRect? = nil, extra: ((CGContext, Int) -> Void)? = nil) {
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        for (i, layer) in layers.enumerated() where layer.isVisible {
            // Drawn synchronously: the zero-copy image is safe and avoids a full copy-on-write
            // duplication of the layer the next time it is edited.
            guard let img = layer.liveImage() else { continue }
            ctx.saveGState()
            ctx.setAlpha(CGFloat(layer.opacity))
            if let rect { ctx.clip(to: rect) }
            ctx.drawUpright(img, in: full)
            ctx.restoreGState()
            extra?(ctx, i)
        }
    }

    /// Straight color of the visible composite at a pixel (used by the color picker).
    public func compositeColor(x: Int, y: Int) -> RGBAColor {
        guard x >= 0, y >= 0, x < width, y < height else { return .clear }
        // Source-over of the visible layers (premultiplied), read straight from memory.
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0
        for l in layers where l.isVisible && l.opacity > 0 {
            let (pr, pg, pb, pa) = l.pixel(x: x, y: y)
            let o = l.opacity
            let sa = Double(pa) / 255 * o
            guard sa > 0 else { continue }
            r = Double(pr) / 255 * o + r * (1 - sa)
            g = Double(pg) / 255 * o + g * (1 - sa)
            b = Double(pb) / 255 * o + b * (1 - sa)
            a = sa + a * (1 - sa)
        }
        guard a > 0 else { return .clear }
        return RGBAColor(r: r / a, g: g / a, b: b / a, a: a)
    }

    /// Merges the given layer indices (in stack order) into a single layer.
    func mergedLayer(_ indices: [Int], name: String) -> RasterLayer {
        let out = RasterLayer(width: width, height: height, name: name, colorSpace: colorSpace)
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        for i in indices.sorted() {
            let l = layers[i]
            guard l.isVisible, let img = l.liveImage() else { continue }
            out.draw { c in c.setAlpha(CGFloat(l.opacity)); c.drawUpright(img, in: full) }
        }
        return out
    }

    public var totalByteCount: Int { layers.reduce(0) { $0 + $1.byteCount } }
}
