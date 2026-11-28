import CoreGraphics
import Foundation

/// Straight (non‑premultiplied) RGBA color, components in 0...1, expressed in the
/// document working color space (sRGB or Display P3).
public struct RGBAColor: Equatable, Hashable, Codable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r.clamped01; self.g = g.clamped01; self.b = b.clamped01; self.a = a.clamped01
    }

    public init(r8: UInt8, g8: UInt8, b8: UInt8, a8: UInt8 = 255) {
        self.init(r: Double(r8) / 255, g: Double(g8) / 255, b: Double(b8) / 255, a: Double(a8) / 255)
    }

    public static let black = RGBAColor(r: 0, g: 0, b: 0)
    public static let white = RGBAColor(r: 1, g: 1, b: 1)
    public static let clear = RGBAColor(r: 0, g: 0, b: 0, a: 0)

    public var r8: UInt8 { UInt8((r * 255).rounded()) }
    public var g8: UInt8 { UInt8((g * 255).rounded()) }
    public var b8: UInt8 { UInt8((b * 255).rounded()) }
    public var a8: UInt8 { UInt8((a * 255).rounded()) }

    public func withAlpha(_ alpha: Double) -> RGBAColor { RGBAColor(r: r, g: g, b: b, a: alpha) }

    public var inverted: RGBAColor { RGBAColor(r: 1 - r, g: 1 - g, b: 1 - b, a: a) }

    public func cgColor(in space: CGColorSpace) -> CGColor {
        CGColor(colorSpace: space, components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])
            ?? CGColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    // MARK: HEX

    /// "#RRGGBB" or "#RRGGBBAA".
    public func hexString(includeAlpha: Bool = false) -> String {
        includeAlpha
            ? String(format: "#%02X%02X%02X%02X", r8, g8, b8, a8)
            : String(format: "#%02X%02X%02X", r8, g8, b8)
    }

    /// Accepts "#RGB", "#RRGGBB", "#RRGGBBAA", with or without "#".
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.allSatisfy({ $0.isHexDigit }) else { return nil }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        if s.count == 6 {
            self.init(r8: UInt8((v >> 16) & 0xFF), g8: UInt8((v >> 8) & 0xFF), b8: UInt8(v & 0xFF))
        } else {
            self.init(r8: UInt8((v >> 24) & 0xFF), g8: UInt8((v >> 16) & 0xFF), b8: UInt8((v >> 8) & 0xFF), a8: UInt8(v & 0xFF))
        }
    }

    // MARK: HSV  (h in 0...360, s/v in 0...1)

    public var hsv: (h: Double, s: Double, v: Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        let h = RGBAColor.hue(r: r, g: g, b: b, max: mx, delta: d)
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    public init(h: Double, s: Double, v: Double, a: Double = 1) {
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = v * s, x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r1, g1, b1) = RGBAColor.sector(hh, c, x)
        self.init(r: r1 + m, g: g1 + m, b: b1 + m, a: a)
    }

    // MARK: HSL  (h in 0...360, s/l in 0...1)

    public var hsl: (h: Double, s: Double, l: Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        let l = (mx + mn) / 2
        let s = d == 0 ? 0 : d / (1 - abs(2 * l - 1))
        return (RGBAColor.hue(r: r, g: g, b: b, max: mx, delta: d), s, l)
    }

    public init(h: Double, s: Double, l: Double, a: Double = 1) {
        let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = (1 - abs(2 * l - 1)) * s, x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
        let (r1, g1, b1) = RGBAColor.sector(hh, c, x)
        self.init(r: r1 + m, g: g1 + m, b: b1 + m, a: a)
    }

    private static func hue(r: Double, g: Double, b: Double, max mx: Double, delta d: Double) -> Double {
        guard d > 0 else { return 0 }
        var h: Double
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }

    private static func sector(_ hh: Double, _ c: Double, _ x: Double) -> (Double, Double, Double) {
        switch hh {
        case 0..<1: return (c, x, 0)
        case 1..<2: return (x, c, 0)
        case 2..<3: return (0, c, x)
        case 3..<4: return (0, x, c)
        case 4..<5: return (x, 0, c)
        default: return (c, 0, x)
        }
    }
}

extension Double {
    var clamped01: Double { Swift.min(1, Swift.max(0, self.isNaN ? 0 : self)) }
}

/// Default palette, organised like a classic paint program (2 rows × 10).
/// Plain basic colors (colors are not proprietary assets).
public enum DefaultPalette {
    public static let colors: [RGBAColor] = [
        "#000000", "#7F7F7F", "#880015", "#ED1C24", "#FF7F27", "#FFF200", "#22B14C", "#00A2E8", "#3F48CC", "#A349A4",
        "#FFFFFF", "#C3C3C3", "#B97A57", "#FFAEC9", "#FFC90E", "#EFE4B0", "#B5E61D", "#99D9EA", "#7092BE", "#C8BFE7",
    ].compactMap { RGBAColor(hex: $0) }
}
