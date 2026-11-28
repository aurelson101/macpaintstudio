import CoreGraphics
import Foundation

/// Paints a shape path with outline / fill styles into a flipped canvas-sized context.
public struct ShapeRenderer {
    public var outline: ShapeStyle
    public var fill: ShapeStyle
    public var outlineColor: CGColor
    public var fillColor: CGColor
    public var lineWidth: CGFloat
    public var antialias: Bool

    public init(outline: ShapeStyle, fill: ShapeStyle, outlineColor: CGColor, fillColor: CGColor, lineWidth: CGFloat, antialias: Bool = true) {
        self.outline = outline; self.fill = fill; self.outlineColor = outlineColor; self.fillColor = fillColor
        self.lineWidth = max(1, lineWidth); self.antialias = antialias
    }

    /// - Parameter closed: false for lines / curves (never filled).
    public func render(_ path: CGPath, closed: Bool, in ctx: CGContext, space: WorkingColorSpace, size: (Int, Int)) {
        if closed, fill != .none { paint(path, style: fill, stroke: false, color: fillColor, ctx: ctx, space: space, size: size) }
        if outline != .none || !closed {
            paint(path, style: outline == .none ? .solid : outline, stroke: true, color: outlineColor, ctx: ctx, space: space, size: size)
        }
    }

    private func paint(_ path: CGPath, style: ShapeStyle, stroke: Bool, color: CGColor, ctx: CGContext, space: WorkingColorSpace, size: (Int, Int)) {
        func apply(_ c: CGContext) {
            c.setShouldAntialias(antialias)
            c.addPath(path)
            if stroke {
                c.setStrokeColor(color)
                c.setLineWidth(lineWidth)
                c.setLineJoin(.round); c.setLineCap(.round)
                if style == .dashed { c.setLineDash(phase: 0, lengths: [lineWidth * 3, lineWidth * 2]); c.setLineCap(.butt) }
                c.strokePath()
            } else {
                c.setFillColor(color)
                c.fillPath(using: .winding)
            }
        }
        switch style {
        case .none: return
        case .solid, .dashed:
            ctx.saveGState(); apply(ctx); ctx.restoreGState()
        case .marker, .watercolor:
            ctx.saveGState(); ctx.setAlpha(style == .marker ? 0.5 : 0.6); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            apply(ctx); ctx.endTransparencyLayer(); ctx.restoreGState()
        case .crayon:
            // Render into a scratch layer and punch a deterministic grain into its alpha.
            let bounds = (stroke ? path.copy(strokingWithWidth: lineWidth + 2, lineCap: .round, lineJoin: .round, miterLimit: 10) : path).boundingBoxOfPath
            let r = PixelRect(bounds.insetBy(dx: -2, dy: -2)).intersection(PixelRect(x: 0, y: 0, width: size.0, height: size.1))
            guard !r.isEmpty else { return }
            let scratch = RasterLayer(width: r.width, height: r.height, name: "scratch", colorSpace: space)
            scratch.draw { c in c.translateBy(x: CGFloat(-r.x), y: CGFloat(-r.y)); apply(c) }
            var rng = SeededRandom(seed: 0xC4A7)
            let p = scratch.pixels
            for i in stride(from: 0, to: scratch.byteCount, by: 4) where p[i + 3] > 0 {
                let k = 0.35 + 0.65 * Double(rng.unit())
                for j in 0..<4 { p[i + j] = UInt8(Double(p[i + j]) * k) }
            }
            if let img = scratch.makeImage() { ctx.drawUpright(img, in: r.cgRect) }
        }
    }
}
