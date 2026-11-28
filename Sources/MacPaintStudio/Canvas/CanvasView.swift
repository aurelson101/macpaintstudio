import AppKit
import PaintCore

/// Normalized pointer event in image coordinates.
struct PointerEvent {
    var p: CGPoint            // image coordinates (fractional)
    var secondary: Bool       // right button / ctrl-click → secondary color
    var shift: Bool, option: Bool, command: Bool
    var pressure: CGFloat
    var clickCount: Int
    var pixel: (Int, Int) { (Int(floor(p.x)), Int(floor(p.y))) }
}

protocol CanvasTool: AnyObject {
    func mouseDown(_ e: PointerEvent)
    func mouseDragged(_ e: PointerEvent)
    func mouseUp(_ e: PointerEvent)
    func mouseMoved(_ p: CGPoint)
    /// Context is in image coordinates (already scaled by the zoom).
    func drawOverlay(in ctx: CGContext)
    /// Escape.
    func cancel()
    /// Validate pending work (Enter, tool change, save…).
    func commit()
    func keyDown(_ e: NSEvent) -> Bool
    var cursor: NSCursor { get }
    /// Layer the tool is currently writing into (shown with a live preview), if any.
    var isBusy: Bool { get }
}

extension CanvasTool {
    func mouseMoved(_ p: CGPoint) {}
    func drawOverlay(in ctx: CGContext) {}
    func cancel() {}
    func commit() {}
    func keyDown(_ e: NSEvent) -> Bool { false }
    var cursor: NSCursor { .crosshair }
    var isBusy: Bool { false }
}

/// The drawing surface. Document view of an NSScrollView.
final class CanvasView: NSView {
    let doc: PaintDocument
    let state: ToolState
    var canvas: Canvas { doc.canvas }

    // Zoom & layout
    static let zoomLevels: [CGFloat] = [0.125, 0.25, 0.333, 0.5, 0.667, 0.75, 1, 1.5, 2, 3, 4, 5, 6, 8, 12, 16, 24, 32]
    static let minZoom: CGFloat = 0.125, maxZoom: CGFloat = 32
    private(set) var zoom: CGFloat = 1
    let margin: CGFloat = 24

    // Live stroke buffer (non-building brushes)
    var strokeLayer: RasterLayer?
    var strokeAlpha: CGFloat = 1
    var strokeTargetLayer: UUID?

    // Selection
    var selection: SelectionRegion? { didSet { selectionDidChange() } }
    var floating: FloatingPixels? { didSet { selectionDidChange() } }
    var floatingLayerID: UUID?
    var floatingSourceRect: PixelRect?
    var floatingActionName = ""
    private var antsPhase: CGFloat = 0
    private var antsTimer: Timer?

    // Interaction
    private(set) var tools: [Tool: CanvasTool] = [:]
    var activeTool: CanvasTool { tools[state.tool]! }
    private var spaceDown = false
    private var panning: (start: NSPoint, origin: NSPoint)?
    private var resizeDrag: (handle: Int, start: CGPoint, current: CGPoint)?
    private var lastCursorPixel: (Int, Int)?
    private var trackingArea: NSTrackingArea?

    // Callbacks to the window
    var onCursor: (((Int, Int)?) -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    var onSelection: ((CGSize?) -> Void)?
    var onStatus: ((String) -> Void)?
    var onCanvasResizePreview: ((CGSize?) -> Void)?

    init(document: PaintDocument, state: ToolState) {
        doc = document; self.state = state
        super.init(frame: .zero)
        wantsLayer = Prefs.hardwareAcceleration
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        tools = [
            .pencil: StrokeTool(view: self, mode: .pencil), .brush: StrokeTool(view: self, mode: .brush),
            .eraser: StrokeTool(view: self, mode: .eraser), .fill: FillTool(view: self), .picker: PickerTool(view: self),
            .magnifier: MagnifierTool(view: self), .text: TextTool(view: self), .shape: ShapeTool(view: self),
            .selectRect: SelectTool(view: self, freeForm: false), .selectFree: SelectTool(view: self, freeForm: true),
        ]
        registerForDraggedTypes([.fileURL, .png, .tiff, NSPasteboard.PasteboardType("public.jpeg")])
        setAccessibilityRole(.image)
        setAccessibilityLabel(tr("Zone de dessin"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Geometry

    var imageSize: CGSize { CGSize(width: canvas.width, height: canvas.height) }

    /// Top-left of the image in view coordinates (centered when smaller than the viewport).
    var imageOrigin: CGPoint {
        let s = CGSize(width: imageSize.width * zoom, height: imageSize.height * zoom)
        return CGPoint(x: max(margin, ((bounds.width - s.width) / 2).rounded()), y: max(margin, ((bounds.height - s.height) / 2).rounded()))
    }

    var imageRectInView: CGRect { CGRect(origin: imageOrigin, size: CGSize(width: imageSize.width * zoom, height: imageSize.height * zoom)) }

    func toImage(_ v: NSPoint) -> CGPoint {
        let o = imageOrigin
        return CGPoint(x: (v.x - o.x) / zoom, y: (v.y - o.y) / zoom)
    }

    func toView(_ p: CGPoint) -> NSPoint {
        let o = imageOrigin
        return NSPoint(x: o.x + p.x * zoom, y: o.y + p.y * zoom)
    }

    func viewRect(for r: CGRect) -> NSRect {
        let o = imageOrigin
        return NSRect(x: o.x + r.minX * zoom, y: o.y + r.minY * zoom, width: r.width * zoom, height: r.height * zoom).insetBy(dx: -4, dy: -4)
    }

    func invalidate(image r: CGRect?) {
        if let r { setNeedsDisplay(viewRect(for: r)) } else { needsDisplay = true }
    }

    /// Recomputes the document view size from the zoom and viewport.
    func relayout() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let need = NSSize(width: imageSize.width * zoom + margin * 2 + 16, height: imageSize.height * zoom + margin * 2 + 16)
        let size = NSSize(width: max(need.width, clip.bounds.width), height: max(need.height, clip.bounds.height))
        if frame.size != size { setFrameSize(size) }
        needsDisplay = true
    }

    // MARK: Zoom

    func setZoom(_ z: CGFloat, anchorView: NSPoint? = nil) {
        let nz = min(CanvasView.maxZoom, max(CanvasView.minZoom, z))
        guard let scroll = enclosingScrollView else { zoom = nz; return }
        let clip = scroll.contentView
        let anchor = anchorView ?? NSPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        let imgPt = toImage(anchor)
        let offsetInClip = NSPoint(x: anchor.x - clip.bounds.minX, y: anchor.y - clip.bounds.minY)
        zoom = nz
        relayout()
        let newView = toView(imgPt)
        clip.scroll(to: NSPoint(x: max(0, newView.x - offsetInClip.x), y: max(0, newView.y - offsetInClip.y)))
        scroll.reflectScrolledClipView(clip)
        (tools[.text] as? TextTool)?.layoutEditor()
        onZoom?(zoom)
    }

    func zoomIn(at p: NSPoint? = nil) {
        setZoom(CanvasView.zoomLevels.first { $0 > zoom + 0.001 } ?? CanvasView.maxZoom, anchorView: p)
    }

    func zoomOut(at p: NSPoint? = nil) {
        setZoom(CanvasView.zoomLevels.last { $0 < zoom - 0.001 } ?? CanvasView.minZoom, anchorView: p)
    }

    func zoomToFit() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let avail = NSSize(width: clip.bounds.width - margin * 2 - 16, height: clip.bounds.height - margin * 2 - 16)
        let z = min(avail.width / imageSize.width, avail.height / imageSize.height)
        setZoom(min(1, max(CanvasView.minZoom, z)))
    }

    override func magnify(with event: NSEvent) {
        setZoom(zoom * (1 + event.magnification), anchorView: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
            let f: CGFloat = event.scrollingDeltaY > 0 ? 1.1 : (event.scrollingDeltaY < 0 ? 1 / 1.1 : 1)
            setZoom(zoom * f, anchorView: convert(event.locationInWindow, from: nil))
        } else {
            super.scrollWheel(with: event)
        }
    }

    // MARK: Drawing

    private lazy var checkerColor: NSColor = makeChecker()

    func makeChecker() -> NSColor {
        let s = CGFloat(Prefs.checkerSize)
        let img = NSImage(size: NSSize(width: s * 2, height: s * 2), flipped: false) { r in
            let dark = Prefs.checkerDark
            (dark ? NSColor(white: 0.35, alpha: 1) : NSColor.white).setFill(); r.fill()
            (dark ? NSColor(white: 0.25, alpha: 1) : NSColor(white: 0.8, alpha: 1)).setFill()
            NSRect(x: 0, y: 0, width: s, height: s).fill(); NSRect(x: s, y: s, width: s, height: s).fill()
            return true
        }
        return NSColor(patternImage: img)
    }

    func preferencesChanged() { checkerColor = makeChecker(); wantsLayer = Prefs.hardwareAcceleration; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.underPageBackgroundColor.setFill()
        dirtyRect.fill()

        let ir = imageRectInView
        // Shadow + checkerboard
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 8, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        NSColor.white.setFill(); ir.fill()
        ctx.restoreGState()
        checkerColor.setFill()
        ir.intersection(dirtyRect).fill()

        // Layers
        ctx.saveGState()
        ctx.clip(to: ir.intersection(dirtyRect))
        ctx.translateBy(x: ir.minX, y: ir.minY)
        ctx.scaleBy(x: zoom, y: zoom)
        let quality: CGInterpolationQuality = (zoom >= 2 && Prefs.pixelPerfect) ? .none : (zoom < 1 ? .medium : .low)
        ctx.interpolationQuality = quality
        let full = CGRect(origin: .zero, size: imageSize)
        for (i, layer) in canvas.layers.enumerated() where layer.isVisible {
            // Zero-copy view of the pixels (drawn synchronously, never retained).
            if let img = layer.liveImage() {
                ctx.saveGState()
                ctx.setAlpha(CGFloat(layer.opacity))
                if floating != nil, layer.id == floatingLayerID || (floatingLayerID == nil && i == canvas.activeLayerIndex) {
                    // Draw the layer and its floating selection as one group so layer opacity applies once.
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                    ctx.drawUpright(img, in: full)
                    floating?.draw(in: ctx, quality: quality == .none ? .none : .high)
                    ctx.endTransparencyLayer()
                } else if let stroke = strokeLayer, layer.id == strokeTargetLayer, let simg = stroke.liveImage() {
                    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                    ctx.drawUpright(img, in: full)
                    ctx.setAlpha(strokeAlpha)
                    ctx.drawUpright(simg, in: full)
                    ctx.endTransparencyLayer()
                } else {
                    ctx.drawUpright(img, in: full)
                }
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()

        // Pixel grid
        if Prefs.showGrid && zoom >= 6 { drawGrid(ctx, ir: ir, dirty: dirtyRect) }

        // Tool overlay (image space)
        ctx.saveGState()
        ctx.translateBy(x: ir.minX, y: ir.minY)
        ctx.scaleBy(x: zoom, y: zoom)
        activeTool.drawOverlay(in: ctx)
        ctx.restoreGState()

        drawSelectionChrome(ctx)
        drawResizeHandles(ctx, ir: ir)
    }

    private func drawGrid(_ ctx: CGContext, ir: CGRect, dirty: CGRect) {
        let vis = ir.intersection(dirty)
        guard !vis.isEmpty else { return }
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(white: 0.5, alpha: 0.45).cgColor)
        ctx.setLineWidth(1 / (window?.backingScaleFactor ?? 2))
        let x0 = Int(floor((vis.minX - ir.minX) / zoom)), x1 = Int(ceil((vis.maxX - ir.minX) / zoom))
        let y0 = Int(floor((vis.minY - ir.minY) / zoom)), y1 = Int(ceil((vis.maxY - ir.minY) / zoom))
        for x in x0...x1 { let vx = ir.minX + CGFloat(x) * zoom; ctx.move(to: CGPoint(x: vx, y: vis.minY)); ctx.addLine(to: CGPoint(x: vx, y: vis.maxY)) }
        for y in y0...y1 { let vy = ir.minY + CGFloat(y) * zoom; ctx.move(to: CGPoint(x: vis.minX, y: vy)); ctx.addLine(to: CGPoint(x: vis.maxX, y: vy)) }
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Path of the current selection / floating pixels, in view coordinates.
    func selectionViewPath() -> CGPath? {
        let o = imageOrigin
        var t = CGAffineTransform(translationX: o.x, y: o.y).scaledBy(x: zoom, y: zoom)
        if let f = floating {
            let r = CGRect(x: -f.rect.width / 2, y: -f.rect.height / 2, width: f.rect.width, height: f.rect.height)
            var ft = f.transform.concatenating(t)
            return CGPath(rect: r, transform: &ft)
        }
        guard let s = selection else { return nil }
        return s.path.copy(using: &t)
    }

    private func drawSelectionChrome(_ ctx: CGContext) {
        guard let path = selectionViewPath() else { return }
        ctx.saveGState()
        if let mask = selection?.mask, floating == nil {
            // Tint the masked region.
            ctx.saveGState()
            let ir = imageRectInView
            ctx.translateBy(x: ir.minX, y: ir.maxY); ctx.scaleBy(x: 1, y: -1)
            ctx.clip(to: CGRect(x: 0, y: 0, width: ir.width, height: ir.height), mask: mask)
            ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.18).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: ir.width, height: ir.height))
            ctx.restoreGState()
        }
        ctx.setLineWidth(1)
        ctx.addPath(path); ctx.setStrokeColor(NSColor.white.cgColor); ctx.strokePath()
        ctx.addPath(path); ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineDash(phase: antsPhase, lengths: [4, 4]); ctx.strokePath()
        ctx.restoreGState()
        if floating != nil { drawFloatingHandles(ctx) }
    }

    // MARK: Floating selection handles

    /// Handle centers in view coordinates: 0..7 resize (clockwise from top-left), 8 = rotate.
    func floatingHandles() -> [NSPoint] {
        guard let f = floating else { return [] }
        let hw = f.rect.width / 2, hh = f.rect.height / 2
        let local: [CGPoint] = [
            CGPoint(x: -hw, y: -hh), CGPoint(x: 0, y: -hh), CGPoint(x: hw, y: -hh), CGPoint(x: hw, y: 0),
            CGPoint(x: hw, y: hh), CGPoint(x: 0, y: hh), CGPoint(x: -hw, y: hh), CGPoint(x: -hw, y: 0),
        ]
        var pts = local.map { toView($0.applying(f.transform)) }
        let top = toView(CGPoint(x: 0, y: -hh).applying(f.transform))
        let center = toView(CGPoint.zero.applying(f.transform))
        let dx = top.x - center.x, dy = top.y - center.y, len = max(1, hypot(dx, dy))
        pts.append(NSPoint(x: top.x + dx / len * 22, y: top.y + dy / len * 22))
        return pts
    }

    func hitFloatingHandle(_ v: NSPoint) -> Int? {
        let hs = floatingHandles()
        for (i, h) in hs.enumerated() where hypot(h.x - v.x, h.y - v.y) <= 6 {
            if i < 8, floating?.rotation != 0 { continue }
            return i
        }
        return nil
    }

    private func drawFloatingHandles(_ ctx: CGContext) {
        let hs = floatingHandles()
        guard hs.count == 9 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        let top = toView(CGPoint(x: 0, y: -(floating!.rect.height / 2)).applying(floating!.transform))
        ctx.move(to: top); ctx.addLine(to: hs[8]); ctx.strokePath()
        for (i, h) in hs.enumerated() {
            if i < 8, floating?.rotation != 0 { continue }
            let r = CGRect(x: h.x - 4, y: h.y - 4, width: 8, height: 8)
            if i == 8 { ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r) } else { ctx.fill(r); ctx.stroke(r) }
        }
        ctx.restoreGState()
    }

    // MARK: Canvas resize handles (right, bottom, corner)

    func canvasHandles() -> [NSPoint] {
        let ir = imageRectInView
        return [NSPoint(x: ir.maxX + 4, y: ir.midY), NSPoint(x: ir.midX, y: ir.maxY + 4), NSPoint(x: ir.maxX + 4, y: ir.maxY + 4)]
    }

    private func drawResizeHandles(_ ctx: CGContext, ir: CGRect) {
        ctx.saveGState()
        for h in canvasHandles() {
            let r = CGRect(x: h.x - 3.5, y: h.y - 3.5, width: 7, height: 7)
            ctx.setFillColor(NSColor.white.cgColor); ctx.fill(r)
            ctx.setStrokeColor(NSColor.secondaryLabelColor.cgColor); ctx.setLineWidth(1); ctx.stroke(r)
        }
        if let d = resizeDrag {
            let size = resizePreviewSize(d)
            let r = CGRect(x: ir.minX, y: ir.minY, width: size.width * zoom, height: size.height * zoom)
            ctx.setStrokeColor(NSColor.labelColor.cgColor)
            ctx.setLineDash(phase: 0, lengths: [3, 3]); ctx.stroke(r)
        }
        ctx.restoreGState()
    }

    private func resizePreviewSize(_ d: (handle: Int, start: CGPoint, current: CGPoint)) -> CGSize {
        var w = imageSize.width, h = imageSize.height
        let p = toImage(d.current)
        if d.handle == 0 || d.handle == 2 { w = max(1, p.x.rounded()) }
        if d.handle == 1 || d.handle == 2 { h = max(1, p.y.rounded()) }
        return CGSize(width: min(CGFloat(ImageCodec.maxDimension), w), height: min(CGFloat(ImageCodec.maxDimension), h))
    }

    // MARK: Marching ants

    private func selectionDidChange() {
        let has = selection != nil || floating != nil
        if has, antsTimer == nil {
            antsTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.antsPhase = (self.antsPhase + 1).truncatingRemainder(dividingBy: 8)
                if let p = self.selectionViewPath() { self.setNeedsDisplay(p.boundingBoxOfPath.insetBy(dx: -30, dy: -30)) }
            }
        } else if !has {
            antsTimer?.invalidate(); antsTimer = nil
        }
        needsDisplay = true
        if let f = floating { onSelection?(f.rect.size) } else if let s = selection { onSelection?(s.bounds.size) } else { onSelection?(nil) }
    }

    // MARK: Events

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(t); trackingArea = t
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }

    func updateCursor(at v: NSPoint) {
        if spaceDown || panning != nil { (panning != nil ? NSCursor.closedHand : NSCursor.openHand).set(); return }
        for (i, h) in canvasHandles().enumerated() where hypot(h.x - v.x, h.y - v.y) < 7 {
            (i == 0 ? NSCursor.resizeLeftRight : (i == 1 ? NSCursor.resizeUpDown : NSCursor.crosshair)).set(); return
        }
        activeTool.cursor.set()
    }

    private func pointer(_ event: NSEvent, secondary: Bool) -> PointerEvent {
        let v = convert(event.locationInWindow, from: nil)
        let m = event.modifierFlags
        let pressure: CGFloat = (event.subtype == .tabletPoint || event.type == .tabletPoint) ? CGFloat(event.pressure) : 1
        return PointerEvent(p: toImage(v), secondary: secondary || m.contains(.control), shift: m.contains(.shift),
                            option: m.contains(.option), command: m.contains(.command), pressure: pressure,
                            clickCount: event.type == .leftMouseDown || event.type == .rightMouseDown ? event.clickCount : 1)
    }

    override func mouseDown(with event: NSEvent) { press(event, secondary: false) }
    override func rightMouseDown(with event: NSEvent) { press(event, secondary: true) }
    override func mouseDragged(with event: NSEvent) { drag(event, secondary: false) }
    override func rightMouseDragged(with event: NSEvent) { drag(event, secondary: true) }
    override func mouseUp(with event: NSEvent) { release(event, secondary: false) }
    override func rightMouseUp(with event: NSEvent) { release(event, secondary: true) }
    override func otherMouseDown(with event: NSEvent) { beginPan(event) }
    override func otherMouseDragged(with event: NSEvent) { continuePan(event) }
    override func otherMouseUp(with event: NSEvent) { panning = nil }

    private func beginPan(_ event: NSEvent) {
        guard let clip = enclosingScrollView?.contentView else { return }
        panning = (event.locationInWindow, clip.bounds.origin)
        NSCursor.closedHand.set()
    }

    private func continuePan(_ event: NSEvent) {
        guard let p = panning, let scroll = enclosingScrollView else { return }
        let dx = event.locationInWindow.x - p.start.x, dy = event.locationInWindow.y - p.start.y
        scroll.contentView.scroll(to: NSPoint(x: p.origin.x - dx, y: p.origin.y + dy))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func press(_ event: NSEvent, secondary: Bool) {
        window?.makeFirstResponder(self)
        if spaceDown { beginPan(event); return }
        let v = convert(event.locationInWindow, from: nil)
        if !secondary, !activeTool.isBusy, floating == nil {
            for (i, h) in canvasHandles().enumerated() where hypot(h.x - v.x, h.y - v.y) < 7 {
                (tools[.text] as? TextTool)?.commit()
                resizeDrag = (i, v, v); return
            }
        }
        let pe = pointer(event, secondary: secondary)
        if !secondary, event.clickCount == 2, state.tool.isSelection, let tt = tools[.text] as? TextTool, tt.canReopen(at: pe.p) {
            activeTool.cancel()
            state.tool = .text
            tt.reopen()
            return
        }
        activeTool.mouseDown(pe)
    }

    private func drag(_ event: NSEvent, secondary: Bool) {
        if panning != nil { continuePan(event); return }
        let v = convert(event.locationInWindow, from: nil)
        if var d = resizeDrag {
            d.current = v; resizeDrag = d
            let s = resizePreviewSize(d)
            onStatus?("\(Int(s.width)) × \(Int(s.height)) px")
            needsDisplay = true
            return
        }
        autoscroll(with: event)
        let pe = pointer(event, secondary: secondary)
        reportCursor(pe.p)
        activeTool.mouseDragged(pe)
    }

    private func release(_ event: NSEvent, secondary: Bool) {
        if panning != nil { panning = nil; updateCursor(at: convert(event.locationInWindow, from: nil)); return }
        if let d = resizeDrag {
            resizeDrag = nil
            let s = resizePreviewSize(d)
            let (w, h) = (Int(s.width), Int(s.height))
            if w != canvas.width || h != canvas.height {
                doc.performGeometry(tr("Taille du canevas")) { Transforms.resizeCanvas($0, width: w, height: h, background: Prefs.defaultBackground) }
            }
            needsDisplay = true
            return
        }
        activeTool.mouseUp(pointer(event, secondary: secondary))
    }

    override func mouseMoved(with event: NSEvent) {
        let v = convert(event.locationInWindow, from: nil)
        let p = toImage(v)
        reportCursor(p)
        activeTool.mouseMoved(p)
        updateCursor(at: v)
    }

    override func mouseExited(with event: NSEvent) { lastCursorPixel = nil; onCursor?(nil) }

    private func reportCursor(_ p: CGPoint) {
        let px = (Int(floor(p.x)), Int(floor(p.y)))
        let inside = px.0 >= 0 && px.1 >= 0 && px.0 < canvas.width && px.1 < canvas.height
        if !inside { if lastCursorPixel != nil { lastCursorPixel = nil; onCursor?(nil) }; return }
        if lastCursorPixel?.0 != px.0 || lastCursorPixel?.1 != px.1 { lastCursorPixel = px; onCursor?(px) }
    }

    override func keyDown(with event: NSEvent) {
        if activeTool.keyDown(event) { return }
        let chars = event.charactersIgnoringModifiers ?? ""
        switch event.keyCode {
        case 49: // space
            if !spaceDown { spaceDown = true; NSCursor.openHand.set() }
            return
        case 53: // escape
            if resizeDrag != nil { resizeDrag = nil; needsDisplay = true; return }
            activeTool.cancel(); return
        case 36, 76: // return / enter
            activeTool.commit(); commitFloating(); return
        case 51, 117: // delete
            deleteSelection(); return
        case 123, 124, 125, 126: // arrows nudge floating selection
            if floating != nil || selection != nil {
                nudge(event.keyCode, by: event.modifierFlags.contains(.shift) ? 10 : 1); return
            }
        default: break
        }
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty, chars.count == 1 {
            let map = Prefs.toolShortcuts
            if let name = map.first(where: { $0.value.lowercased() == chars.lowercased() })?.key {
                selectTool(named: name); return
            }
            if chars == "x" { state.swapColors(); return }
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown = false; panning = nil; updateCursor(at: convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)) }
        else { super.keyUp(with: event) }
    }

    func selectTool(named name: String) {
        switch name {
        case "line": state.shape = .line; state.tool = .shape
        case "move": state.tool = .selectRect
        default: if let t = Tool(rawValue: name) { state.tool = t }
        }
    }

    // MARK: Tool switching

    func toolWillChange(from old: Tool) {
        tools[old]?.commit()
        if !old.isSelection { return }
    }

    /// Validates every pending operation (used before save, undo, tool change…).
    func commitAll() {
        tools.values.forEach { $0.commit() }
        commitFloating()
    }

    // MARK: Editability

    /// Returns the active layer if it can be modified, otherwise explains why.
    func editableLayer() -> RasterLayer? {
        let l = canvas.activeLayer
        if l.isLocked { onStatus?(tr("Le calque actif est verrouillé.")); NSSound.beep(); return nil }
        if !l.isVisible { onStatus?(tr("Le calque actif est masqué.")); NSSound.beep(); return nil }
        return l
    }

    // MARK: Floating selection management

    /// Lifts the current selection off the active layer into floating pixels.
    @discardableResult
    func liftSelection(duplicate: Bool = false) -> Bool {
        guard floating == nil, let sel = selection, let layer = editableLayer() else { return floating != nil }
        let transparent = state.transparentSelection ? state.secondary : nil
        guard let (img, r) = SelectionOps.extract(from: layer, region: sel, transparentColor: transparent) else { return false }
        doc.beginPixelEdit(layer)
        if !duplicate { SelectionOps.erase(layer, region: sel) }
        floatingLayerID = layer.id
        floatingSourceRect = r
        floatingActionName = duplicate ? tr("Dupliquer la sélection") : tr("Déplacer la sélection")
        floating = FloatingPixels(image: img, rect: r.cgRect)
        selection = nil
        return true
    }

    /// Places an external image as floating pixels (paste / drop).
    func placeFloating(_ image: CGImage, at origin: CGPoint? = nil, name: String) {
        commitAll()
        guard let layer = editableLayer() else { return }
        if image.width > canvas.width || image.height > canvas.height {
            let alert = NSAlert()
            alert.messageText = tr("L'image collée est plus grande que la zone de dessin.")
            alert.informativeText = tr("Voulez-vous agrandir la zone de dessin ?")
            alert.addButton(withTitle: tr("Agrandir")); alert.addButton(withTitle: tr("Ne pas agrandir"))
            if alert.runModal() == .alertFirstButtonReturn {
                let w = max(canvas.width, image.width), h = max(canvas.height, image.height)
                doc.performGeometry(tr("Taille du canevas")) { Transforms.resizeCanvas($0, width: w, height: h, background: Prefs.defaultBackground) }
                relayout()
            }
        }
        var o = origin ?? .zero
        if origin == nil, let clip = enclosingScrollView?.contentView {
            let vis = toImage(clip.bounds.origin)
            o = CGPoint(x: max(0, floor(vis.x)), y: max(0, floor(vis.y)))
        }
        doc.beginPixelEdit(canvas.activeLayer)
        _ = layer
        floatingLayerID = canvas.activeLayer.id
        floatingSourceRect = nil
        floatingActionName = name
        selection = nil
        state.tool = .selectRect
        floating = FloatingPixels(image: image, rect: CGRect(x: o.x, y: o.y, width: CGFloat(image.width), height: CGFloat(image.height)))
    }

    func commitFloating() {
        guard let f = floating, let id = floatingLayerID, let layer = canvas.layer(id: id) else { floating = nil; return }
        layer.draw { f.draw(in: $0) }
        var dirty = PixelRect(f.outerBounds.insetBy(dx: -1, dy: -1))
        if let s = floatingSourceRect { dirty = dirty.union(s) }
        floating = nil; floatingLayerID = nil; floatingSourceRect = nil
        doc.endPixelEdit(floatingActionName, dirty: dirty)
        needsDisplay = true
    }

    /// Drops every in-progress operation without touching pixels (used after a revert).
    func resetTransientState() {
        tools.values.forEach { $0.cancel() }
        floating = nil; floatingLayerID = nil; floatingSourceRect = nil
        strokeLayer = nil; strokeTargetLayer = nil
        selection = nil
        needsDisplay = true
    }

    func tearDown() {
        antsTimer?.invalidate(); antsTimer = nil
    }

    func cancelFloating() {
        guard floating != nil else { return }
        floating = nil; floatingLayerID = nil; floatingSourceRect = nil
        doc.cancelPixelEdit()
    }

    func deleteSelection() {
        if floating != nil {
            let dirty = floatingSourceRect
            floating = nil; floatingLayerID = nil; floatingSourceRect = nil
            doc.endPixelEdit(tr("Supprimer la sélection"), dirty: dirty)
            return
        }
        guard let sel = selection, let layer = editableLayer() else { NSSound.beep(); return }
        doc.beginPixelEdit(layer)
        SelectionOps.erase(layer, region: sel)
        doc.endPixelEdit(tr("Supprimer la sélection"), dirty: sel.pixelBounds(clippedTo: layer.bounds))
        selection = nil
    }

    private func nudge(_ key: UInt16, by d: CGFloat) {
        if floating == nil { guard liftSelection() else { return } }
        guard var f = floating else { return }
        switch key {
        case 123: f.rect.origin.x -= d
        case 124: f.rect.origin.x += d
        case 125: f.rect.origin.y += d
        default: f.rect.origin.y -= d
        }
        floating = f
    }

    func selectAll() {
        commitAll()
        state.tool = .selectRect
        selection = SelectionRegion(rect: canvas.bounds.cgRect)
    }

    func deselect() {
        commitFloating()
        selection = nil
    }

    func invertSelection() {
        commitFloating()
        selection = (selection ?? SelectionRegion(rect: .zero)).inverted(canvas: canvas.bounds)
    }

    // MARK: Drag & drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        let pasteIn = NSEvent.modifierFlags.contains(.option)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            if pasteIn, let first = urls.first, let loaded = try? ImageCodec.load(url: first) {
                placeFloating(loaded.image, at: toImage(convert(sender.draggingLocation, from: nil)), name: tr("Coller"))
            } else {
                for u in urls { NSDocumentController.shared.openDocument(withContentsOf: u, display: true) { _, _, err in
                    if let err { NSApp.presentError(err) } } }
            }
            return true
        }
        if let img = Clipboard.image(from: pb) {
            placeFloating(img, at: toImage(convert(sender.draggingLocation, from: nil)), name: tr("Coller"))
            return true
        }
        return false
    }
}
