import AppKit
import PaintCore

/// Rectangular and free-form selection, plus move / resize / rotate of the selected pixels.
final class SelectTool: CanvasTool {
    unowned let view: CanvasView
    let freeForm: Bool
    init(view: CanvasView, freeForm: Bool) { self.view = view; self.freeForm = freeForm }

    private enum Drag {
        case none
        case creating(start: CGPoint)
        case lasso([CGPoint])
        case moving(start: CGPoint, origin: CGRect)
        case resizing(handle: Int, start: CGPoint, origin: CGRect)
        case rotating(startAngle: CGFloat, origin: CGFloat)
    }
    private var drag: Drag = .none
    private var draft: CGRect?

    var isBusy: Bool { if case .none = drag { return view.floating != nil }; return true }
    var cursor: NSCursor { .crosshair }

    func mouseDown(_ e: PointerEvent) {
        let v = view.toView(e.p)
        if let f = view.floating {
            if let h = view.hitFloatingHandle(v) {
                if h == 8 {
                    drag = .rotating(startAngle: angle(e.p, f), origin: f.rotation)
                } else {
                    drag = .resizing(handle: h, start: e.p, origin: f.rect)
                }
                return
            }
            if f.hitTest(e.p) {
                if e.command { beginDragOut(f); return }
                drag = .moving(start: e.p, origin: f.rect)
                return
            }
            view.commitFloating()
        } else if let sel = view.selection, sel.path.contains(e.p, using: sel.evenOdd ? .evenOdd : .winding) || (sel.mask != nil && sel.bounds.contains(e.p)) {
            // Drag the selected pixels (Option = duplicate).
            if view.liftSelection(duplicate: e.option), let f = view.floating {
                drag = .moving(start: e.p, origin: f.rect)
            }
            return
        } else if let sel = view.selection, view.floating == nil {
            _ = sel
            // Resize handle on a plain selection lifts it too.
            view.selection = nil
        }
        if freeForm { drag = .lasso([clamp(e.p)]) } else { drag = .creating(start: clamp(e.p)); draft = nil }
    }

    func mouseDragged(_ e: PointerEvent) {
        switch drag {
        case .creating(let start):
            var r = ShapeGeometry.dragRect(from: start, to: clamp(e.p), square: e.shift)
            r = r.integral.intersection(view.canvas.bounds.cgRect)
            draft = r
            view.selection = r.width >= 1 && r.height >= 1 ? SelectionRegion(rect: r) : nil
        case .lasso(var pts):
            pts.append(clamp(e.p))
            drag = .lasso(pts)
            view.selection = SelectionRegion(path: SelectionOps.lassoPath(pts))
        case let .moving(start, origin):
            guard var f = view.floating else { drag = .none; return }
            f.rect.origin = CGPoint(x: (origin.minX + e.p.x - start.x).rounded(), y: (origin.minY + e.p.y - start.y).rounded())
            view.floating = f
        case let .resizing(h, start, origin):
            guard var f = view.floating else { drag = .none; return }
            f.rect = resized(origin, handle: h, dx: e.p.x - start.x, dy: e.p.y - start.y, keepRatio: e.shift)
            view.floating = f
        case let .rotating(startAngle, origin):
            guard var f = view.floating else { drag = .none; return }
            var a = origin + angle(e.p, f) - startAngle
            if e.shift { a = (a / (.pi / 12)).rounded() * (.pi / 12) }   // 15° steps
            f.rotation = a
            view.floating = f
        case .none: break
        }
        view.needsDisplay = true
    }

    func mouseUp(_ e: PointerEvent) {
        if case .lasso(let pts) = drag, pts.count < 3 { view.selection = nil }
        if case .creating = drag, draft == nil { view.selection = nil }
        drag = .none
        view.needsDisplay = true
    }

    func commit() { view.commitFloating() }

    func cancel() {
        if view.floating != nil { view.commitFloating() } else { view.selection = nil }
        drag = .none
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, p.x), CGFloat(view.canvas.width)), y: min(max(0, p.y), CGFloat(view.canvas.height)))
    }

    private func angle(_ p: CGPoint, _ f: FloatingPixels) -> CGFloat { atan2(p.y - f.rect.midY, p.x - f.rect.midX) + .pi / 2 }

    private func resized(_ r: CGRect, handle h: Int, dx: CGFloat, dy: CGFloat, keepRatio: Bool) -> CGRect {
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        if [0, 6, 7].contains(h) { minX += dx }
        if [2, 3, 4].contains(h) { maxX += dx }
        if [0, 1, 2].contains(h) { minY += dy }
        if [4, 5, 6].contains(h) { maxY += dy }
        var out = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: max(1, abs(maxX - minX)), height: max(1, abs(maxY - minY)))
        if keepRatio, r.height > 0 {
            let ratio = r.width / r.height
            if [1, 5].contains(h) { out.size.width = out.height * ratio } else { out.size.height = out.width / ratio }
        }
        return out.integral
    }

    /// Command-drag: export the floating pixels to Finder or another application.
    private func beginDragOut(_ f: FloatingPixels) {
        guard let event = NSApp.currentEvent else { return }
        let ns = NSImage(cgImage: f.image, size: NSSize(width: f.image.width, height: f.image.height))
        let item = NSDraggingItem(pasteboardWriter: ns)
        let vr = view.viewRect(for: f.rect)
        item.setDraggingFrame(vr, contents: ns)
        view.beginDraggingSession(with: [item], event: event, source: view)
    }
}

extension CanvasView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}
