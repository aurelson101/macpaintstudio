import AppKit
import PaintCore
import UniformTypeIdentifiers

/// One editor window: quick-access bar, ribbon (Paint mode) or tool palette (macOS mode),
/// options bar, canvas with rulers, layers panel, status bar.
final class DocumentWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation, NSToolbarDelegate {
    let paintDocument: PaintDocument
    let state = ToolState()
    private(set) var canvasView: CanvasView!
    private var scrollView: NSScrollView!
    private var layersPanel: LayersPanel!
    private var statusBar: StatusBar!
    private var ribbon: RibbonView!
    private var quickBar: NSView!
    private var optionsBar: OptionsBar!
    private var toolPalette: NSView!
    private var split: NSSplitView!
    private var hRuler: PixelRulerView!, vRuler: PixelRulerView!
    private var rulerCorner: NSView!
    private var smartTask: Task<Void, Never>?
    private var lastTool: Tool = .pencil
    private var thumbsTimer: Timer?

    init(document: PaintDocument) {
        paintDocument = document
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 760, height: 520)
        window.tabbingIdentifier = AppIdentity.bundleIdentifier
        window.tabbingMode = .preferred
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        super.init(window: window)
        window.delegate = self
        shouldCascadeWindows = true
        buildUI()
        window.setFrameAutosaveName("MPSDocumentWindow")
        if window.frame.width < 800 { window.center() }
        observeState()
        document.onCanvasChange.append { [weak self] r in self?.canvasChanged(r) }
        NotificationCenter.default.addObserver(self, selector: #selector(prefsChanged), name: .preferencesChanged, object: nil)
        DispatchQueue.main.async { [weak self] in self?.initialZoom() }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func buildUI() {
        guard let window else { return }
        canvasView = CanvasView(document: paintDocument, state: state)
        scrollView = NSScrollView()
        scrollView.documentView = canvasView
        scrollView.hasHorizontalScroller = true; scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = false
        scrollView.backgroundColor = .underPageBackgroundColor
        scrollView.allowsMagnification = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(clipResized), name: NSView.frameDidChangeNotification, object: scrollView.contentView)

        hRuler = PixelRulerView(horizontal: true); vRuler = PixelRulerView(horizontal: false)
        hRuler.canvasView = canvasView; vRuler.canvasView = canvasView
        rulerCorner = NSView(); rulerCorner.translatesAutoresizingMaskIntoConstraints = false
        let canvasArea = NSView()
        [hRuler, vRuler, rulerCorner, scrollView].forEach { $0!.translatesAutoresizingMaskIntoConstraints = false; canvasArea.addSubview($0!) }
        let t = PixelRulerView.thickness
        rulerTop = scrollView.topAnchor.constraint(equalTo: canvasArea.topAnchor, constant: t)
        rulerLeft = scrollView.leadingAnchor.constraint(equalTo: canvasArea.leadingAnchor, constant: t)
        NSLayoutConstraint.activate([
            rulerCorner.topAnchor.constraint(equalTo: canvasArea.topAnchor), rulerCorner.leadingAnchor.constraint(equalTo: canvasArea.leadingAnchor),
            rulerCorner.widthAnchor.constraint(equalToConstant: t), rulerCorner.heightAnchor.constraint(equalToConstant: t),
            hRuler.topAnchor.constraint(equalTo: canvasArea.topAnchor), hRuler.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            hRuler.trailingAnchor.constraint(equalTo: canvasArea.trailingAnchor),
            vRuler.leadingAnchor.constraint(equalTo: canvasArea.leadingAnchor), vRuler.topAnchor.constraint(equalTo: scrollView.topAnchor),
            vRuler.bottomAnchor.constraint(equalTo: canvasArea.bottomAnchor),
            rulerTop, rulerLeft,
            scrollView.trailingAnchor.constraint(equalTo: canvasArea.trailingAnchor), scrollView.bottomAnchor.constraint(equalTo: canvasArea.bottomAnchor),
        ])

        layersPanel = LayersPanel(doc: paintDocument, controller: self)
        split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(canvasArea)
        split.addArrangedSubview(layersPanel)
        split.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 1)

        statusBar = StatusBar()
        statusBar.onZoomIn = { [weak self] in self?.canvasView.zoomIn() }
        statusBar.onZoomOut = { [weak self] in self?.canvasView.zoomOut() }
        statusBar.onZoomSlider = { [weak self] z in self?.canvasView.setZoom(z) }
        statusBar.onZoomMenu = { [weak self] v in self?.showZoomMenu(from: v) }
        statusBar.onCancelOperation = { [weak self] in self?.smartTask?.cancel() }

        quickBar = buildQuickAccessBar()
        ribbon = RibbonView(state: state, controller: self)
        optionsBar = OptionsBar(state: state, controller: self)
        toolPalette = buildToolPalette()

        let middle = NSStackView(views: [toolPalette, split])
        middle.orientation = .horizontal; middle.spacing = 0; middle.alignment = .top
        middle.distribution = .fill
        toolPalette.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true
        split.heightAnchor.constraint(equalTo: middle.heightAnchor).isActive = true

        let sep1 = NSBox(); sep1.boxType = .separator
        let sep2 = NSBox(); sep2.boxType = .separator
        let main = NSStackView(views: [quickBar, ribbon, sep1, optionsBar, sep2, middle, statusBar])
        main.orientation = .vertical; main.spacing = 0; main.alignment = .leading
        main.setHuggingPriority(.defaultLow, for: .vertical)
        for v in main.arrangedSubviews { v.widthAnchor.constraint(equalTo: main.widthAnchor).isActive = true }
        ribbon.heightAnchor.constraint(equalToConstant: 98).isActive = true
        middle.setContentHuggingPriority(.defaultLow, for: .vertical)
        let container = NSView()
        main.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(main)
        NSLayoutConstraint.activate([main.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                                     main.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                                     main.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
                                     main.bottomAnchor.constraint(equalTo: container.bottomAnchor)])
        let rootVC = NSViewController()
        rootVC.view = container
        window.contentViewController = rootVC
        window.setContentSize(NSSize(width: 1280, height: 820))

        let toolbar = NSToolbar(identifier: "MPSToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar

        canvasView.onCursor = { [weak self] p in
            self?.statusBar.setCursor(p)
            self?.hRuler.cursorImagePos = p.map { CGFloat($0.0) }
            self?.vRuler.cursorImagePos = p.map { CGFloat($0.1) }
        }
        canvasView.onZoom = { [weak self] z in self?.statusBar.setZoom(z); self?.hRuler.needsDisplay = true; self?.vRuler.needsDisplay = true }
        canvasView.onSelection = { [weak self] s in self?.statusBar.setSelection(s) }
        canvasView.onStatus = { [weak self] m in self?.statusBar.setMessage(m) }
        applyInterfaceMode()
        updateStatus()
        layersPanel.reload()
    }

    private var rulerTop: NSLayoutConstraint!
    private var rulerLeft: NSLayoutConstraint!

    private func buildQuickAccessBar() -> NSView {
        let items: [(String, String, () -> Void)] = [
            ("doc.badge.plus", tr("Nouveau"), { NSDocumentController.shared.newDocument(nil) }),
            ("folder", tr("Ouvrir"), { NSDocumentController.shared.openDocument(nil) }),
            ("square.and.arrow.down", tr("Enregistrer"), { [weak self] in self?.paintDocument.save(nil) }),
            ("square.and.arrow.down.on.square", tr("Enregistrer sous"), { [weak self] in self?.paintDocument.saveAs(nil) }),
            ("arrow.uturn.backward", trc("Annuler", "undo"), { [weak self] in self?.undo(nil) }),
            ("arrow.uturn.forward", tr("Rétablir"), { [weak self] in self?.redo(nil) }),
            ("printer", tr("Imprimer"), { [weak self] in self?.paintDocument.printDocument(nil) }),
            ("gearshape", tr("Paramètres"), { (NSApp.delegate as? AppDelegate)?.showPreferences(nil) }),
        ]
        let buttons = items.map { ActionButton(symbolName: $0.0, title: $0.1, handler: $0.2) }
        let s = hstack(buttons, spacing: 2)
        s.edgeInsets = NSEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)
        s.setAccessibilityLabel(tr("Barre d'accès rapide"))
        return s
    }

    /// Vertical tool palette used in macOS mode.
    private func buildToolPalette() -> NSView {
        var views: [NSView] = []
        for t in Tool.allCases {
            let b = ActionButton(symbolName: t.symbol, title: t.title) { [weak self] in self?.state.tool = t }
            paletteButtons[t] = b
            views.append(b)
        }
        let c1 = SwatchView(side: 26), c2 = SwatchView(side: 26)
        paletteColorWells = (c1, c2)
        c1.onPick = { [weak self] _, _ in self?.showColorEditor(nil) }
        c2.onPick = { [weak self] _, _ in self?.showColorEditor(nil) }
        views += [NSBox.separator(), c1, c2,
                  ActionButton(symbolName: "arrow.left.arrow.right", title: tr("Échanger les couleurs (X)")) { [weak self] in self?.state.swapColors() }]
        let s = vstack(views, spacing: 4, alignment: .centerX)
        s.edgeInsets = NSEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        s.widthAnchor.constraint(equalToConstant: 40).isActive = true
        return s
    }
    private var paletteButtons: [Tool: ActionButton] = [:]
    private var paletteColorWells: (SwatchView, SwatchView)?

    func applyInterfaceMode() {
        let mac = Prefs.interfaceMode == .mac
        ribbon.isHidden = mac
        quickBar.isHidden = mac
        toolPalette.isHidden = !mac
        window?.toolbar?.isVisible = mac
        window?.titleVisibility = .visible
        statusBar.isHidden = !Prefs.showStatusBar
        let showRulers = Prefs.showRulers
        hRuler.isHidden = !showRulers; vRuler.isHidden = !showRulers; rulerCorner.isHidden = !showRulers
        rulerTop.constant = showRulers ? PixelRulerView.thickness : 0
        rulerLeft.constant = showRulers ? PixelRulerView.thickness : 0
    }

    private func initialZoom() {
        window?.contentView?.layoutSubtreeIfNeeded()
        if !layersPanel.isHidden, layersPanel.frame.width < 200 {
            split.setPosition(split.bounds.width - 250, ofDividerAt: 0)
        }
        canvasView.relayout()
        let z = Prefs.initialZoom
        if z <= 0 { canvasView.zoomToFit() } else { canvasView.setZoom(z) }
        window?.makeFirstResponder(canvasView)
    }

    // MARK: State observation

    private func observeState() {
        state.observe { [weak self] in
            guard let self else { return }
            if self.state.tool != self.lastTool {
                self.canvasView.toolWillChange(from: self.lastTool)
                if !self.state.tool.isSelection, self.lastTool.isSelection { self.canvasView.commitFloating() }
                self.lastTool = self.state.tool
            }
            for (t, b) in self.paletteButtons { b.isToolSelected = t == self.state.tool }
            self.paletteColorWells?.0.color = self.state.primary
            self.paletteColorWells?.1.color = self.state.secondary
            self.canvasView.needsDisplay = true
            self.window?.invalidateCursorRects(for: self.canvasView)
        }
    }

    private func canvasChanged(_ r: PixelRect?) {
        if let r, r.isEmpty { canvasView.needsDisplay = true; updateStatus(); return }   // preview / save only
        if r == nil {
            canvasView.relayout()
            layersPanel.reload()
        } else {
            canvasView.invalidate(image: r!.cgRect)
            scheduleThumbnails()
        }
        updateStatus()
        hRuler.needsDisplay = true; vRuler.needsDisplay = true
    }

    private func scheduleThumbnails() {
        thumbsTimer?.invalidate()
        thumbsTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.layersPanel.reload(thumbnailsFor: [self.paintDocument.canvas.activeLayer.id])
        }
    }

    private func updateStatus() {
        let c = paintDocument.canvas
        statusBar.setImageSize(c.width, c.height)
        statusBar.setFileSize(paintDocument.fileByteCount)
        statusBar.setZoom(canvasView.zoom)
        window?.isDocumentEdited = paintDocument.isDocumentEdited
    }

    @objc private func clipChanged() { hRuler.needsDisplay = true; vRuler.needsDisplay = true }
    @objc private func clipResized() { canvasView.relayout(); clipChanged() }

    @objc private func prefsChanged() {
        applyInterfaceMode()
        canvasView.preferencesChanged()
        hRuler.needsDisplay = true; vRuler.needsDisplay = true
    }

    func layerSelectionChanged() { canvasView.needsDisplay = true }

    /// Called after the document content was replaced (revert): forget transient editing state.
    func documentReloaded() {
        canvasView.resetTransientState()
        layersPanel.reload()
        canvasView.relayout()
    }

    /// Validates any pending text, shape or floating selection.
    func commitPending() { canvasView.commitAll() }

    private func showZoomMenu(from v: NSView) {
        let m = NSMenu()
        for z in CanvasView.zoomLevels {
            m.addItem(ClosureMenuItem(title: "\(Int((z * 100).rounded())) %") { [weak self] in self?.canvasView.setZoom(z) })
        }
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: tr("Ajuster à la fenêtre")) { [weak self] in self?.canvasView.zoomToFit() })
        m.addItem(ClosureMenuItem(title: tr("Zoom personnalisé…")) { [weak self] in self?.askCustomZoom() })
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: v.bounds.height), in: v)
    }

    private func askCustomZoom() {
        let a = NSAlert()
        a.messageText = tr("Zoom personnalisé")
        a.informativeText = tr("Entre 12,5 % et 3 200 %")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        f.stringValue = "\(Int(canvasView.zoom * 100))"
        a.accessoryView = f
        a.addButton(withTitle: tr("OK")); a.addButton(withTitle: tr("Annuler"))
        guard let w = window else { return }
        a.beginSheetModal(for: w) { [weak self] r in
            guard r == .alertFirstButtonReturn, let v = Double(f.stringValue.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) else { return }
            guard v.isFinite, v > 0 else { NSSound.beep(); return }
            self?.canvasView.setZoom(CGFloat(v / 100))
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        smartTask?.cancel()
        thumbsTimer?.invalidate()
        canvasView.tearDown()
    }

    // MARK: Toolbar (macOS mode)

    private static let toolbarItems: [(String, String, String)] = [
        ("new", "doc.badge.plus", "Nouveau"), ("open", "folder", "Ouvrir"), ("save", "square.and.arrow.down", "Enregistrer"),
        ("undo", "arrow.uturn.backward", "Annuler"), ("redo", "arrow.uturn.forward", "Rétablir"),
        ("cut", "scissors", "Couper"), ("copy", "doc.on.doc", "Copier"), ("paste", "doc.on.clipboard", "Coller"),
        ("crop", "crop", "Rogner"), ("resize", "arrow.up.left.and.arrow.down.right", "Redimensionner et incliner"),
        ("rotate", "rotate.right", "Rotation à droite de 90°"), ("layers", "square.3.layers.3d", "Calques"),
        ("zoomIn", "plus.magnifyingglass", "Zoom avant"), ("zoomOut", "minus.magnifyingglass", "Zoom arrière"),
        ("print", "printer", "Imprimer"), ("settings", "gearshape", "Paramètres"),
    ]

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        DocumentWindowController.toolbarItems.map { .init($0.0) } + [.flexibleSpace, .space]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        ["new", "open", "save", "undo", "redo"].map { .init($0) } + [.flexibleSpace] + ["cut", "copy", "paste", "crop", "resize", "rotate"].map { .init($0) }
            + [.flexibleSpace] + ["zoomOut", "zoomIn", "layers", "print"].map { .init($0) }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let def = DocumentWindowController.toolbarItems.first(where: { $0.0 == id.rawValue }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = tr(def.2); item.toolTip = tr(def.2)
        item.image = symbol(def.1, size: 15, label: tr(def.2))
        item.target = self
        item.action = #selector(toolbarAction(_:))
        return item
    }

    @objc private func toolbarAction(_ sender: NSToolbarItem) {
        switch sender.itemIdentifier.rawValue {
        case "new": NSDocumentController.shared.newDocument(nil)
        case "open": NSDocumentController.shared.openDocument(nil)
        case "save": paintDocument.save(nil)
        case "undo": undo(nil)
        case "redo": redo(nil)
        case "cut": cut(nil)
        case "copy": copy(nil)
        case "paste": paste(nil)
        case "crop": cropToSelection(nil)
        case "resize": showResizeDialog(nil)
        case "rotate": rotate90(nil)
        case "layers": toggleLayersPanel(nil)
        case "zoomIn": zoomIn(nil)
        case "zoomOut": zoomOut(nil)
        case "print": paintDocument.printDocument(nil)
        case "settings": (NSApp.delegate as? AppDelegate)?.showPreferences(nil)
        default: break
        }
    }

    // MARK: Menu validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasSel = canvasView.selection != nil || canvasView.floating != nil
        switch item.action {
        case #selector(undo(_:)):
            item.title = paintDocument.history.undoName.map { "\(trc("Annuler", "undo")) \($0)" } ?? trc("Annuler", "undo")
            return paintDocument.history.canUndo || canvasView.floating != nil || canvasView.activeTool.isBusy
        case #selector(redo(_:)):
            item.title = paintDocument.history.redoName.map { "\(tr("Rétablir")) \($0)" } ?? tr("Rétablir")
            return paintDocument.history.canRedo
        case #selector(cut(_:)), #selector(delete(_:)), #selector(cropToSelection(_:)), #selector(deselect(_:)):
            return hasSel
        case #selector(paste(_:)): return Clipboard.hasImage
        case #selector(mergeDown(_:)): return paintDocument.canvas.activeLayerIndex > 0
        case #selector(deleteLayer(_:)), #selector(mergeVisible(_:)), #selector(flattenImage(_:)): return paintDocument.canvas.layers.count > 1
        case #selector(moveLayerUp(_:)): return paintDocument.canvas.activeLayerIndex < paintDocument.canvas.layers.count - 1
        case #selector(moveLayerDown(_:)): return paintDocument.canvas.activeLayerIndex > 0
        case #selector(toggleTransparentSelection(_:)): item.state = state.transparentSelection ? .on : .off; return true
        case #selector(togglePixelGrid(_:)): item.state = Prefs.showGrid ? .on : .off; return true
        case #selector(toggleRulers(_:)): item.state = Prefs.showRulers ? .on : .off; return true
        case #selector(toggleStatusBar(_:)): item.state = Prefs.showStatusBar ? .on : .off; return true
        case #selector(togglePixelPerfect(_:)): item.state = Prefs.pixelPerfect ? .on : .off; return true
        case #selector(toggleLayersPanel(_:)): item.state = layersPanel.isHidden ? .off : .on; return true
        case #selector(setPaintMode(_:)): item.state = Prefs.interfaceMode == .paint ? .on : .off; return true
        case #selector(setMacMode(_:)): item.state = Prefs.interfaceMode == .mac ? .on : .off; return true
        case #selector(chooseTool(_:)): item.state = item.representedObject as? String == state.tool.rawValue ? .on : .off; return true
        case #selector(aiDescribe(_:)), #selector(aiDrawSVG(_:)), #selector(aiGenerateImage(_:)), #selector(generativeFill(_:)), #selector(smartErase(_:)):
            return Prefs.aiEnabled && smartTask == nil
        case #selector(cancelAI(_:)): return smartTask != nil
        case #selector(smartRemoveBackground(_:)), #selector(smartSelectSubject(_:)), #selector(smartExtractSubject(_:)):
            return SmartFeatures.subjectMaskAvailable && Prefs.aiEnabled && smartTask == nil
        default: return true
        }
    }

    // MARK: Edit actions

    @objc func undo(_ sender: Any?) {
        if canvasView.floating != nil { canvasView.cancelFloating(); return }
        if canvasView.activeTool.isBusy { canvasView.activeTool.cancel(); return }
        paintDocument.undo()
    }

    @objc func redo(_ sender: Any?) {
        commitPending()
        paintDocument.redo()
    }

    /// Image to copy: floating pixels, the selection on the active layer, or the whole visible image.
    private func imageForCopy() -> CGImage? {
        if let f = canvasView.floating { return f.image }
        if let sel = canvasView.selection {
            return SelectionOps.extract(from: paintDocument.canvas.activeLayer, region: sel)?.0
        }
        return paintDocument.canvas.compositeImage()
    }

    @objc func copy(_ sender: Any?) {
        (canvasView.tools[.text] as? TextTool)?.commit()
        guard let img = imageForCopy() else { NSSound.beep(); return }
        Clipboard.write(img, dpi: paintDocument.canvas.dpi)
    }

    @objc func cut(_ sender: Any?) {
        guard canvasView.selection != nil || canvasView.floating != nil, let img = imageForCopy() else { NSSound.beep(); return }
        Clipboard.write(img, dpi: paintDocument.canvas.dpi)
        canvasView.deleteSelection()
    }

    @objc func paste(_ sender: Any?) {
        guard let img = Clipboard.image() else { NSSound.beep(); return }
        canvasView.placeFloating(img, name: tr("Coller"))
    }

    @objc func pasteFromFile(_ sender: Any?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = ImageCodec.readableTypes + [.svg]
        guard let w = window else { return }
        p.beginSheetModal(for: w) { [weak self] r in
            guard r == .OK, let u = p.url else { return }
            do {
                let img: CGImage?
                if UTType(filenameExtension: u.pathExtension)?.conforms(to: .svg) == true {
                    img = try PaintDocument.canvas(fromSVG: try Data(contentsOf: u)).compositeImage()
                } else { img = try ImageCodec.load(url: u).image }
                if let img { self?.canvasView.placeFloating(img, name: tr("Coller depuis")) }
            } catch { self?.presentError(error) }
        }
    }

    /// Picks a color anywhere on screen (macOS color sampler).
    @objc func sampleScreenColor(_ sender: Any?) {
        NSColorSampler().show { [weak self] color in
            guard let self, let color else { return }
            self.state.primary = RGBAColor(color)
            self.statusBar.setMessage("\(tr("Couleur")) \(self.state.primary.hexString())")
        }
    }

    /// Exports every layer as one frame of an animated GIF.
    @objc func exportAnimatedGIF(_ sender: Any?) {
        commitPending()
        guard let w = window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = (paintDocument.displayName as NSString).deletingPathExtension + ".gif"
        let delay = NSTextField(string: "100"); delay.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let loop = NSButton(checkboxWithTitle: tr("Lecture en boucle"), target: nil, action: nil); loop.state = .on
        let acc = hstack([NSTextField(labelWithString: tr("Durée par image (ms)")), delay, loop], spacing: 8)
        acc.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = acc
        panel.message = trf("Chaque calque devient une image de l'animation (%d images, du bas vers le haut).", paintDocument.canvas.layers.count)
        panel.beginSheetModal(for: w) { [weak self] r in
            guard let self, r == .OK, let url = panel.url else { return }
            do {
                let raw = Double(delay.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 100
                let ms = raw.isFinite ? min(60_000, max(20, raw)) : 100
                let data = try Animation.encodeGIF(self.paintDocument.canvas, delay: ms / 1000, loopCount: loop.state == .on ? 0 : 1)
                try data.write(to: url, options: .atomic)
                self.statusBar.setMessage(trf("Exporté : %@", url.lastPathComponent))
            } catch { self.presentError(error) }
        }
    }

    @objc func delete(_ sender: Any?) { canvasView.deleteSelection() }
    @objc override func selectAll(_ sender: Any?) { canvasView.selectAll() }
    @objc func deselect(_ sender: Any?) { canvasView.deselect() }
    @objc func invertSelection(_ sender: Any?) { state.tool = .selectRect; canvasView.invertSelection() }
    @objc func toggleTransparentSelection(_ sender: Any?) { state.transparentSelection.toggle() }

    // MARK: Image actions

    /// Refuses (with an explanation) a canvas size beyond the memory limits instead of crashing
    /// on a multi-gigabyte allocation.
    func checkFits(_ w: Int, _ h: Int) -> Bool {
        if ImageCodec.fits(w, h) { return true }
        presentError(ImageCodec.CodecError.tooLarge(w, h))
        return false
    }

    /// Waits until the user is not in the middle of a drag (stroke, move…) and validates pending
    /// text / shapes / floating pixels, so an asynchronous result never interleaves with an edit.
    func waitUntilIdle() async throws {
        while NSEvent.pressedMouseButtons != 0 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try Task.checkCancellation()
        commitPending()
    }

    @objc func cropToSelection(_ sender: Any?) {
        let rect: PixelRect
        if let f = canvasView.floating {
            canvasView.commitFloating()
            rect = PixelRect(f.outerBounds)
        } else if let s = canvasView.selection {
            rect = s.pixelBounds(clippedTo: paintDocument.canvas.bounds)
        } else { NSSound.beep(); return }
        canvasView.selection = nil
        paintDocument.performGeometry(tr("Rogner")) { Transforms.crop($0, to: rect) }
    }

    /// Rotates the floating selection if there is one, otherwise the whole image.
    private func rotate(quarterTurns q: Int, name: String) {
        if canvasView.selection != nil, canvasView.floating == nil { canvasView.liftSelection() }
        if var f = canvasView.floating {
            f.rotation += CGFloat(q) * .pi / 2
            canvasView.floating = f
            return
        }
        commitPending()
        paintDocument.performInvertible(name, forward: { Transforms.rotate($0, quarterTurns: q) },
                                        backward: { Transforms.rotate($0, quarterTurns: 4 - q) })
    }

    @objc func rotate90(_ sender: Any?) { rotate(quarterTurns: 1, name: tr("Rotation à droite de 90°")) }
    @objc func rotate180(_ sender: Any?) { rotate(quarterTurns: 2, name: tr("Rotation de 180°")) }
    @objc func rotate270(_ sender: Any?) { rotate(quarterTurns: 3, name: tr("Rotation à gauche de 90°")) }

    private func flip(horizontal: Bool) {
        if canvasView.selection != nil, canvasView.floating == nil { canvasView.liftSelection() }
        if var f = canvasView.floating { f.flip(horizontal: horizontal); canvasView.floating = f; return }
        commitPending()
        paintDocument.performInvertible(horizontal ? tr("Retourner horizontalement") : tr("Retourner verticalement"),
                                        forward: { Transforms.flip($0, horizontal: horizontal) },
                                        backward: { Transforms.flip($0, horizontal: horizontal) })
    }

    @objc func flipHorizontal(_ sender: Any?) { flip(horizontal: true) }
    @objc func flipVertical(_ sender: Any?) { flip(horizontal: false) }

    @objc func invertColors(_ sender: Any?) {
        commitPending()
        guard let layer = canvasView.editableLayer() else { return }
        let region = canvasView.selection
        paintDocument.beginPixelEdit(layer)
        if let region {
            // Invert inside the selection only.
            let copy = layer.duplicate()
            Transforms.invertColors(copy)
            if let img = copy.makeImage() {
                layer.draw { ctx in region.clip(ctx); ctx.setBlendMode(.copy); ctx.drawUpright(img, in: layer.bounds.cgRect) }
            }
            paintDocument.endPixelEdit(tr("Inverser les couleurs"), dirty: region.pixelBounds(clippedTo: layer.bounds))
        } else {
            Transforms.invertColors(layer)
            paintDocument.endPixelEdit(tr("Inverser les couleurs"), dirty: layer.bounds)
        }
    }

    @objc func showResizeDialog(_ sender: Any?) {
        commitPending()
        guard let w = window else { return }
        let c = paintDocument.canvas
        SheetPresenter.present(on: w) { close in
            ResizeDialog(width: c.width, height: c.height, onApply: { [weak self] nw, nh, res, sh, sv in
                guard let self else { return }
                if nw != c.width || nh != c.height {
                    guard self.checkFits(nw, nh) else { return }
                    self.paintDocument.performGeometry(tr("Redimensionner")) { Transforms.resize($0, width: nw, height: nh, resampling: res) }
                }
                if sh != 0 || sv != 0 {
                    let cc = self.paintDocument.canvas
                    guard let (sw, shh) = Transforms.skewedSize(width: cc.width, height: cc.height, horizontal: sh, vertical: sv),
                          self.checkFits(sw, shh) else { if Transforms.skewedSize(width: cc.width, height: cc.height, horizontal: sh, vertical: sv) == nil { NSSound.beep() }; return }
                    self.paintDocument.performGeometry(tr("Incliner")) { Transforms.skew($0, horizontal: sh, vertical: sv, background: Prefs.defaultBackground) }
                }
            }, close: close)
        }
    }

    @objc func showCanvasSizeDialog(_ sender: Any?) {
        commitPending()
        guard let w = window else { return }
        let c = paintDocument.canvas
        SheetPresenter.present(on: w) { close in
            CanvasSizeDialog(width: c.width, height: c.height, onApply: { [weak self] nw, nh, anchor in
                guard let self, self.checkFits(nw, nh) else { return }
                self.paintDocument.performGeometry(tr("Taille du canevas")) {
                    Transforms.resizeCanvas($0, width: nw, height: nh, anchor: anchor, background: Prefs.defaultBackground)
                }
            }, close: close)
        }
    }

    @objc func showRotateDialog(_ sender: Any?) {
        guard let w = window else { return }
        SheetPresenter.present(on: w) { close in
            RotateDialog(onApply: { [weak self] deg in
                guard let self else { return }
                if self.canvasView.selection != nil, self.canvasView.floating == nil { self.canvasView.liftSelection() }
                guard deg.isFinite else { NSSound.beep(); return }
                if var f = self.canvasView.floating { f.rotation += CGFloat(deg * .pi / 180); self.canvasView.floating = f; return }
                self.commitPending()
                let cc = self.paintDocument.canvas
                guard let (rw, rh) = Transforms.rotatedSize(width: cc.width, height: cc.height, degrees: deg), self.checkFits(rw, rh) else { return }
                self.paintDocument.performGeometry(tr("Rotation personnalisée")) { Transforms.rotate($0, degrees: deg, background: Prefs.defaultBackground) }
            }, close: close)
        }
    }

    @objc func showProperties(_ sender: Any?) {
        guard let w = window else { return }
        let c = paintDocument.canvas
        let size = paintDocument.fileByteCount.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "—"
        SheetPresenter.present(on: w) { close in
            PropertiesDialog(width: c.width, height: c.height, layers: c.layers.count,
                             colorSpace: c.colorSpace == .sRGB ? "sRGB" : "Display P3", fileSize: size,
                             dpi: VState(c.dpi), author: VState(c.metadata["author"] ?? ""), comment: VState(c.metadata["comment"] ?? ""),
                             onApply: { [weak self] dpi, author, comment in
                                 guard let self else { return }
                                 var meta = self.paintDocument.canvas.metadata
                                 meta["author"] = author.isEmpty ? nil : author
                                 meta["comment"] = comment.isEmpty ? nil : comment
                                 self.paintDocument.setImageProperties(dpi: ImageCodec.sanitizedDPI(dpi), metadata: meta)
                             }, close: close)
        }
    }

    @objc func showColorEditor(_ sender: Any?) {
        guard let w = window else { return }
        let model = ColorEditorModel(state.primary)
        SheetPresenter.present(on: w) { close in
            ColorEditor(model: model, onApply: { [weak self] c, secondary, addCustom in
                guard let self else { return }
                if addCustom { Prefs.customColors = (Prefs.customColors.filter { $0 != c } + [c]); self.state.noteUsed(c) }
                if secondary { self.state.secondary = c } else { self.state.primary = c }
            }, close: close)
        }
    }

    // MARK: Layers

    @objc func addLayer(_ sender: Any?) { commitPending(); paintDocument.performLayerStack(tr("Nouveau calque")) { LayerOps.add($0) } }
    @objc func duplicateLayer(_ sender: Any?) {
        commitPending(); paintDocument.performLayerStack(tr("Dupliquer le calque")) { LayerOps.duplicate($0, at: $0.activeLayerIndex) }
    }
    @objc func deleteLayer(_ sender: Any?) {
        commitPending(); paintDocument.performLayerStack(tr("Supprimer le calque")) { LayerOps.delete($0, at: $0.activeLayerIndex) }
    }
    @objc func mergeDown(_ sender: Any?) {
        commitPending(); paintDocument.performLayerStack(tr("Fusionner avec le calque inférieur")) { LayerOps.mergeDown($0, at: $0.activeLayerIndex) }
    }
    @objc func mergeVisible(_ sender: Any?) { commitPending(); paintDocument.performLayerStack(tr("Fusionner les calques visibles")) { LayerOps.mergeVisible($0) } }
    @objc func flattenImage(_ sender: Any?) { commitPending(); paintDocument.performLayerStack(tr("Aplatir l'image")) { LayerOps.flatten($0) } }
    @objc func moveLayerUp(_ sender: Any?) {
        commitPending()
        let i = paintDocument.canvas.activeLayerIndex
        if i < paintDocument.canvas.layers.count - 1 { paintDocument.moveLayer(from: i, to: i + 1) }
    }
    @objc func moveLayerDown(_ sender: Any?) {
        commitPending()
        let i = paintDocument.canvas.activeLayerIndex
        if i > 0 { paintDocument.moveLayer(from: i, to: i - 1) }
    }
    @objc func toggleLayersPanel(_ sender: Any?) {
        layersPanel.isHidden.toggle()
        split.adjustSubviews()
        if !layersPanel.isHidden { split.setPosition(split.bounds.width - 250, ofDividerAt: 0) }
        canvasView.relayout()
    }

    // MARK: View

    @objc func zoomIn(_ sender: Any?) { canvasView.zoomIn() }
    @objc func zoomOut(_ sender: Any?) { canvasView.zoomOut() }
    @objc func actualSize(_ sender: Any?) { canvasView.setZoom(1) }
    @objc func zoomToFit(_ sender: Any?) { canvasView.zoomToFit() }
    @objc func togglePixelGrid(_ sender: Any?) { Prefs.showGrid.toggle() }
    @objc func toggleRulers(_ sender: Any?) { Prefs.showRulers.toggle() }
    @objc func toggleStatusBar(_ sender: Any?) { Prefs.showStatusBar.toggle() }
    @objc func togglePixelPerfect(_ sender: Any?) { Prefs.pixelPerfect.toggle() }
    @objc func setPaintMode(_ sender: Any?) { Prefs.interfaceMode = .paint }
    @objc func setMacMode(_ sender: Any?) { Prefs.interfaceMode = .mac }

    @objc func chooseTool(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        canvasView.selectTool(named: name)
    }

    @objc func chooseBrush(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let b = BrushKind(rawValue: raw) else { return }
        state.brush = b; state.tool = .brush
    }

    @objc func chooseShape(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let s = ShapeKind(rawValue: raw) else { return }
        state.shape = s; state.tool = .shape
    }

    @objc func swapColors(_ sender: Any?) { state.swapColors() }

    // MARK: Export (keeps the document's own file and type)

    @objc func exportImage(_ sender: Any?) {
        commitPending()
        guard let w = window else { return }
        let panel = NSSavePanel()
        let types = ImageCodec.preferredExportTypes
        panel.allowedContentTypes = [types.first ?? .png]
        panel.nameFieldStringValue = (paintDocument.displayName as NSString).deletingPathExtension
        let popup = NSPopUpButton()
        for t in types { popup.addItem(withTitle: t.localizedDescription ?? t.identifier) }
        if let i = types.firstIndex(of: Prefs.preferredFormat) { popup.selectItem(at: i); panel.allowedContentTypes = [types[i]] }
        let quality = NSSlider(value: Prefs.jpegQuality * 100, minValue: 10, maxValue: 100, target: nil, action: nil)
        quality.widthAnchor.constraint(equalToConstant: 160).isActive = true
        let qLabel = NSTextField(labelWithString: "\(Int(Prefs.jpegQuality * 100)) %")
        let qTarget = ClosureTarget { qLabel.stringValue = "\(Int(quality.doubleValue)) %" }
        quality.target = qTarget; quality.action = #selector(ClosureTarget.fire)
        let fmtTarget = ClosureTarget { panel.allowedContentTypes = [types[popup.indexOfSelectedItem]] }
        popup.target = fmtTarget; popup.action = #selector(ClosureTarget.fire)
        let acc = hstack([NSTextField(labelWithString: tr("Format")), popup, NSTextField(labelWithString: tr("Qualité (JPEG/HEIC/WebP)")), quality, qLabel], spacing: 8)
        acc.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        objc_setAssociatedObject(acc, "t", [qTarget, fmtTarget], .OBJC_ASSOCIATION_RETAIN)
        panel.accessoryView = acc
        panel.beginSheetModal(for: w) { [weak self] r in
            guard let self, r == .OK, let url = panel.url else { return }
            let t = types[popup.indexOfSelectedItem]
            do {
                let data = try ImageCodec.export(self.paintDocument.canvas, as: t,
                                                 options: .init(quality: quality.doubleValue / 100, matte: Prefs.defaultBackground ?? .white))
                try data.write(to: url, options: .atomic)
                self.statusBar.setMessage(trf("Exporté : %@", url.lastPathComponent))
            } catch { self.presentError(error) }
        }
    }

    // MARK: Smart features

    private func runSmart(_ name: String, _ work: @escaping (CGImage, RasterLayer) async throws -> Void) {
        guard Prefs.aiEnabled else { presentError(SmartFeatures.SmartError.disabled); return }
        guard SmartFeatures.subjectMaskAvailable else { presentError(SmartFeatures.SmartError.unavailable); return }
        commitPending()
        guard let layer = canvasView.editableLayer(), let img = layer.makeImage() else { return }
        statusBar.setBusy(true, cancellable: true)
        statusBar.setMessage(name + "…")
        smartTask = Task { @MainActor [weak self] in
            defer { self?.smartTask = nil; self?.statusBar.setBusy(false) }
            do {
                try await work(img, layer)
                self?.statusBar.setMessage("")
            } catch is CancellationError {
                self?.statusBar.setMessage(tr("Opération annulée."))
            } catch {
                self?.statusBar.setMessage("")
                self?.presentError(error)
            }
        }
    }

    @objc func smartRemoveBackground(_ sender: Any?) {
        runSmart(tr("Détection du sujet")) { [weak self] img, layer in
            let mask = try await SmartFeatures.subjectMask(for: img)
            guard let self else { return }
            let preview = layer.duplicate()
            SmartFeatures.applyMask(mask, to: preview)
            guard let after = preview.makeImage() else { return }
            let vc = MaskPreviewController(before: img, after: after)
            vc.onApply = { [weak self] in
                guard let self, self.paintDocument.canvas.layer(id: layer.id) === layer else { return }
                self.commitPending()
                self.paintDocument.beginPixelEdit(layer)
                SmartFeatures.applyMask(mask, to: layer)
                self.paintDocument.endPixelEdit(tr("Supprimer l'arrière-plan"), dirty: layer.bounds)
            }
            self.contentViewController(present: vc)
        }
    }

    @objc func smartSelectSubject(_ sender: Any?) {
        runSmart(tr("Détection du sujet")) { [weak self] img, _ in
            let mask = try await SmartFeatures.subjectMask(for: img)
            guard let self, let b = SmartFeatures.maskBounds(mask) else { throw SmartFeatures.SmartError.noSubject }
            self.state.tool = .selectRect
            self.canvasView.selection = SelectionRegion(mask: mask, bounds: b)
            self.statusBar.setMessage(tr("Sujet sélectionné. Glissez pour déplacer, Suppr pour effacer, ⌘C pour copier."))
        }
    }

    @objc func smartExtractSubject(_ sender: Any?) {
        runSmart(tr("Détection du sujet")) { [weak self] img, layer in
            let mask = try await SmartFeatures.subjectMask(for: img)
            guard let self else { return }
            let sourceID = layer.id
            try await self.waitUntilIdle()
            self.paintDocument.performLayerStack(tr("Extraire le sujet vers un nouveau calque")) { c in
                guard let src = c.layer(id: sourceID), let i = c.index(of: sourceID) else { return }
                let copy = src.duplicate(name: tr("Sujet"))
                SmartFeatures.applyMask(mask, to: copy)
                c.layers.insert(copy, at: i + 1)
                c.activeLayerIndex = i + 1
            }
        }
    }

    // MARK: AI providers (Apple Intelligence, Ollama, LM Studio, llama.cpp, Mistral, OpenAI, Anthropic, Gemini…)

    @objc func aiDescribe(_ sender: Any?) { startAI(.describe) }
    @objc func aiDrawSVG(_ sender: Any?) { startAI(.drawSVG) }
    @objc func aiGenerateImage(_ sender: Any?) { startAI(.generateImage) }
    @objc func generativeFill(_ sender: Any?) { startAI(.generativeFill) }
    @objc func smartErase(_ sender: Any?) { startAI(.smartErase) }
    @objc func showAISettings(_ sender: Any?) { (NSApp.delegate as? AppDelegate)?.showPreferences(tab: "ai") }
    @objc func cancelAI(_ sender: Any?) { smartTask?.cancel() }

    private func startAI(_ task: AITask) {
        guard Prefs.aiEnabled else { presentError(SmartFeatures.SmartError.disabled); return }
        guard let w = window else { return }
        if smartTask != nil {
            statusBar.setMessage(tr("Une opération IA est déjà en cours (annulez-la avec le bouton ✕ de la barre d'état)."))
            NSSound.beep(); return
        }
        // Capture the zone before validating pending edits (validation clears the floating selection).
        let region = canvasView.selection ?? canvasView.floating.map { SelectionRegion(rect: $0.outerBounds.integral) }
        if task.needsSelection, region == nil {
            let a = NSAlert()
            a.messageText = tr("Sélectionnez d'abord une zone")
            a.informativeText = tr("Utilisez la sélection rectangulaire, libre ou « Sélectionner le sujet », puis relancez la commande.")
            a.beginSheetModal(for: w)
            return
        }
        commitPending()
        SheetPresenter.present(on: w, resizable: true, preferredSize: task.needsPrompt && !AIProviderStore.shared.enabled(for: task.capability).isEmpty ? NSSize(width: 580, height: 470) : nil) { close in
            AIPromptDialog(task: task, preferred: AIProviderStore.shared.preferred[task.rawValue],
                           onRun: { [weak self] p, prompt in self?.runAI(task, provider: p, prompt: prompt, region: region) },
                           openSettings: { [weak self] in self?.showAISettings(nil) },
                           close: close)
        }
    }

    /// QA entry point (DevSnapshot): opens the prompt dialog.
    func debugShowAIDialog(_ task: AITask) {
        guard let w = window else { return }
        SheetPresenter.present(on: w, resizable: true, preferredSize: task.needsPrompt && !AIProviderStore.shared.enabled(for: task.capability).isEmpty ? NSSize(width: 580, height: 470) : nil) { close in
            AIPromptDialog(task: task, preferred: nil, onRun: { _, _ in }, openSettings: {}, close: close)
        }
    }

    /// QA entry point (DevSnapshot): runs a task without the dialog.
    func debugRunAI(_ task: AITask, providerID: String, prompt: String) {
        guard let p = AIProviderStore.shared.provider(id: providerID) else { print("unknown provider"); return }
        runAI(task, provider: p, prompt: prompt, region: canvasView.selection)
    }
    var isRunningAI: Bool { smartTask != nil }

    private func runAI(_ task: AITask, provider: AIProviderConfig, prompt: String, region: SelectionRegion?) {
        if task.sendsImage, !AIAssistant.confirmUpload(provider, window: window) { return }
        let client: AIClient
        do { client = try AIClientFactory.make(provider) } catch { presentError(error); return }
        AIProviderStore.shared.preferred[task.rawValue] = provider.id
        let canvas = paintDocument.canvas
        statusBar.setBusy(true, cancellable: true)
        let label = "\(task.title) — \(provider.name)"
        statusBar.setMessage(label + "…")
        // Elapsed time, so long local generations visibly progress.
        let started = Date()
        let ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.statusBar.setMessage("\(label)… \(Int(Date().timeIntervalSince(started))) s")
        }
        smartTask = Task { @MainActor [weak self] in
            defer { ticker.invalidate(); self?.smartTask = nil; self?.statusBar.setBusy(false) }
            do {
                switch task {
                case .describe:
                    guard let img = canvas.compositeImage() else { return }
                    let text = try await client.complete(system: AIAssistant.describeSystemPrompt, prompt: tr("Décris cette image."),
                                                         image: try AIAssistant.png(img))
                    try Task.checkCancellation()
                    let note = provider.kind == .appleIntelligence
                        ? "\n\n— " + tr("Description approximative : le modèle Apple sur l'appareil ne voit pas l'image directement, il s'appuie sur les étiquettes et le texte détectés par Vision.")
                        : ""
                    self?.showAIText(title: task.title, text: text + note, provider: provider)
                case .drawSVG:
                    let w = canvas.width, h = canvas.height
                    let reply = try await client.complete(system: AIAssistant.svgSystemPrompt,
                                                          prompt: "Canvas: \(w)x\(h) pixels, use viewBox=\"0 0 \(w) \(h)\". Subject: \(prompt)", image: nil)
                    try Task.checkCancellation()
                    let img = try AIAssistant.rasterizeSVG(reply, size: CGSize(width: w, height: h))
                    try await self?.waitUntilIdle()
                    self?.addAILayer(img, name: "IA : " + prompt.prefix(30), fit: true)
                case .generateImage:
                    let img = try await client.generateImage(prompt: prompt, size: CGSize(width: canvas.width, height: canvas.height))
                    try Task.checkCancellation()
                    try await self?.waitUntilIdle()
                    self?.addAILayer(img, name: "IA : " + prompt.prefix(30), fit: true)
                case .generativeFill, .smartErase:
                    guard let region else { return }
                    try await self?.inpaint(task, client: client, prompt: prompt, region: region)
                }
                self?.statusBar.setMessage("")
            } catch is CancellationError {
                self?.statusBar.setMessage(tr("Opération annulée."))
            } catch {
                NSLog("MacPaint Studio AI error: %@", error.localizedDescription)
                if Task.isCancelled { self?.statusBar.setMessage(tr("Opération annulée.")); return }
                self?.statusBar.setMessage("")
                self?.presentError(error)
            }
        }
    }

    /// Adds an AI result as a new layer (undoable). `fit` scales it to fit the canvas, centred.
    private func addAILayer(_ img: CGImage, name: String, fit: Bool) {
        paintDocument.performLayerStack(tr("Résultat IA")) { c in
            let l = LayerOps.add(c, name: name)
            var r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
            if fit {
                let s = min(CGFloat(c.width) / r.width, CGFloat(c.height) / r.height)
                r.size = CGSize(width: r.width * s, height: r.height * s)
                r.origin = CGPoint(x: (CGFloat(c.width) - r.width) / 2, y: (CGFloat(c.height) - r.height) / 2)
            }
            l.draw { $0.interpolationQuality = .high; $0.drawUpright(img, in: r) }
        }
    }

    /// Generative fill / smart erase: sends the zone around the selection plus a mask, then
    /// pastes the result back inside the selection only, as one undoable step.
    private func inpaint(_ task: AITask, client: AIClient, prompt: String, region: SelectionRegion) async throws {
        let c = paintDocument.canvas
        let sizeAtStart = c.bounds
        let sel = region.pixelBounds(clippedTo: c.bounds)
        guard !sel.isEmpty, let comp = c.compositeImage() else { return }
        let pad = max(32, max(sel.width, sel.height) / 4)
        let crop = PixelRect(x: sel.x - pad, y: sel.y - pad, width: sel.width + 2 * pad, height: sel.height + 2 * pad).intersection(c.bounds)
        guard let cropImg = comp.cropping(to: crop.cgRect) else { return }
        let mask = RasterLayer(width: crop.width, height: crop.height, name: "mask")
        mask.fill(.black)
        mask.draw { ctx in
            ctx.translateBy(x: CGFloat(-crop.x), y: CGFloat(-crop.y))
            region.clip(ctx)
            ctx.clear(c.bounds.cgRect)        // transparent = zone to regenerate
        }
        guard let maskImg = mask.makeImage() else { return }
        let instruction = task == .smartErase
            ? "Remove the object in the masked area and reconstruct the background seamlessly, matching lighting and texture."
            : prompt
        let result = try await client.editImage(image: try AIAssistant.png(cropImg), mask: try AIAssistant.png(maskImg), prompt: instruction)
        try Task.checkCancellation()
        try await waitUntilIdle()
        // The zone was computed on the image as it was when the request started.
        guard paintDocument.canvas.bounds == sizeAtStart else {
            throw AIError.unavailable(tr("La taille de l'image a changé pendant l'opération : résultat ignoré."))
        }
        guard let layer = canvasView.editableLayer() else { return }
        paintDocument.beginPixelEdit(layer)
        layer.draw { ctx in
            region.clip(ctx)
            ctx.interpolationQuality = .high
            ctx.drawUpright(result, in: crop.cgRect)
        }
        paintDocument.endPixelEdit(task.title, dirty: crop)
    }

    private func showAIText(title: String, text: String, provider: AIProviderConfig) {
        #if QA_HOOKS
        if ProcessInfo.processInfo.environment["MPS_SNAPSHOT"] != nil { print("AI TEXT:", text) }
        #endif
        guard let w = window else { return }
        SheetPresenter.present(on: w, resizable: true, preferredSize: NSSize(width: 600, height: 420)) { close in
            AIResultView(title: "\(title) — \(provider.name)", text: text, close: close)
        }
    }

    private func contentViewController(present vc: NSViewController) {
        window?.contentViewController?.presentAsSheet(vc)
    }
}

extension NSBox {
    static func separator() -> NSBox { let b = NSBox(); b.boxType = .separator; return b }
}
