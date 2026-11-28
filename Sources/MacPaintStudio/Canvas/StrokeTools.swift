import AppKit
import PaintCore

/// Pencil (pixel-perfect), brushes and eraser.
final class StrokeTool: CanvasTool {
    enum Mode { case pencil, brush, eraser }
    unowned let view: CanvasView
    let mode: Mode
    private var renderer: BrushRenderer?
    private var dirty: CGRect = .null
    private var lastPixel: (Int, Int)?
    private var layer: RasterLayer?
    private var color: RGBAColor = .black
    private var hover: CGPoint?
    private var strokeStart: CGPoint?
    private var lastPoint: CGPoint?

    init(view: CanvasView, mode: Mode) { self.view = view; self.mode = mode }

    var isBusy: Bool { layer != nil }
    var cursor: NSCursor { .crosshair }

    private var state: ToolState { view.state }

    func mouseDown(_ e: PointerEvent) {
        guard let l = view.editableLayer() else { return }
        layer = l
        color = e.secondary ? state.secondary : state.primary
        view.doc.beginPixelEdit(l)
        dirty = .null
        var p = e.p
        // Shift-click: straight line from the end of the previous stroke.
        if e.shift, let last = lastPoint { p = last } else { lastPoint = nil }
        strokeStart = p
        switch mode {
        case .pencil:
            lastPixel = nil
            plotPencil(to: (Int(floor(p.x)), Int(floor(p.y))))
        case .brush, .eraser:
            let kind: BrushKind = mode == .eraser ? .eraser : state.brush
            let cg = (mode == .eraser && state.eraseToSecondary ? state.secondary : color).cgColor(in: .sRGB)
            renderer = BrushRenderer(kind: kind, size: state.size, color: cg, antialias: state.antialias,
                                     smoothing: CGFloat(state.smoothing), seed: UInt64(abs(p.x * 7919 + p.y * 104729)))
            if mode == .brush, !kind.buildsUp {
                view.strokeLayer = RasterLayer(width: l.width, height: l.height, name: "stroke", colorSpace: l.colorSpace)
                view.strokeAlpha = renderer?.strokeOpacity ?? 1
                view.strokeTargetLayer = l.id
            }
            stamp(p, pressure: e.pressure)
        }
        if e.shift, lastPoint != nil { mouseDragged(e) }
    }

    func mouseDragged(_ e: PointerEvent) {
        guard layer != nil else { return }
        switch mode {
        case .pencil: plotPencil(to: e.pixel)
        case .brush, .eraser: stamp(e.p, pressure: e.pressure)
        }
    }

    func mouseUp(_ e: PointerEvent) {
        guard let l = layer else { return }
        if let s = view.strokeLayer, let img = s.liveImage() {
            l.draw { ctx in ctx.setAlpha(view.strokeAlpha); ctx.drawUpright(img, in: l.bounds.cgRect) }
        }
        view.strokeLayer = nil; view.strokeTargetLayer = nil
        renderer = nil; layer = nil; lastPixel = nil
        lastPoint = e.p
        let name: String
        switch mode {
        case .pencil: name = tr("Crayon")
        case .eraser: name = tr("Gomme")
        case .brush: name = state.brush.title
        }
        view.doc.endPixelEdit(name, dirty: dirty.isNull ? nil : PixelRect(dirty))
        if mode != .eraser { state.noteUsed(color) }
        view.needsDisplay = true
    }

    func mouseMoved(_ p: CGPoint) {
        let old = hover
        hover = p
        let r = max(state.size, 1) + 4
        if let o = old { view.invalidate(image: CGRect(x: o.x - r, y: o.y - r, width: r * 2, height: r * 2)) }
        view.invalidate(image: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
    }

    func cancel() {
        guard layer != nil else { return }
        view.strokeLayer = nil; view.strokeTargetLayer = nil
        renderer = nil; layer = nil
        view.doc.cancelPixelEdit()
    }

    func drawOverlay(in ctx: CGContext) {
        // Brush footprint preview.
        guard let h = hover, layer == nil, mode != .pencil || state.size > 2 else { return }
        let s = max(1, state.size)
        ctx.saveGState()
        ctx.setLineWidth(1 / view.zoom)
        ctx.setStrokeColor(NSColor.gray.withAlphaComponent(0.8).cgColor)
        if mode == .pencil {
            ctx.stroke(CGRect(x: floor(h.x - s / 2 + 0.5), y: floor(h.y - s / 2 + 0.5), width: s, height: s))
        } else {
            ctx.strokeEllipse(in: CGRect(x: h.x - s / 2, y: h.y - s / 2, width: s, height: s))
        }
        ctx.restoreGState()
    }

    // MARK: Pencil: aliased, pixel exact

    private func plotPencil(to px: (Int, Int)) {
        guard let l = layer else { return }
        let pts = lastPixel.map { LineRaster.points(from: $0, to: px) } ?? [px]
        lastPixel = px
        let s = max(1, Int(state.size.rounded()))
        let half = s / 2
        let cg = color.cgColor(in: .sRGB)
        var r = CGRect.null
        l.draw { ctx in
            ctx.setShouldAntialias(false)
            ctx.setBlendMode(color.a < 1 ? .normal : .copy)
            ctx.setFillColor(cg)
            for (x, y) in pts {
                let rr = CGRect(x: x - half, y: y - half, width: s, height: s)
                ctx.fill(rr); r = r.union(rr)
            }
        }
        dirty = dirty.union(r)
        view.invalidate(image: r)
    }

    // MARK: Brush / eraser

    private func stamp(_ p: CGPoint, pressure: CGFloat) {
        guard var rend = renderer, let l = layer else { return }
        let target = view.strokeLayer ?? l
        var r = CGRect.null
        target.draw { ctx in
            if mode == .eraser && !state.eraseToSecondary { ctx.setBlendMode(.clear) }
            r = rend.addPoint(p, pressure: pressure, in: ctx)
        }
        renderer = rend
        dirty = dirty.union(r)
        view.invalidate(image: r)
    }
}

/// Paint bucket.
final class FillTool: CanvasTool {
    unowned let view: CanvasView
    init(view: CanvasView) { self.view = view }
    var cursor: NSCursor { .crosshair }

    func mouseDown(_ e: PointerEvent) {}
    func mouseDragged(_ e: PointerEvent) {}
    func mouseUp(_ e: PointerEvent) {
        guard let l = view.editableLayer() else { return }
        let (x, y) = e.pixel
        guard x >= 0, y >= 0, x < l.width, y < l.height else { return }
        let s = view.state
        let color = e.secondary ? s.secondary : s.primary
        var sample: RasterLayer?
        if s.fillSampleAllLayers, let img = view.canvas.compositeImage() {
            let tmp = RasterLayer(width: l.width, height: l.height, name: "sample", colorSpace: l.colorSpace)
            tmp.draw { $0.drawUpright(img, in: tmp.bounds.cgRect) }
            sample = tmp
        }
        view.doc.beginPixelEdit(l)
        do {
            let opts = FloodFill.Options(tolerance: s.fillTolerance, contiguous: s.fillContiguous, antialiasEdges: s.antialias)
            let r = try FloodFill.fill(layer: l, sample: sample, x: x, y: y, color: color, options: opts)
            view.doc.endPixelEdit(tr("Remplissage"), dirty: r)
            s.noteUsed(color)
        } catch {
            view.doc.cancelPixelEdit()
            NSSound.beep()
        }
        view.needsDisplay = true
    }
}

/// Color picker: samples the visible composite.
final class PickerTool: CanvasTool {
    unowned let view: CanvasView
    init(view: CanvasView) { self.view = view }
    var cursor: NSCursor { .crosshair }

    func mouseDown(_ e: PointerEvent) { pick(e) }
    func mouseDragged(_ e: PointerEvent) { pick(e) }
    func mouseUp(_ e: PointerEvent) {
        pick(e)
        // Like the classic behaviour: return to the previous tool after picking.
        let prev = view.state.previousTool
        if prev != .picker { view.state.tool = prev }
    }

    private func pick(_ e: PointerEvent) {
        let (x, y) = e.pixel
        guard x >= 0, y >= 0, x < view.canvas.width, y < view.canvas.height else { return }
        let c = view.canvas.compositeColor(x: x, y: y)
        if e.secondary { view.state.secondary = c } else { view.state.primary = c }
        view.onStatus?("\(tr("Couleur")) \(c.hexString(includeAlpha: c.a < 1))")
    }
}

/// Magnifier: click to zoom in, right/option-click to zoom out.
final class MagnifierTool: CanvasTool {
    unowned let view: CanvasView
    init(view: CanvasView) { self.view = view }
    var cursor: NSCursor { .crosshair }
    func mouseDown(_ e: PointerEvent) {}
    func mouseDragged(_ e: PointerEvent) {}
    func mouseUp(_ e: PointerEvent) {
        let v = view.toView(e.p)
        if e.secondary || e.option { view.zoomOut(at: v) } else { view.zoomIn(at: v) }
    }
}
