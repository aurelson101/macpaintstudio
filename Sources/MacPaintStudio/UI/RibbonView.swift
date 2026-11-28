import AppKit
import PaintCore

/// The Paint-style main toolbar, organised in groups.
final class RibbonView: NSView {
    private unowned let state: ToolState
    private unowned let controller: DocumentWindowController
    private var toolButtons: [Tool: ActionButton] = [:]
    private var shapeButtons: [ShapeKind: ActionButton] = [:]
    private var brushButton: ActionButton!
    private var color1: ColorSlotView!, color2: ColorSlotView!
    private var activeSlot = 0
    private var paletteSwatches: [SwatchView] = []
    private var customSwatches: [SwatchView] = []
    private var outlinePopup: ActionPopUp!, fillPopup: ActionPopUp!, sizePopup: ActionPopUp!
    private var groups: [RibbonGroup] = []
    private var collapseOrder: [Int] = []

    init(state: ToolState, controller: DocumentWindowController) {
        self.state = state; self.controller = controller
        super.init(frame: .zero)
        build()
        state.observe { [weak self] in self?.refresh() }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        let c = controller
        // Clipboard
        let paste = ActionButton(symbolName: "doc.on.clipboard", title: tr("Coller"), big: true) { c.paste(nil) }
        let cut = ActionButton(symbolName: "scissors", title: tr("Couper")) { c.cut(nil) }
        let copy = ActionButton(symbolName: "doc.on.doc", title: tr("Copier")) { c.copy(nil) }
        let clip = RibbonGroup(title: tr("Presse-papiers"), symbolName: "doc.on.clipboard", content: hstack([paste, vstack([cut, copy])]))

        // Image
        let selectMenu = NSMenu()
        func mi(_ t: String, _ sym: String, _ f: @escaping () -> Void) -> NSMenuItem {
            let i = ClosureMenuItem(title: t, handler: f); i.image = symbol(sym); return i
        }
        selectMenu.addItem(mi(tr("Sélection rectangulaire"), "rectangle.dashed") { [weak self] in self?.state.tool = .selectRect })
        selectMenu.addItem(mi(tr("Sélection libre"), "lasso") { [weak self] in self?.state.tool = .selectFree })
        selectMenu.addItem(.separator())
        selectMenu.addItem(mi(tr("Tout sélectionner"), "checkmark.rectangle") { c.selectAll(nil) })
        selectMenu.addItem(mi(tr("Inverser la sélection"), "arrow.left.arrow.right.square") { c.invertSelection(nil) })
        selectMenu.addItem(mi(tr("Supprimer"), "trash") { c.delete(nil) })
        selectMenu.addItem(mi(tr("Sélection transparente"), "square.dashed") { c.toggleTransparentSelection(nil) })
        selectMenu.addItem(.separator())
        selectMenu.addItem(mi(tr("Sélectionner le sujet (IA)"), "person.crop.rectangle") { c.smartSelectSubject(nil) })
        let selectBtn = ActionButton(symbolName: "rectangle.dashed", title: tr("Sélection"), big: true) { }
        selectBtn.handler = { [weak selectBtn] in
            guard let b = selectBtn else { return }
            selectMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 2), in: b)
        }
        let crop = ActionButton(symbolName: "crop", title: tr("Rogner")) { c.cropToSelection(nil) }
        let resize = ActionButton(symbolName: "arrow.up.left.and.arrow.down.right", title: tr("Redimensionner et incliner")) { c.showResizeDialog(nil) }
        let rotateMenu = NSMenu()
        rotateMenu.addItem(mi(tr("Rotation à droite de 90°"), "rotate.right") { c.rotate90(nil) })
        rotateMenu.addItem(mi(tr("Rotation à gauche de 90°"), "rotate.left") { c.rotate270(nil) })
        rotateMenu.addItem(mi(tr("Rotation de 180°"), "arrow.triangle.2.circlepath") { c.rotate180(nil) })
        rotateMenu.addItem(mi(tr("Rotation personnalisée…"), "dial.medium") { c.showRotateDialog(nil) })
        rotateMenu.addItem(.separator())
        rotateMenu.addItem(mi(tr("Retourner horizontalement"), "arrow.left.and.right.righttriangle.left.righttriangle.right") { c.flipHorizontal(nil) })
        rotateMenu.addItem(mi(tr("Retourner verticalement"), "arrow.up.and.down.righttriangle.up.righttriangle.down") { c.flipVertical(nil) })
        let rotate = ActionButton(symbolName: "rotate.right", title: tr("Faire pivoter")) { }
        rotate.handler = { [weak rotate] in
            guard let b = rotate else { return }
            rotateMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 2), in: b)
        }
        let imageGrid = NSGridView(views: [[crop, rotate], [resize, NSGridCell.emptyContentView]])
        imageGrid.rowSpacing = 2; imageGrid.columnSpacing = 2
        let image = RibbonGroup(title: tr("Image"), symbolName: "photo", content: hstack([selectBtn, imageGrid]))

        // Tools
        func toolBtn(_ t: Tool) -> ActionButton {
            let b = ActionButton(symbolName: t.symbol, title: t.title) { [weak self] in self?.state.tool = t; self?.dismissPopovers() }
            toolButtons[t] = b
            return b
        }
        let toolsGrid = NSGridView(views: [[toolBtn(.pencil), toolBtn(.fill), toolBtn(.text)],
                                           [toolBtn(.eraser), toolBtn(.picker), toolBtn(.magnifier)]])
        toolsGrid.rowSpacing = 2; toolsGrid.columnSpacing = 2
        let tools = RibbonGroup(title: tr("Outils"), symbolName: "pencil.and.scribble", content: toolsGrid)

        // Brushes
        let brushMenu = NSMenu()
        for k in BrushKind.paintBrushes {
            brushMenu.addItem(mi(k.title, k.symbol) { [weak self] in self?.state.brush = k; self?.state.tool = .brush })
        }
        brushButton = ActionButton(symbolName: "paintbrush.pointed", title: tr("Pinceaux"), big: true) { }
        brushButton.handler = { [weak self] in
            guard let self, let b = self.brushButton else { return }
            if self.state.tool != .brush { self.state.tool = .brush }
            brushMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 2), in: b)
        }
        let brushes = RibbonGroup(title: tr("Pinceaux"), symbolName: "paintbrush.pointed", content: brushButton)

        // Shapes
        let kinds = ShapeKind.allCases
        var rows: [[NSView]] = []
        let perRow = 9
        for r in 0..<Int(ceil(Double(kinds.count) / Double(perRow))) {
            var row: [NSView] = []
            for i in 0..<perRow {
                let idx = r * perRow + i
                if idx < kinds.count {
                    let k = kinds[idx]
                    let b = ActionButton(symbolName: k.symbolName, title: k.title) { [weak self] in self?.state.shape = k; self?.state.tool = .shape; self?.dismissPopovers() }
                    b.heightAnchor.constraint(equalToConstant: 20).isActive = true
                    shapeButtons[k] = b
                    row.append(b)
                } else { row.append(NSGridCell.emptyContentView) }
            }
            rows.append(row)
        }
        let shapeGrid = NSGridView(views: rows)
        shapeGrid.rowSpacing = 0; shapeGrid.columnSpacing = 0
        let styles = ShapeStyle.allCases
        outlinePopup = ActionPopUp(items: styles.map { (tr("Contour") + " : " + $0.title, nil) }) { [weak self] i in self?.state.outline = styles[i] }
        fillPopup = ActionPopUp(items: styles.filter { $0 != .dashed }.map { (tr("Remplissage") + " : " + $0.title, nil) }) { [weak self] i in
            self?.state.shapeFill = styles.filter { $0 != .dashed }[i]
        }
        let shapes = RibbonGroup(title: tr("Formes"), symbolName: "square.on.circle", content: hstack([shapeGrid, vstack([outlinePopup, fillPopup])], spacing: 6))

        // Size
        sizePopup = ActionPopUp(items: ToolState.sizes.map { ("\(Int($0)) px", nil) }) { [weak self] i in self?.state.size = ToolState.sizes[i] }
        let sizeIcon = NSImageView(image: symbol("lineweight", size: 22, label: tr("Taille"))!)
        let size = RibbonGroup(title: tr("Taille"), symbolName: "lineweight", content: vstack([sizeIcon, sizePopup], alignment: .centerX))

        // Colors
        color1 = ColorSlotView(title: tr("Couleur 1"))
        color2 = ColorSlotView(title: tr("Couleur 2"))
        color1.onClick = { [weak self] in self?.activeSlot = 0; self?.refresh() }
        color2.onClick = { [weak self] in self?.activeSlot = 1; self?.refresh() }
        color1.isActive = true
        var paletteRows: [[NSView]] = []
        let pal = DefaultPalette.colors
        for r in 0..<2 {
            paletteRows.append((0..<10).map { i in
                let s = SwatchView(); s.color = pal[r * 10 + i]
                s.onPick = { [weak self] c, sec in self?.pick(c, secondary: sec) }
                paletteSwatches.append(s); return s
            })
        }
        paletteRows.append((0..<10).map { _ in
            let s = SwatchView()
            s.onPick = { [weak self] c, sec in self?.pick(c, secondary: sec) }
            customSwatches.append(s); return s
        })
        let palette = NSGridView(views: paletteRows)
        palette.rowSpacing = 2; palette.columnSpacing = 2
        let edit = ActionButton(symbolName: "paintpalette", title: tr("Modifier les couleurs"), big: true) { c.showColorEditor(nil) }
        let swap = ActionButton(symbolName: "arrow.left.arrow.right", title: tr("Échanger les couleurs (X)")) { [weak self] in self?.state.swapColors() }
        let colors = RibbonGroup(title: tr("Couleurs"), symbolName: "circle.lefthalf.filled", content: hstack([color1, color2, swap], spacing: 6))
        let paletteGroup = RibbonGroup(title: tr("Palette"), symbolName: "paintpalette", content: hstack([palette, edit], spacing: 6))

        // Layers + AI
        let layers = ActionButton(symbolName: "square.3.layers.3d", title: tr("Calques"), big: true) { c.toggleLayersPanel(nil) }
        let aiMenu = MainMenu.aiMenu()
        let ai = ActionButton(symbolName: "sparkles", title: tr("IA"), big: true) { }
        ai.handler = { [weak ai] in
            guard let b = ai else { return }
            aiMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 2), in: b)
        }
        let extra = RibbonGroup(title: tr("Calques et IA"), symbolName: "sparkles", content: hstack([layers, ai]))

        groups = [clip, image, tools, brushes, shapes, size, colors, paletteGroup, extra]
        // Collapse order when the window gets narrow: biggest / least used groups first.
        collapseOrder = [shapes, paletteGroup, image, clip, size, tools, extra, colors, brushes].compactMap { g in groups.firstIndex { $0 === g } }
        let row = hstack(groups, spacing: 0)
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                                     row.topAnchor.constraint(equalTo: topAnchor),
                                     { let c = row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor); c.priority = .defaultHigh; return c }(),
                                     row.bottomAnchor.constraint(equalTo: bottomAnchor)])
        // Never let the row force the window wider: groups collapse instead.
        row.setHuggingPriority(.defaultLow, for: .horizontal)
        row.setClippingResistancePriority(.defaultLow, for: .horizontal)
        clipsToBounds = true
    }

    // MARK: Responsive layout

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateCollapse()
    }

    /// Collapses groups (in `collapseOrder`) until the ribbon fits the window width.
    private func updateCollapse() {
        let available = bounds.width - 8
        guard available > 0, !groups.isEmpty else { return }
        var collapsed = Set<Int>()
        func total() -> CGFloat {
            groups.indices.reduce(0) { $0 + (collapsed.contains($1) ? RibbonGroup.collapsedWidth : groups[$1].expandedWidth) }
        }
        for i in collapseOrder where total() > available && groups[i].expandedWidth > RibbonGroup.collapsedWidth {
            collapsed.insert(i)
        }
        for (i, g) in groups.enumerated() { g.isCollapsed = collapsed.contains(i) }
    }

    private func dismissPopovers() { groups.forEach { $0.dismissPopover() } }

    private func pick(_ c: RGBAColor, secondary: Bool) {
        if secondary || activeSlot == 1 { state.secondary = c } else { state.primary = c }
    }

    func refresh() {
        for (t, b) in toolButtons { b.isToolSelected = state.tool == t && t != .brush }
        brushButton?.isToolSelected = state.tool == .brush
        brushButton?.image = symbol(state.brush.symbol, size: 22)
        for (k, b) in shapeButtons { b.isToolSelected = state.tool == .shape && state.shape == k }
        color1?.swatch.color = state.primary
        color2?.swatch.color = state.secondary
        color1?.isActive = activeSlot == 0
        color2?.isActive = activeSlot == 1
        let custom = Array((Prefs.customColors + state.recentColors).prefix(10))
        for (i, s) in customSwatches.enumerated() { s.color = i < custom.count ? custom[i] : nil }
        let styles = ShapeStyle.allCases
        outlinePopup?.selectItem(at: styles.firstIndex(of: state.outline) ?? 1)
        fillPopup?.selectItem(at: styles.filter { $0 != .dashed }.firstIndex(of: state.shapeFill) ?? 0)
        if let i = ToolState.sizes.firstIndex(of: state.size) { sizePopup?.selectItem(at: i) }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 96) }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class ClosureMenuItem: NSMenuItem {
    private var handler: (() -> Void)?
    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler?() }
}
