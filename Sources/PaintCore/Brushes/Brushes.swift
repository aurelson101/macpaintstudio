import CoreGraphics
import Foundation

/// Brushes available in the Brushes gallery. Rendering is procedural and original.
public enum BrushKind: String, CaseIterable, Codable, Sendable {
    case pencil, brush, calligraphy, calligraphyInverse, airbrush, oil, crayon, marker, naturalPencil, watercolor, eraser

    /// Whether the brush builds up opacity when overlapping itself inside one stroke.
    /// Non-building brushes are rendered into a stroke buffer and composited once.
    public var buildsUp: Bool { self == .airbrush }
}

/// Deterministic PRNG (SplitMix64) so strokes render identically when re-played.
public struct SeededRandom {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    public mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
}

/// Integer line rasterisation (Bresenham), used by the pixel-perfect pencil.
public enum LineRaster {
    public static func points(from a: (Int, Int), to b: (Int, Int)) -> [(Int, Int)] {
        var (x0, y0) = a
        let (x1, y1) = b
        let dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1
        let dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        var out: [(Int, Int)] = []
        out.reserveCapacity(max(dx, -dy) + 1)
        while true {
            out.append((x0, y0))
            if x0 == x1 && y0 == y1 { break }
            let e2 = 2 * err
            if e2 >= dy { err += dy; x0 += sx }
            if e2 <= dx { err += dx; y0 += sy }
        }
        return out
    }
}

/// Stamps brush dabs along a polyline into a context. Points are in image coordinates.
/// Mouse events are interpolated so fast movements never leave gaps.
public struct BrushRenderer {
    public var kind: BrushKind
    public var size: CGFloat
    public var color: CGColor
    public var antialias: Bool
    public var smoothing: CGFloat // 0...1
    var rng: SeededRandom
    private var lastPoint: CGPoint?
    private var smoothed: CGPoint?
    private var carry: CGFloat = 0

    public init(kind: BrushKind, size: CGFloat, color: CGColor, antialias: Bool = true, smoothing: CGFloat = 0, seed: UInt64 = 0x5EED) {
        self.kind = kind; self.size = max(1, size); self.color = color; self.antialias = antialias
        self.smoothing = min(0.95, max(0, smoothing)); rng = SeededRandom(seed: seed)
    }

    /// Spacing between dabs, as a fraction of size.
    var spacing: CGFloat {
        switch kind {
        case .airbrush: return 0.15
        case .calligraphy, .calligraphyInverse: return 0.05
        case .watercolor: return 0.1
        case .oil, .crayon, .naturalPencil: return 0.12
        default: return 0.08
        }
    }

    /// Adds a point to the stroke and returns the rectangle that changed.
    @discardableResult
    public mutating func addPoint(_ raw: CGPoint, pressure: CGFloat = 1, in ctx: CGContext) -> CGRect {
        var p = raw
        if smoothing > 0, let s = smoothed {
            p = CGPoint(x: s.x + (raw.x - s.x) * (1 - smoothing), y: s.y + (raw.y - s.y) * (1 - smoothing))
        }
        smoothed = p
        let sz = max(1, size * (0.25 + 0.75 * min(1, max(0, pressure))))
        let pad = sz * 1.5 + 2
        guard let last = lastPoint else {
            lastPoint = p
            dab(at: p, size: sz, direction: .zero, in: ctx)
            return CGRect(x: p.x - pad, y: p.y - pad, width: pad * 2, height: pad * 2)
        }
        let dist = hypot(p.x - last.x, p.y - last.y)
        let step = max(0.5, sz * spacing)
        let dir = dist > 0 ? CGPoint(x: (p.x - last.x) / dist, y: (p.y - last.y) / dist) : .zero
        var t = step - carry
        while t <= dist {
            dab(at: CGPoint(x: last.x + dir.x * t, y: last.y + dir.y * t), size: sz, direction: dir, in: ctx)
            t += step
        }
        carry = dist - (t - step)
        lastPoint = p
        return CGRect(x: min(p.x, last.x) - pad, y: min(p.y, last.y) - pad,
                      width: abs(p.x - last.x) + pad * 2, height: abs(p.y - last.y) + pad * 2)
    }

    private mutating func dab(at c: CGPoint, size s: CGFloat, direction: CGPoint, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShouldAntialias(antialias)
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        let r = s / 2
        switch kind {
        case .pencil, .eraser:
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: s, height: s))
        case .brush, .marker:
            if kind == .marker {
                ctx.fill(CGRect(x: c.x - r * 0.6, y: c.y - r, width: s * 0.6, height: s))
            } else {
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: s, height: s))
            }
        case .calligraphy, .calligraphyInverse:
            // Flat nib at ±45°.
            let a: CGFloat = kind == .calligraphy ? -.pi / 4 : .pi / 4
            let dx = cos(a) * r, dy = sin(a) * r
            let t = max(1, s * 0.12)
            ctx.setLineWidth(t)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: c.x - dx, y: c.y - dy))
            ctx.addLine(to: CGPoint(x: c.x + dx, y: c.y + dy))
            ctx.strokePath()
        case .airbrush:
            let n = Int(max(4, s * 0.6))
            for _ in 0..<n {
                let ang = rng.unit() * 2 * .pi
                let rad = sqrt(rng.unit()) * r
                ctx.fill(CGRect(x: c.x + cos(ang) * rad, y: c.y + sin(ang) * rad, width: 1, height: 1))
            }
        case .oil:
            // Bristles: several thin dabs across the stroke direction with varied alpha.
            let perp = direction == .zero ? CGPoint(x: 0, y: 1) : CGPoint(x: -direction.y, y: direction.x)
            let bristles = max(3, Int(s / 2.5))
            for i in 0..<bristles {
                let f = (CGFloat(i) / CGFloat(max(1, bristles - 1)) - 0.5) * s
                let jitter = (rng.unit() - 0.5) * 0.6
                ctx.setAlpha(0.55 + 0.45 * rng.unit())
                let br = max(0.8, s / CGFloat(bristles) * (0.9 + jitter))
                ctx.fillEllipse(in: CGRect(x: c.x + perp.x * f - br / 2, y: c.y + perp.y * f - br / 2, width: br, height: br))
            }
        case .crayon:
            // Grainy coverage: random pixels inside the dab.
            let n = Int(max(6, s * s * 0.25))
            for _ in 0..<n {
                let px = c.x + (rng.unit() - 0.5) * s, py = c.y + (rng.unit() - 0.5) * s
                ctx.setAlpha(0.5 + 0.5 * rng.unit())
                ctx.fill(CGRect(x: px.rounded(.down), y: py.rounded(.down), width: 1, height: 1))
            }
        case .naturalPencil:
            let n = Int(max(3, s * 1.2))
            for _ in 0..<n {
                let ang = rng.unit() * 2 * .pi
                let rad = sqrt(rng.unit()) * r
                ctx.setAlpha(0.35 + 0.4 * rng.unit())
                ctx.fill(CGRect(x: c.x + cos(ang) * rad, y: c.y + sin(ang) * rad, width: 1, height: 1))
            }
        case .watercolor:
            // Soft radial dab with slightly darker rim — composited at reduced opacity.
            let space = (color.colorSpace?.model == .rgb ? color.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
            let rgbColor = color.converted(to: space, intent: .defaultIntent, options: nil) ?? color
            let comps = rgbColor.components ?? [0, 0, 0, 1]
            let rgb: [CGFloat] = comps.count >= 3 ? Array(comps[0..<3]) : [comps[0], comps[0], comps[0]]
            let locs: [CGFloat] = [0, 0.75, 1]
            // Typed step by step: older compilers time out on the one-line version.
            let alphas: [CGFloat] = [0.35, 0.5, 0]
            var colors: [CGColor] = []
            for a in alphas {
                let parts: [CGFloat] = rgb + [a]
                if let col = CGColor(colorSpace: space, components: parts) { colors.append(col) }
            }
            let cols = colors as CFArray
            if let g = CGGradient(colorsSpace: space, colors: cols, locations: locs) {
                ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
            }
        }
        ctx.restoreGState()
    }

    /// Opacity used when compositing a non-building stroke buffer onto the layer.
    public var strokeOpacity: CGFloat {
        switch kind {
        case .marker: return 0.5
        case .watercolor: return 0.75
        default: return 1
        }
    }
}
