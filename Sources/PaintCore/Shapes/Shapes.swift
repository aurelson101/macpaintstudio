import CoreGraphics
import Foundation

/// Every shape offered in the Shapes gallery. Line, curve and polygon are
/// point-based; all others are defined by a bounding rectangle.
public enum ShapeKind: String, CaseIterable, Codable, Sendable {
    case line, curve, rectangle, roundedRectangle, square, ellipse, circle
    case triangle, rightTriangle, diamond, pentagon, hexagon
    case arrowRight, arrowLeft, arrowUp, arrowDown
    case star4, star5, star6
    case calloutRectangle, calloutRounded, calloutCloud
    case heart, lightning, polygon

    public var isRectBased: Bool { !(self == .line || self == .curve || self == .polygon) }
    /// Shapes whose aspect ratio is always 1:1.
    public var forcesSquare: Bool { self == .square || self == .circle }

    /// SF Symbol used for the gallery button.
    public var symbolName: String {
        switch self {
        case .line: return "line.diagonal"
        case .curve: return "scribble"
        case .rectangle: return "rectangle"
        case .roundedRectangle: return "app"
        case .square: return "square"
        case .ellipse: return "oval"
        case .circle: return "circle"
        case .triangle: return "triangle"
        case .rightTriangle: return "triangle.bottomhalf.filled"
        case .diamond: return "diamond"
        case .pentagon: return "pentagon"
        case .hexagon: return "hexagon"
        case .arrowRight: return "arrow.right"
        case .arrowLeft: return "arrow.left"
        case .arrowUp: return "arrow.up"
        case .arrowDown: return "arrow.down"
        case .star4: return "sparkle"
        case .star5: return "star"
        case .star6: return "staroflife"
        case .calloutRectangle: return "text.bubble"
        case .calloutRounded: return "bubble.left"
        case .calloutCloud: return "bubble.middle.bottom"
        case .heart: return "heart"
        case .lightning: return "bolt"
        case .polygon: return "skew"
        }
    }

    /// Path for rect-based shapes, in the rectangle's coordinate space (top-left origin).
    public func path(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        let r = r.standardized
        let (x, y, w, h) = (r.minX, r.minY, r.width, r.height)
        func pt(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint { CGPoint(x: x + fx * w, y: y + fy * h) }
        func poly(_ pts: [CGPoint]) { p.addLines(between: pts); p.closeSubpath() }

        switch self {
        case .rectangle, .square: p.addRect(r)
        case .roundedRectangle:
            let rad = min(w, h) * 0.15
            p.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
        case .ellipse, .circle: p.addEllipse(in: r)
        case .triangle: poly([pt(0.5, 0), pt(1, 1), pt(0, 1)])
        case .rightTriangle: poly([pt(0, 0), pt(1, 1), pt(0, 1)])
        case .diamond: poly([pt(0.5, 0), pt(1, 0.5), pt(0.5, 1), pt(0, 0.5)])
        case .pentagon: poly(ShapeKind.regular(5, in: r))
        case .hexagon: poly([pt(0.25, 0), pt(0.75, 0), pt(1, 0.5), pt(0.75, 1), pt(0.25, 1), pt(0, 0.5)])
        case .arrowRight: poly([pt(0, 0.3), pt(0.6, 0.3), pt(0.6, 0), pt(1, 0.5), pt(0.6, 1), pt(0.6, 0.7), pt(0, 0.7)])
        case .arrowLeft: poly([pt(1, 0.3), pt(0.4, 0.3), pt(0.4, 0), pt(0, 0.5), pt(0.4, 1), pt(0.4, 0.7), pt(1, 0.7)])
        case .arrowUp: poly([pt(0.3, 1), pt(0.3, 0.4), pt(0, 0.4), pt(0.5, 0), pt(1, 0.4), pt(0.7, 0.4), pt(0.7, 1)])
        case .arrowDown: poly([pt(0.3, 0), pt(0.3, 0.6), pt(0, 0.6), pt(0.5, 1), pt(1, 0.6), pt(0.7, 0.6), pt(0.7, 0)])
        case .star4: poly(ShapeKind.star(4, inner: 0.38, in: r))
        case .star5: poly(ShapeKind.star(5, inner: 0.4, in: r))
        case .star6: poly(ShapeKind.star(6, inner: 0.5, in: r))
        case .calloutRectangle:
            poly([pt(0, 0), pt(1, 0), pt(1, 0.75), pt(0.45, 0.75), pt(0.2, 1), pt(0.25, 0.75), pt(0, 0.75)])
        case .calloutRounded:
            let body = CGRect(x: x, y: y, width: w, height: h * 0.75)
            let rad = min(body.width, body.height) * 0.25
            p.addRoundedRect(in: body, cornerWidth: rad, cornerHeight: rad)
            p.move(to: pt(0.22, 0.74)); p.addLine(to: pt(0.15, 1)); p.addLine(to: pt(0.42, 0.74)); p.closeSubpath()
        case .calloutCloud:
            // Overlapping ellipses + trailing bubbles.
            let blobs: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.05, 0.15, 0.4, 0.4), (0.25, 0.0, 0.45, 0.45), (0.55, 0.08, 0.4, 0.42),
                (0.0, 0.35, 0.45, 0.35), (0.3, 0.32, 0.45, 0.38), (0.6, 0.3, 0.4, 0.38),
            ]
            for b in blobs { p.addEllipse(in: CGRect(x: x + b.0 * w, y: y + b.1 * h, width: b.2 * w, height: b.3 * h)) }
            p.addEllipse(in: CGRect(x: x + 0.2 * w, y: y + 0.76 * h, width: 0.1 * w, height: 0.1 * h))
            p.addEllipse(in: CGRect(x: x + 0.12 * w, y: y + 0.9 * h, width: 0.06 * w, height: 0.06 * h))
        case .heart:
            p.move(to: pt(0.5, 1))
            p.addCurve(to: pt(0, 0.3), control1: pt(0.2, 0.8), control2: pt(0, 0.55))
            p.addCurve(to: pt(0.5, 0.2), control1: pt(0, 0.0), control2: pt(0.4, -0.05))
            p.addCurve(to: pt(1, 0.3), control1: pt(0.6, -0.05), control2: pt(1, 0.0))
            p.addCurve(to: pt(0.5, 1), control1: pt(1, 0.55), control2: pt(0.8, 0.8))
            p.closeSubpath()
        case .lightning:
            poly([pt(0.55, 0), pt(0.15, 0.55), pt(0.45, 0.55), pt(0.3, 1), pt(0.85, 0.4), pt(0.55, 0.4), pt(0.75, 0)])
        case .line: p.move(to: pt(0, 0)); p.addLine(to: pt(1, 1))
        case .curve, .polygon: p.addRect(r)
        }
        return p
    }

    static func regular(_ n: Int, in r: CGRect) -> [CGPoint] {
        (0..<n).map { i in
            let a = -CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / CGFloat(n)
            return CGPoint(x: r.midX + cos(a) * r.width / 2, y: r.midY + sin(a) * r.height / 2)
        }
    }

    static func star(_ n: Int, inner: CGFloat, in r: CGRect) -> [CGPoint] {
        (0..<(2 * n)).map { i in
            let a = -CGFloat.pi / 2 + CGFloat(i) * .pi / CGFloat(n)
            let k: CGFloat = i % 2 == 0 ? 1 : inner
            return CGPoint(x: r.midX + cos(a) * r.width / 2 * k, y: r.midY + sin(a) * r.height / 2 * k)
        }
    }
}

/// How a shape's outline / interior is painted.
public enum ShapeStyle: String, CaseIterable, Codable, Sendable {
    case none, solid, dashed, crayon, marker, watercolor
}

public enum ShapeGeometry {
    /// Rectangle from a drag, constrained to a square when `square` is true.
    public static func dragRect(from a: CGPoint, to b: CGPoint, square: Bool, fromCenter: Bool = false) -> CGRect {
        var dx = b.x - a.x, dy = b.y - a.y
        if square {
            let m = max(abs(dx), abs(dy))
            dx = dx < 0 ? -m : m; dy = dy < 0 ? -m : m
        }
        if fromCenter { return CGRect(x: a.x - abs(dx), y: a.y - abs(dy), width: abs(dx) * 2, height: abs(dy) * 2) }
        return CGRect(x: a.x, y: a.y, width: dx, height: dy).standardized
    }

    /// Snaps the end point of a line to multiples of 45°.
    public static func snap45(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
        let len = hypot(dx, dy)
        return CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
    }

    /// Cubic Bézier used by the curve tool: start, end and two bend points.
    public static func curvePath(start: CGPoint, end: CGPoint, c1: CGPoint?, c2: CGPoint?) -> CGPath {
        let p = CGMutablePath()
        p.move(to: start)
        p.addCurve(to: end, control1: c1 ?? start, control2: c2 ?? c1 ?? end)
        return p
    }
}
