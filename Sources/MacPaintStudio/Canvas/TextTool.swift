import AppKit
import PaintCore

/// Text box editor placed over the canvas. Text stays editable (content, font, size,
/// alignment, position, box size) until validated, then is rasterised into the active layer.
final class TextTool: CanvasTool {
    unowned let view: CanvasView
    private var box: TextBoxView?
    /// Box in image coordinates.
    private var imageRect: CGRect = .zero
    private var observer: UUID?

    /// Last validated text: it can be reopened (moved / edited again) as long as its undo step is
    /// still the latest one, by clicking it with the text tool or double-clicking it with any tool.
    private struct Placed {
        let text: String, style: TextOptions, color: RGBAColor, background: RGBAColor
        let rect: CGRect, layer: UUID, undoDepth: Int
    }
    private var placed: Placed?

    /// True when `p` is on the last validated text and it can still be reopened.
    func canReopen(at p: CGPoint) -> Bool {
        guard let t = placed, t.rect.insetBy(dx: -4, dy: -4).contains(p),
              view.doc.history.undoStack.count == t.undoDepth, view.doc.history.undoName == tr("Texte"),
              view.canvas.activeLayer.id == t.layer else { return false }
        return true
    }

    /// Removes the rasterised text (undo) and puts it back in an editable box at the same place.
    func reopen() {
        guard let t = placed else { return }
        placed = nil
        view.doc.undo()
        let st = view.state
        st.text = t.style; st.primary = t.color; st.secondary = t.background
        imageRect = t.rect
        openBox(text: t.text)
        view.onStatus?(tr("Texte rouvert : glissez le cadre pour le déplacer, Échap pour valider."))
    }

    init(view: CanvasView) {
        self.view = view
        observer = view.state.observe { [weak self] in self?.applyStyle() }
    }

    var isBusy: Bool { box != nil }
    var cursor: NSCursor { .iBeam }

    func mouseDown(_ e: PointerEvent) {
        if let b = box {
            if imageRect.contains(e.p) { view.window?.makeFirstResponder(b.textView); return }
            commit()
            return
        }
        if canReopen(at: e.p) { reopen(); return }
        guard view.editableLayer() != nil else { return }
        let s = view.state.text
        let w = max(120, s.fontSize * 10), h = max(s.fontSize * 1.6, 30)
        imageRect = CGRect(x: floor(e.p.x), y: floor(e.p.y), width: min(w, CGFloat(view.canvas.width) - floor(e.p.x)).clamped(min: 40), height: h)
        openBox(text: "")
    }

    private func openBox(text: String) {
        let b = TextBoxView(frame: .zero)
        b.onMove = { [weak self] dx, dy in self?.moveBy(dx, dy) }
        b.onResize = { [weak self] dx, dy in self?.resizeBy(dx, dy) }
        b.textView.onCommit = { [weak self] in self?.commit() }
        b.textView.onCancel = { [weak self] in self?.cancel() }
        view.addSubview(b)
        box = b
        if !text.isEmpty { b.textView.string = text }
        applyStyle()
        layoutEditor()
        view.window?.makeFirstResponder(b.textView)
    }

    func mouseDragged(_ e: PointerEvent) {}
    func mouseUp(_ e: PointerEvent) {}

    func layoutEditor() {
        guard let b = box else { return }
        b.frame = view.viewRect(for: imageRect).insetBy(dx: 4, dy: 4).insetBy(dx: -TextBoxView.border, dy: -TextBoxView.border)
        applyStyle()
    }

    private func moveBy(_ dx: CGFloat, _ dy: CGFloat) {
        imageRect = imageRect.offsetBy(dx: dx / view.zoom, dy: dy / view.zoom)
        layoutEditor()
    }

    private func resizeBy(_ dx: CGFloat, _ dy: CGFloat) {
        imageRect.size.width = max(20, imageRect.width + dx / view.zoom)
        imageRect.size.height = max(12, imageRect.height + dy / view.zoom)
        layoutEditor()
    }

    private func applyStyle() {
        guard let b = box else { return }
        let st = view.state
        let attrs = st.text.attributes(color: st.primary.nsColor, scale: view.zoom)
        b.textView.typingAttributes = attrs
        if let storage = b.textView.textStorage, storage.length > 0 {
            storage.setAttributes(attrs, range: NSRange(location: 0, length: storage.length))
        }
        b.textView.backgroundColor = st.text.opaqueBackground ? st.secondary.nsColor : .clear
        b.textView.drawsBackground = st.text.opaqueBackground
        b.textView.insertionPointColor = st.primary.nsColor
        // Grow the box to fit the text.
        if let lm = b.textView.layoutManager, let tc = b.textView.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc).height / view.zoom + 4
            if used > imageRect.height {
                imageRect.size.height = used
                b.frame = view.viewRect(for: imageRect).insetBy(dx: 4, dy: 4).insetBy(dx: -TextBoxView.border, dy: -TextBoxView.border)
            }
        }
    }

    func commit() {
        guard let b = box else { return }
        let text = b.textView.string
        box = nil
        b.removeFromSuperview()
        view.window?.makeFirstResponder(view)
        guard !text.isEmpty, let layer = view.editableLayer() else { return }
        let st = view.state
        let str = NSAttributedString(string: text, attributes: st.text.attributes(color: st.primary.nsColor))
        view.doc.beginPixelEdit(layer)
        layer.draw { ctx in
            ctx.clip(to: imageRect.insetBy(dx: -2, dy: -2))
            if st.text.opaqueBackground {
                ctx.setFillColor(st.secondary.cgColor(in: .sRGB)); ctx.fill(imageRect)
            }
            let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            // Same text container inset as the editor so the result matches what was typed.
            str.draw(with: imageRect.insetBy(dx: TextBoxView.padding, dy: 0), options: [.usesLineFragmentOrigin, .usesFontLeading])
            NSGraphicsContext.restoreGraphicsState()
        }
        let depth = view.doc.history.undoStack.count
        view.doc.endPixelEdit(tr("Texte"), dirty: PixelRect(imageRect.insetBy(dx: -4, dy: -4)))
        if view.doc.history.undoStack.count == depth + 1 {
            placed = Placed(text: text, style: st.text, color: st.primary, background: st.secondary,
                            rect: imageRect, layer: layer.id, undoDepth: depth + 1)
            view.onStatus?(tr("Texte validé. Cliquez dessus avec l'outil Texte pour le déplacer ou le modifier."))
        }
        st.noteUsed(st.primary)
    }

    func cancel() {
        box?.removeFromSuperview(); box = nil
        view.window?.makeFirstResponder(view)
    }
}

private extension CGFloat {
    func clamped(min m: CGFloat) -> CGFloat { Swift.max(m, self) }
}

/// Bordered container with a move strip (border) and a resize grip (bottom-right).
final class TextBoxView: NSView {
    static let border: CGFloat = 6
    static let padding: CGFloat = 2
    let textView = CommitTextView(frame: .zero)
    var onMove: ((CGFloat, CGFloat) -> Void)?
    var onResize: ((CGFloat, CGFloat) -> Void)?
    private var last: NSPoint?
    private var resizing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = TextBoxView.padding
        textView.drawsBackground = false
        textView.autoresizingMask = [.width, .height]
        addSubview(textView)
        setAccessibilityLabel(tr("Zone de texte"))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        textView.frame = bounds.insetBy(dx: TextBoxView.border, dy: TextBoxView.border)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: TextBoxView.border / 2, dy: TextBoxView.border / 2)
        let p = NSBezierPath(rect: r)
        p.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke(); p.stroke()
        NSColor.controlAccentColor.setFill()
        NSRect(x: bounds.maxX - 8, y: bounds.maxY - 8, width: 8, height: 8).fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
        addCursorRect(NSRect(x: bounds.maxX - 10, y: bounds.maxY - 10, width: 10, height: 10), cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        resizing = p.x > bounds.maxX - 10 && p.y > bounds.maxY - 10
        last = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let l = last else { return }
        let dx = event.locationInWindow.x - l.x, dy = -(event.locationInWindow.y - l.y)
        last = event.locationInWindow
        if resizing { onResize?(dx, dy) } else { onMove?(dx, dy) }
    }
}

final class CommitTextView: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCommit?(); return }                                         // Esc validates (keeps text)
        if event.keyCode == 36, event.modifierFlags.contains(.command) { onCommit?(); return }  // Cmd+Return
        super.keyDown(with: event)
    }
}
