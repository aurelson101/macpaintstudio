import AppKit
import PaintCore

/// Bottom bar: cursor position, selection size, image size, file size, zoom, progress.
final class StatusBar: NSView {
    private let cursorLabel = NSTextField(labelWithString: "")
    private let selectionLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let fileLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "100 %")
    private let zoomSlider = NSSlider(value: 0, minValue: -3, maxValue: 5, target: nil, action: nil)
    let progress = NSProgressIndicator()
    let cancelButton = NSButton()
    var onZoomSlider: ((CGFloat) -> Void)?
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    var onZoomMenu: ((NSView) -> Void)?
    var onCancelOperation: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (l, sym, desc) in [(cursorLabel, "cursorarrow", tr("Position du curseur")), (selectionLabel, "rectangle.dashed", tr("Taille de la sélection")),
                               (sizeLabel, "photo", tr("Dimensions de l'image")), (fileLabel, "doc", tr("Taille du fichier"))] {
            l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            l.setAccessibilityLabel(desc)
            _ = sym
        }
        messageLabel.font = .systemFont(ofSize: 11); messageLabel.textColor = .secondaryLabelColor
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        zoomLabel.alignment = .right
        zoomLabel.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let zoomTarget = ClosureTarget { [weak self] in
            guard let self else { return }
            self.onZoomSlider?(pow(2, CGFloat(self.zoomSlider.doubleValue)))
        }
        zoomSlider.target = zoomTarget; zoomSlider.action = #selector(ClosureTarget.fire)
        objc_setAssociatedObject(zoomSlider, "t", zoomTarget, .OBJC_ASSOCIATION_RETAIN)
        zoomSlider.controlSize = .small
        zoomSlider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        zoomSlider.setAccessibilityLabel(tr("Niveau de zoom"))
        progress.style = .bar; progress.isIndeterminate = true; progress.controlSize = .small
        progress.widthAnchor.constraint(equalToConstant: 100).isActive = true
        progress.isHidden = true
        cancelButton.bezelStyle = .inline; cancelButton.title = tr("Annuler"); cancelButton.controlSize = .small
        cancelButton.isHidden = true
        let cancelTarget = ClosureTarget { [weak self] in self?.onCancelOperation?() }
        cancelButton.target = cancelTarget; cancelButton.action = #selector(ClosureTarget.fire)
        objc_setAssociatedObject(cancelButton, "t", cancelTarget, .OBJC_ASSOCIATION_RETAIN)

        let minus = ActionButton(symbolName: "minus.magnifyingglass", title: tr("Zoom arrière")) { [weak self] in self?.onZoomOut?() }
        let plus = ActionButton(symbolName: "plus.magnifyingglass", title: tr("Zoom avant")) { [weak self] in self?.onZoomIn?() }
        let zoomMenuBtn = ActionButton(symbolName: "chevron.up.chevron.down", title: tr("Niveaux de zoom")) { }
        zoomMenuBtn.handler = { [weak self, weak zoomMenuBtn] in if let b = zoomMenuBtn { self?.onZoomMenu?(b) } }

        func item(_ sym: String, _ l: NSTextField) -> NSView {
            let iv = NSImageView(image: symbol(sym, size: 11)!)
            iv.contentTintColor = .secondaryLabelColor
            return hstack([iv, l], spacing: 3)
        }
        let s = hstack([item("cursorarrow", cursorLabel), item("rectangle.dashed", selectionLabel), item("photo", sizeLabel),
                        item("doc", fileLabel), messageLabel, NSView(), progress, cancelButton, zoomLabel, zoomMenuBtn, minus, zoomSlider, plus], spacing: 12)
        s.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: leadingAnchor), s.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     s.centerYAnchor.constraint(equalTo: centerYAnchor), heightAnchor.constraint(equalToConstant: 26)])
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(tr("Barre d'état"))
    }
    required init?(coder: NSCoder) { fatalError() }

    func setCursor(_ p: (Int, Int)?) { cursorLabel.stringValue = p.map { "\($0.0), \($0.1) px" } ?? "" }
    func setSelection(_ s: CGSize?) { selectionLabel.stringValue = s.map { "\(Int($0.width.rounded())) × \(Int($0.height.rounded())) px" } ?? "" }
    func setImageSize(_ w: Int, _ h: Int) { sizeLabel.stringValue = "\(w) × \(h) px" }
    func setFileSize(_ bytes: Int?) {
        fileLabel.stringValue = bytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
    }
    func setMessage(_ m: String) { messageLabel.stringValue = m }
    func setZoom(_ z: CGFloat) {
        zoomLabel.stringValue = "\(Int((z * 100).rounded())) %"
        zoomSlider.doubleValue = Double(log2(z))
    }
    func setBusy(_ busy: Bool, cancellable: Bool = false) {
        progress.isHidden = !busy; cancelButton.isHidden = !(busy && cancellable)
        if busy { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); dirtyRect.fill()
        NSColor.separatorColor.setFill(); NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}
