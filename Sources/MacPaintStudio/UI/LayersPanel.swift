import AppKit
import PaintCore

/// Collapsible layer list (top layer first) with visibility, lock, opacity, thumbnails,
/// rename, drag-to-reorder and merge / flatten commands.
final class LayersPanel: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private unowned let doc: PaintDocument
    private unowned let controller: DocumentWindowController
    private let table = NSTableView()
    private let opacitySlider = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let opacityLabel = NSTextField(labelWithString: "100 %")
    private var thumbCache: [UUID: NSImage] = [:]
    private static let dragType = NSPasteboard.PasteboardType("com.macpaintstudio.layer-row")
    private var reloading = false
    private var opacityBefore: LayerProperties?
    private var opacityTimer: Timer?

    init(doc: PaintDocument, controller: DocumentWindowController) {
        self.doc = doc; self.controller = controller
        super.init(frame: .zero)
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var canvas: Canvas { doc.canvas }
    /// Table row ↔ layer index (rows are reversed: top layer first).
    private func layerIndex(_ row: Int) -> Int { canvas.layers.count - 1 - row }
    private func row(_ layerIndex: Int) -> Int { canvas.layers.count - 1 - layerIndex }

    private func build() {
        let title = NSTextField(labelWithString: tr("Calques"))
        title.font = .boldSystemFont(ofSize: 12)
        let col = NSTableColumn(identifier: .init("layer"))
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 46
        table.dataSource = self; table.delegate = self
        table.registerForDraggedTypes([LayersPanel.dragType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.style = .sourceList
        table.setAccessibilityLabel(tr("Liste des calques"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        let c = controller
        let buttons = hstack([
            ActionButton(symbolName: "plus", title: tr("Nouveau calque")) { c.addLayer(nil) },
            ActionButton(symbolName: "plus.square.on.square", title: tr("Dupliquer le calque")) { c.duplicateLayer(nil) },
            ActionButton(symbolName: "trash", title: tr("Supprimer le calque")) { c.deleteLayer(nil) },
            ActionButton(symbolName: "arrow.up", title: tr("Monter le calque")) { c.moveLayerUp(nil) },
            ActionButton(symbolName: "arrow.down", title: tr("Descendre le calque")) { c.moveLayerDown(nil) },
            ActionButton(symbolName: "arrow.down.to.line", title: tr("Fusionner avec le calque inférieur")) { c.mergeDown(nil) },
            ActionButton(symbolName: "square.stack.3d.down.right", title: tr("Fusionner les calques visibles")) { c.mergeVisible(nil) },
            ActionButton(symbolName: "square.3.layers.3d.down.backward", title: tr("Aplatir l'image")) { c.flattenImage(nil) },
        ], spacing: 0)

        let target = ClosureTarget { [weak self] in self?.opacityChanged() }
        opacitySlider.target = target; opacitySlider.action = #selector(ClosureTarget.fire)
        objc_setAssociatedObject(opacitySlider, "t", target, .OBJC_ASSOCIATION_RETAIN)
        opacitySlider.isContinuous = true
        opacitySlider.controlSize = .small
        opacitySlider.setAccessibilityLabel(tr("Opacité du calque"))
        opacityLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let opacityRow = hstack([NSTextField(labelWithString: tr("Opacité")), opacitySlider, opacityLabel], spacing: 4)

        let s = vstack([title, opacityRow, scroll, buttons], spacing: 6, alignment: .leading)
        s.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([
            s.leadingAnchor.constraint(equalTo: leadingAnchor), s.trailingAnchor.constraint(equalTo: trailingAnchor),
            s.topAnchor.constraint(equalTo: topAnchor), s.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -16),
            opacitySlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 230),
        ])
    }

    func reload(thumbnailsFor changed: Set<UUID>? = nil) {
        if let changed { changed.forEach { thumbCache[$0] = nil } } else { thumbCache.removeAll() }
        reloading = true
        table.reloadData()
        table.selectRowIndexes([row(canvas.activeLayerIndex)], byExtendingSelection: false)
        reloading = false
        let l = canvas.activeLayer
        opacitySlider.doubleValue = l.opacity * 100
        opacityLabel.stringValue = "\(Int((l.opacity * 100).rounded())) %"
    }

    private func thumbnail(_ l: RasterLayer) -> NSImage {
        if let t = thumbCache[l.id] { return t }
        let maxSide: CGFloat = 40
        let s = min(maxSide / CGFloat(l.width), maxSide / CGFloat(l.height))
        let size = NSSize(width: max(1, CGFloat(l.width) * s), height: max(1, CGFloat(l.height) * s))
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor(white: 0.85, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
        if let cg = l.liveImage(), let ctx = NSGraphicsContext.current?.cgContext {
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        }
        img.unlockFocus()
        thumbCache[l.id] = img
        return img
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { canvas.layers.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let idx = layerIndex(row)
        let l = canvas.layers[idx]
        let cell = LayerRowView()
        cell.thumb.image = thumbnail(l)
        cell.name.stringValue = l.name
        cell.eye.image = symbol(l.isVisible ? "eye" : "eye.slash")
        cell.eye.setAccessibilityLabel(l.isVisible ? tr("Masquer le calque") : tr("Afficher le calque"))
        cell.lock.image = symbol(l.isLocked ? "lock.fill" : "lock.open")
        cell.lock.setAccessibilityLabel(l.isLocked ? tr("Déverrouiller le calque") : tr("Verrouiller le calque"))
        let id = l.id
        cell.eye.handler = { [weak self] in
            guard let self, let layer = self.canvas.layer(id: id) else { return }
            self.doc.setLayerProperties(layer, name: layer.isVisible ? tr("Masquer le calque") : tr("Afficher le calque")) { $0.isVisible.toggle() }
        }
        cell.lock.handler = { [weak self] in
            guard let self, let layer = self.canvas.layer(id: id) else { return }
            self.doc.setLayerProperties(layer, name: layer.isLocked ? tr("Déverrouiller le calque") : tr("Verrouiller le calque")) { $0.isLocked.toggle() }
        }
        cell.onRename = { [weak self] newName in
            guard let self, let layer = self.canvas.layer(id: id), !newName.isEmpty else { return }
            self.doc.setLayerProperties(layer, name: tr("Renommer le calque")) { $0.name = newName }
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading, table.selectedRow >= 0 else { return }
        controller.commitPending()
        canvas.activeLayerIndex = layerIndex(table.selectedRow)
        reload(thumbnailsFor: [])
        controller.layerSelectionChanged()
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let item = NSPasteboardItem(); item.setString("\(row)", forType: LayersPanel.dragType); return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let s = info.draggingPasteboard.string(forType: LayersPanel.dragType), let from = Int(s) else { return false }
        var to = row
        if from < to { to -= 1 }
        guard from != to else { return false }
        controller.commitPending()
        doc.moveLayer(from: layerIndex(from), to: layerIndex(to))
        return true
    }

    private func opacityChanged() {
        let l = canvas.activeLayer
        if opacityBefore == nil { opacityBefore = LayerProperties(l) }
        l.opacity = opacitySlider.doubleValue / 100
        opacityLabel.stringValue = "\(Int(opacitySlider.doubleValue.rounded())) %"
        doc.notify(PixelRect(x: 0, y: 0, width: 0, height: 0))
        // One history step per adjustment: recorded shortly after the last change.
        opacityTimer?.invalidate()
        let id = l.id
        opacityTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            guard let self, let before = self.opacityBefore, let layer = self.canvas.layer(id: id) else { return }
            self.opacityBefore = nil
            let target = layer.opacity
            before.apply(to: layer)
            self.doc.setLayerProperties(layer, name: tr("Opacité du calque")) { $0.opacity = target }
        }
    }
}

final class LayerRowView: NSTableCellView, NSTextFieldDelegate {
    let thumb = NSImageView()
    let name = NSTextField()
    let eye = ActionButton(symbolName: "eye", title: tr("Visibilité")) {}
    let lock = ActionButton(symbolName: "lock.open", title: tr("Verrouillage")) {}
    var onRename: ((String) -> Void)?

    init() {
        super.init(frame: .zero)
        name.isBordered = false; name.drawsBackground = false; name.isEditable = true
        name.font = .systemFont(ofSize: 12); name.delegate = self
        name.lineBreakMode = .byTruncatingTail
        thumb.imageFrameStyle = .grayBezel
        thumb.widthAnchor.constraint(equalToConstant: 44).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 40).isActive = true
        let s = hstack([eye, thumb, name, lock], spacing: 6)
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
                                     s.centerYAnchor.constraint(equalTo: centerYAnchor)])
        textField = name
    }
    required init?(coder: NSCoder) { fatalError() }

    func controlTextDidEndEditing(_ obj: Notification) { onRename?(name.stringValue.trimmingCharacters(in: .whitespaces)) }
}
