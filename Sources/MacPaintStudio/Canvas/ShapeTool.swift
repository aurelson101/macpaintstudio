import AppKit
import PaintCore

/// Shapes, line, curve and polygon. Shapes stay editable (move / resize handles)
/// until validated (Enter, click outside, tool change), then are rasterised.
final class ShapeTool: CanvasTool {
    unowned let view: CanvasView
    init(view: CanvasView) { self.view = view }

    private enum Phase {
        case idle
        case dragging(start: CGPoint)
        case editing
        case curveBend(stage: Int)   // 1 = first bend point, 2 = second
        case polygon
    }

    private var phase: Phase = .idle
    private var kind: ShapeKind = .rectangle
    private var rect: CGRect = .zero          // rect-based shapes
    private var a: CGPoint = .zero, b: CGPoint = .zero   // line / curve endpoints
    private var c1: CGPoint?, c2: CGPoint?
    private var points: [CGPoint] = []         // polygon
    private var hover: CGPoint?
    private var dragHandle: Int?               // 0..7 rect handles, 100/101 line endpoints, -1 move
    private var dragOrigin: CGPoint = .zero
    private var rectAtDragStart: CGRect = .zero
    private var abAtDragStart: (CGPoint, CGPoint) = (.zero, .zero)
    private var useSecondary = false

    var isBusy: Bool { if case .idle = phase { return false }; return true }
    var cursor: NSCursor { .crosshair }
    private var s: ToolState { view.state }
    private var handleRadius: CGFloat { 5 / view.zoom }

    // MARK: Path

    private func currentPath() -> CGPath? {
        switch kind {
        case .line:
            let p = CGMutablePath(); p.move(to: a); p.addLine(to: b); return p
        case .curve:
            return ShapeGeometry.curvePath(start: a, end: b, c1: c1, c2: c2)
        case .polygon:
            guard points.count > 1 else { return nil }
            let p = CGMutablePath(); p.addLines(between: points + (hover.map { [$0] } ?? []))
            return p
        default:
            guard rect.width >= 1, rect.height >= 1 else { return nil }
            return kind.path(in: rect)
        }
    }

    private func renderer() -> ShapeRenderer {
        let outline = useSecondary ? s.secondary : s.primary
        let fill = useSecondary ? s.primary : s.secondary
        return ShapeRenderer(outline: s.outline, fill: s.shapeFill, outlineColor: outline.cgColor(in: .sRGB),
                             fillColor: fill.cgColor(in: .sRGB), lineWidth: s.size, antialias: s.antialias)
    }

    private var isClosed: Bool { kind.isRectBased || (kind == .polygon && isPolygonClosed) }
    private var isPolygonClosed = false

    // MARK: Events

    func mouseDown(_ e: PointerEvent) {
        switch phase {
        case .editing:
            if let h = hitHandle(e.p) { beginHandleDrag(h, e.p); return }
            if kind.isRectBased, rect.insetBy(dx: -handleRadius, dy: -handleRadius).contains(e.p) { beginHandleDrag(-1, e.p); return }
            if kind == .line, distanceToSegment(e.p, a, b) < max(4 / view.zoom, s.size) { beginHandleDrag(-1, e.p); return }
            commit()
            start(e)
        case .curveBend(let stage):
            if stage == 1 { c1 = e.p } else { c2 = e.p }
            view.needsDisplay = true
        case .polygon:
            if e.clickCount >= 2 { finishPolygon(closed: false); return }
            if let first = points.first, points.count > 2, hypot(e.p.x - first.x, e.p.y - first.y) < 8 / view.zoom {
                finishPolygon(closed: true); return
            }
            points.append(e.shift ? ShapeGeometry.snap45(from: points.last!, to: e.p) : e.p)
            view.needsDisplay = true
        case .idle, .dragging:
            start(e)
        }
    }

    private func start(_ e: PointerEvent) {
        guard view.editableLayer() != nil else { return }
        kind = s.shape
        useSecondary = e.secondary
        c1 = nil; c2 = nil
        switch kind {
        case .polygon:
            points = [e.p]; isPolygonClosed = false; phase = .polygon
        case .line, .curve:
            a = e.p; b = e.p; phase = .dragging(start: e.p)
        default:
            rect = CGRect(origin: e.p, size: .zero); phase = .dragging(start: e.p)
        }
    }

    func mouseDragged(_ e: PointerEvent) {
        switch phase {
        case .dragging(let start):
            switch kind {
            case .line, .curve: b = e.shift ? ShapeGeometry.snap45(from: start, to: e.p) : e.p
            default: rect = ShapeGeometry.dragRect(from: start, to: e.p, square: e.shift || kind.forcesSquare, fromCenter: e.option)
            }
        case .editing:
            dragEdit(e)
        case .curveBend(let stage):
            if stage == 1 { c1 = e.p } else { c2 = e.p }
        case .polygon:
            hover = e.p
        case .idle: return
        }
        view.needsDisplay = true
    }

    func mouseUp(_ e: PointerEvent) {
        switch phase {
        case .dragging:
            if kind == .curve {
                if hypot(b.x - a.x, b.y - a.y) < 1 { phase = .idle } else { phase = .curveBend(stage: 1) }
            } else if kind == .line {
                phase = hypot(b.x - a.x, b.y - a.y) < 1 ? .idle : .editing
            } else {
                phase = (rect.width < 1 || rect.height < 1) ? .idle : .editing
            }
        case .editing:
            dragHandle = nil
        case .curveBend(let stage):
            if stage == 1 { phase = .curveBend(stage: 2) } else { commit() }
        default: break
        }
        view.needsDisplay = true
    }

    func mouseMoved(_ p: CGPoint) {
        if case .polygon = phase { hover = p; view.needsDisplay = true }
    }

    func keyDown(_ e: NSEvent) -> Bool {
        if case .polygon = phase, e.keyCode == 36 || e.keyCode == 76 { finishPolygon(closed: true); return true }
        return false
    }

    // MARK: Editing handles

    private func handlePoints() -> [CGPoint] {
        if kind == .line { return [a, b] }
        guard kind.isRectBased else { return [] }
        let r = rect
        return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
                CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
    }

    private func hitHandle(_ p: CGPoint) -> Int? {
        for (i, h) in handlePoints().enumerated() where hypot(h.x - p.x, h.y - p.y) <= handleRadius * 1.4 {
            return kind == .line ? 100 + i : i
        }
        return nil
    }

    private func beginHandleDrag(_ h: Int, _ p: CGPoint) {
        dragHandle = h; dragOrigin = p; rectAtDragStart = rect; abAtDragStart = (a, b)
    }

    private func dragEdit(_ e: PointerEvent) {
        guard let h = dragHandle else { return }
        let dx = e.p.x - dragOrigin.x, dy = e.p.y - dragOrigin.y
        if h == -1 {
            rect = rectAtDragStart.offsetBy(dx: dx, dy: dy)
            a = CGPoint(x: abAtDragStart.0.x + dx, y: abAtDragStart.0.y + dy)
            b = CGPoint(x: abAtDragStart.1.x + dx, y: abAtDragStart.1.y + dy)
            return
        }
        if h == 100 { a = e.shift ? ShapeGeometry.snap45(from: b, to: e.p) : e.p; return }
        if h == 101 { b = e.shift ? ShapeGeometry.snap45(from: a, to: e.p) : e.p; return }
        var r = rectAtDragStart
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        if [0, 6, 7].contains(h) { minX += dx }
        if [2, 3, 4].contains(h) { maxX += dx }
        if [0, 1, 2].contains(h) { minY += dy }
        if [4, 5, 6].contains(h) { maxY += dy }
        r = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
        if e.shift || kind.forcesSquare {
            let ratio = rectAtDragStart.height > 0 ? rectAtDragStart.width / rectAtDragStart.height : 1
            if [1, 5].contains(h) { r.size.width = r.height * ratio } else { r.size.height = r.width / ratio }
        }
        rect = r
    }

    private func distanceToSegment(_ p: CGPoint, _ v: CGPoint, _ w: CGPoint) -> CGFloat {
        let l2 = pow(w.x - v.x, 2) + pow(w.y - v.y, 2)
        guard l2 > 0 else { return hypot(p.x - v.x, p.y - v.y) }
        let t = max(0, min(1, ((p.x - v.x) * (w.x - v.x) + (p.y - v.y) * (w.y - v.y)) / l2))
        return hypot(p.x - (v.x + t * (w.x - v.x)), p.y - (v.y + t * (w.y - v.y)))
    }

    // MARK: Commit / cancel

    private func finishPolygon(closed: Bool) {
        hover = nil
        isPolygonClosed = closed
        commit()
    }

    func commit() {
        defer { phase = .idle; points = []; hover = nil; dragHandle = nil; view.needsDisplay = true }
        if case .idle = phase { return }
        if case .dragging = phase, kind != .curve { return }
        var path = currentPath()
        if kind == .polygon {
            guard points.count > 1 else { return }
            let p = CGMutablePath(); p.addLines(between: points); if isPolygonClosed { p.closeSubpath() }
            path = p
        }
        guard let path, let layer = view.editableLayer() else { return }
        let rend = renderer()
        view.doc.beginPixelEdit(layer)
        layer.draw { rend.render(path, closed: isClosed, in: $0, space: layer.colorSpace, size: (layer.width, layer.height)) }
        let pad = s.size + 4
        view.doc.endPixelEdit(kind.title, dirty: PixelRect(path.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad)))
        s.noteUsed(useSecondary ? s.secondary : s.primary)
    }

    func cancel() {
        phase = .idle; points = []; hover = nil
        view.needsDisplay = true
    }

    // MARK: Overlay (live preview with the real renderer)

    func drawOverlay(in ctx: CGContext) {
        if case .idle = phase { return }
        if let path = currentPath() {
            let closed = kind.isRectBased
            renderer().render(path, closed: closed, in: ctx, space: view.canvas.colorSpace, size: (view.canvas.width, view.canvas.height))
        }
        ctx.saveGState()
        ctx.setLineWidth(1 / view.zoom)
        let accent = NSColor.controlAccentColor.cgColor
        if case .editing = phase {
            if kind.isRectBased {
                ctx.setStrokeColor(accent)
                ctx.setLineDash(phase: 0, lengths: [4 / view.zoom, 3 / view.zoom])
                ctx.stroke(rect)
                ctx.setLineDash(phase: 0, lengths: [])
            }
            for h in handlePoints() {
                let r = CGRect(x: h.x - handleRadius, y: h.y - handleRadius, width: handleRadius * 2, height: handleRadius * 2)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fill(r)
                ctx.setStrokeColor(accent); ctx.stroke(r)
            }
        }
        if case .curveBend = phase {
            ctx.setStrokeColor(NSColor.gray.cgColor)
            ctx.setLineDash(phase: 0, lengths: [3 / view.zoom, 3 / view.zoom])
            if let c1 { ctx.move(to: a); ctx.addLine(to: c1) }
            if let c2 { ctx.move(to: b); ctx.addLine(to: c2) }
            ctx.strokePath()
        }
        if case .polygon = phase, let first = points.first {
            let r = 4 / view.zoom
            ctx.setStrokeColor(accent)
            ctx.strokeEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
        }
        ctx.restoreGState()
    }
}
