import AppKit
import PaintCore
import UniformTypeIdentifiers

extension UTType {
    static let paintProject = UTType(exportedAs: AppIdentity.projectUTI, conformingTo: .data)
}

/// One open image. Owns the canvas (pixels + layers) and its undo history.
@objc(PaintDocument)
final class PaintDocument: NSDocument {
    private(set) var canvas: Canvas
    let history: History
    /// Frames in the source file (animated GIF, multi-page TIFF/PDF). Only the first is edited.
    private(set) var sourceFrameCount = 1
    private(set) var sourceByteCount: Int?

    /// Views listen to this: `nil` rect = everything / structure changed.
    var onCanvasChange: [(PixelRect?) -> Void] = []

    override init() {
        let (w, h) = Prefs.defaultSize
        canvas = Canvas(width: w, height: h, background: Prefs.defaultBackground)
        canvas.dpi = Prefs.defaultDPI
        history = History(memoryLimit: Prefs.historyMemoryBytes, maxEntries: Prefs.historyMaxSteps)
        super.init()
        hasUndoManager = false
        history.onChange = { [weak self] in self?.historyChanged() }
    }

    convenience init(canvas: Canvas) {
        self.init()
        self.canvas = canvas
    }

    override class var autosavesInPlace: Bool { false }
    override class var autosavesDrafts: Bool { true }
    override class var preservesVersions: Bool { false }
    /// SVG is rasterised with AppKit (NSImage): keep it on the main thread.
    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool {
        !(UTType(typeName)?.conforms(to: .svg) ?? false)
    }

    // Autosave (crash recovery) always uses the lossless project format so layers survive.
    override var autosavingFileType: String? { UTType.paintProject.identifier }

    override func makeWindowControllers() {
        addWindowController(DocumentWindowController(document: self))
    }

    // MARK: Reading / writing

    override func read(from data: Data, ofType typeName: String) throws {
        let type = UTType(typeName)
        if type == .paintProject || data.starts(with: Array("bplist".utf8)) {
            canvas = try ProjectFormat.decode(data)
        } else if type?.conforms(to: .svg) == true {
            canvas = try PaintDocument.canvas(fromSVG: data)
        } else {
            let loaded = try ImageCodec.load(data: data, typeHint: type)
            canvas = ImageCodec.canvas(from: loaded)
            sourceFrameCount = loaded.frameCount
        }
        sourceByteCount = data.count
        history.clear()
        warnedLossTypes.removeAll()
        // Revert while windows are open: drop pending tool state and redraw everything.
        if !onCanvasChange.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.windowControllers.compactMap { $0 as? DocumentWindowController }.forEach { $0.documentReloaded() }
                self.notify(nil)
            }
        }
    }

    /// Rasterises a (sanitised) SVG at its intrinsic size, bounded to 4096 px.
    static func canvas(fromSVG data: Data) throws -> Canvas {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw SVGSanitizer.SVGError.notSVG }
        let clean = try SVGSanitizer.sanitize(text)
        var (w, h) = SVGSanitizer.intrinsicSize(clean) ?? (1024, 1024)
        let s = min(1, 4096 / max(w, h))
        w = max(1, (w * s).rounded()); h = max(1, (h * s).rounded())
        let img = try AIAssistant.rasterizeSVG(clean, size: CGSize(width: w, height: h))
        let c = Canvas(width: Int(w), height: Int(h), background: nil)
        c.layers[0].draw { $0.drawUpright(img, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        return c
    }

    /// Types for which the "information loss" warning was already accepted (warn once per session).
    private var warnedLossTypes: Set<String> = []

    override func data(ofType typeName: String) throws -> Data {
        let type = UTType(typeName) ?? .png
        if type == .paintProject { return try ProjectFormat.encode(canvas) }
        let opts = ImageCodec.ExportOptions(quality: Prefs.jpegQuality, matte: Prefs.defaultBackground ?? .white)
        return try ImageCodec.export(canvas, as: type, options: opts)
    }

    override func write(to url: URL, ofType typeName: String) throws {
        // NSDocument already performs a safe save (temp file + atomic replace); keep it atomic too.
        let d = try data(ofType: typeName)
        try d.write(to: url, options: .atomic)
        sourceByteCount = d.count
    }

    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        [UTType.paintProject.identifier] + ImageCodec.preferredExportTypes.map(\.identifier)
    }

    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        UTType(typeName)?.preferredFilenameExtension ?? super.fileNameExtension(forType: typeName, saveOperation: saveOperation)
    }

    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        savePanel.isExtensionHidden = false
        return true
    }

    /// Warns before a save that would lose layers or animation frames.
    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        let type = UTType(typeName)
        let isAutosave = saveOperation == .autosaveElsewhereOperation || saveOperation == .autosaveInPlaceOperation
        var warnings: [String] = []
        if !isAutosave, type != .paintProject, !warnedLossTypes.contains(typeName) {
            if canvas.layers.count > 1 { warnings.append(tr("Les calques seront fusionnés dans le fichier enregistré. Enregistrez au format projet (.mpaint) pour les conserver.")) }
            if sourceFrameCount > 1 { warnings.append(trf("L'image d'origine contient %d images (animation ou pages). Seule la première sera enregistrée.", sourceFrameCount)) }
            if let type, !ImageCodec.formatSupportsAlpha(type), hasTransparency() {
                warnings.append(tr("Ce format ne gère pas la transparence : les zones transparentes seront remplies de blanc."))
            }
        }
        let done: (Error?) -> Void = { [weak self] err in
            completionHandler(err)
            if err == nil { self?.notify(PixelRect(x: 0, y: 0, width: 0, height: 0)) }
        }
        guard !warnings.isEmpty, let window = windowForSheet else {
            super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: done)
            return
        }
        let alert = NSAlert()
        alert.messageText = tr("Enregistrer avec perte d'informations ?")
        alert.informativeText = warnings.joined(separator: "\n\n")
        alert.addButton(withTitle: tr("Enregistrer"))
        alert.addButton(withTitle: tr("Annuler"))
        alert.beginSheetModal(for: window) { resp in
            if resp == .alertFirstButtonReturn {
                if saveOperation != .saveToOperation { self.sourceFrameCount = 1 }
                self.warnedLossTypes.insert(typeName)
                super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: done)
            } else {
                completionHandler(CocoaError(.userCancelled))
            }
        }
    }

    private func hasTransparency() -> Bool {
        guard let img = canvas.compositeImage() else { return false }
        let probe = RasterLayer(width: img.width, height: img.height, name: "p")
        probe.draw { $0.drawUpright(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height)) }
        let p = probe.pixels
        for i in stride(from: 3, to: probe.byteCount, by: 4) where p[i] < 255 { return true }
        return false
    }

    // MARK: Editing API (all mutations go through here so history stays consistent)

    private var pendingEdit: (layer: UUID, before: Data, width: Int)?

    /// Starts a pixel edit on a layer. Call `endPixelEdit` with the changed rect when done.
    func beginPixelEdit(_ layer: RasterLayer) {
        // A second begin would silently replace the first snapshot and corrupt its undo step.
        // Keep the oldest snapshot and record the whole layer at the end, so both edits form one
        // consistent undo step.
        if let e = pendingEdit, e.layer == layer.id { pendingEditNested = true; return }
        pendingEdit = (layer.id, layer.copyRegion(layer.bounds), layer.width)
        pendingEditNested = false
    }
    private var pendingEditNested = false

    var isEditing: Bool { pendingEdit != nil }

    func endPixelEdit(_ name: String, dirty: PixelRect?) {
        guard let e = pendingEdit else { return }
        pendingEdit = nil
        guard let layer = canvas.layer(id: e.layer), let dirty = pendingEditNested ? canvas.layer(id: e.layer)?.bounds : dirty else { return }
        pendingEditNested = false
        let r = dirty.intersection(layer.bounds)
        guard !r.isEmpty, layer.width == e.width else { return }
        let before = PaintDocument.crop(e.before, width: e.width, rect: r)
        let after = layer.copyRegion(r)
        guard before != after else { return }
        history.record(name, [.pixels(layer: layer.id, rect: r, before: PackedPixels(before), after: PackedPixels(after))])
        updateChangeCount(.changeDone)
        notify(r)
    }

    /// Abandons the current edit and restores the layer.
    func cancelPixelEdit() {
        guard let e = pendingEdit else { return }
        pendingEdit = nil
        if let layer = canvas.layer(id: e.layer), layer.width == e.width {
            layer.writeRegion(layer.bounds, data: e.before)
        }
        notify(nil)
    }

    static func crop(_ data: Data, width: Int, rect r: PixelRect) -> Data {
        var out = Data(count: r.width * r.height * 4)
        let rowBytes = r.width * 4
        data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                for row in 0..<r.height {
                    memcpy(dst.baseAddress! + row * rowBytes, src.baseAddress! + ((r.y + row) * width + r.x) * 4, rowBytes)
                }
            }
        }
        return out
    }

    /// Structural change (size, layers…): snapshot before/after.
    func performStructural(_ name: String, _ body: (Canvas) -> Void) {
        let before = CanvasSnapshot(canvas)
        body(canvas)
        history.record(name, [.structure(before: before, after: CanvasSnapshot(canvas))])
        updateChangeCount(.changeDone)
        notify(nil)
    }

    /// Geometry change (crop, resize, canvas size, free rotation, skew). The operation runs on
    /// shallow clones whose buffers it replaces, so the original layers keep the old pixels for
    /// undo without any copy or compression (instant even on very large images).
    func performGeometry(_ name: String, _ body: (Canvas) -> Void) {
        // Very heavy documents: an uncompressed copy would evict most of the undo history, so use
        // the compressed snapshot instead (slower, much lighter).
        if canvas.totalByteCount > history.memoryLimit / 3 { performStructural(name, body); return }
        var before = canvas.layers
        let sizeBefore = canvas.bounds, ab = canvas.activeLayerIndex
        canvas.layers = before.map { $0.shallowClone() }
        body(canvas)
        // Operation refused (size limit…): nothing changed, restore the original objects.
        if canvas.bounds == sizeBefore, zip(canvas.layers, before).allSatisfy({ $0.sharesStorage(with: $1) }) {
            canvas.layers = before; canvas.activeLayerIndex = ab
            return
        }
        // Safety: a layer the operation did not rebuild must not share its buffer with history.
        for (i, l) in canvas.layers.enumerated() where i < before.count && l.sharesStorage(with: before[i]) {
            before[i] = before[i].duplicate(keepID: true)
        }
        history.record(name, [.geometry(before: before, after: canvas.layers, sizeBefore: sizeBefore, sizeAfter: canvas.bounds,
                                        activeBefore: ab, activeAfter: canvas.activeLayerIndex)])
        updateChangeCount(.changeDone)
        notify(nil)
    }

    /// Resolution / metadata change: no pixels involved, stored as an invertible operation.
    func setImageProperties(dpi: Double, metadata: [String: String]) {
        let oldDPI = canvas.dpi, oldMeta = canvas.metadata
        guard oldDPI != dpi || oldMeta != metadata else { return }
        performInvertible(tr("Propriétés de l'image"), forward: { $0.dpi = dpi; $0.metadata = metadata },
                          backward: { $0.dpi = oldDPI; $0.metadata = oldMeta })
    }

    /// Layer-list change that does not modify pixels of surviving layers (cheap: no copies).
    func performLayerStack(_ name: String, _ body: (Canvas) -> Void) {
        let before = canvas.layers, ab = canvas.activeLayerIndex
        body(canvas)
        guard before.map(ObjectIdentifier.init) != canvas.layers.map(ObjectIdentifier.init) else { notify(nil); return }
        history.record(name, [.layerStack(before: before, after: canvas.layers, activeBefore: ab, activeAfter: canvas.activeLayerIndex)])
        updateChangeCount(.changeDone)
        notify(nil)
    }

    /// Exactly invertible operation (rotation by 90°, flip): stores the inverse, not pixels.
    func performInvertible(_ name: String, forward: @escaping (Canvas) -> Void, backward: @escaping (Canvas) -> Void) {
        forward(canvas)
        history.record(name, [.operation(forward: forward, backward: backward)])
        updateChangeCount(.changeDone)
        notify(nil)
    }

    func setLayerProperties(_ layer: RasterLayer, name: String, _ change: (RasterLayer) -> Void) {
        let before = LayerProperties(layer)
        change(layer)
        let after = LayerProperties(layer)
        guard before != after else { return }
        history.record(name, [.properties(layer: layer.id, before: before, after: after)])
        updateChangeCount(.changeDone)
        notify(nil)
    }

    func moveLayer(from: Int, to: Int) {
        let before = canvas.layers.map(\.id), ab = canvas.activeLayerIndex
        LayerOps.move(canvas, from: from, to: to)
        history.record(tr("Déplacer le calque"), [.reorder(before: before, after: canvas.layers.map(\.id), activeBefore: ab, activeAfter: canvas.activeLayerIndex)])
        updateChangeCount(.changeDone)
        notify(nil)
    }

    func undo() {
        guard pendingEdit == nil, history.undo(on: canvas) != nil else { NSSound.beep(); return }
        updateChangeCount(.changeUndone)
        notify(nil)
    }

    func redo() {
        guard pendingEdit == nil, history.redo(on: canvas) != nil else { NSSound.beep(); return }
        updateChangeCount(.changeRedone)
        notify(nil)
    }

    func notify(_ r: PixelRect?) { onCanvasChange.forEach { $0(r) } }

    private func historyChanged() {
        history.memoryLimit = Prefs.historyMemoryBytes
        history.maxEntries = Prefs.historyMaxSteps
    }

    var fileByteCount: Int? {
        if let url = fileURL, let n = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize { return n }
        return sourceByteCount
    }

    // MARK: Printing

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        guard let image = canvas.compositeImage() else { throw ImageCodec.CodecError.encodeFailed }
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        // Physical size from DPI.
        let pts = NSSize(width: Double(image.width) * 72 / canvas.dpi, height: Double(image.height) * 72 / canvas.dpi)
        let view = NSImageView(frame: NSRect(origin: .zero, size: pts))
        view.image = NSImage(cgImage: image, size: pts)
        view.imageScaling = .scaleProportionallyUpOrDown
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.printPanel.options.insert([.showsPreview, .showsPaperSize, .showsOrientation, .showsScaling])
        return op
    }
}
