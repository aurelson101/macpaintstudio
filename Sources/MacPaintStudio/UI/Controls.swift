import AppKit
import PaintCore

func symbol(_ name: String, size: CGFloat = 15, label: String? = nil) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
    let img = NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(cfg)
        ?? NSImage(systemSymbolName: "questionmark.square", accessibilityDescription: label)
    return img
}

/// Closure-based button.
final class ActionButton: NSButton {
    var handler: (() -> Void)?
    convenience init(symbolName: String, title: String, big: Bool = false, toggle: Bool = false, handler: @escaping () -> Void) {
        self.init(frame: .zero)
        self.handler = handler
        image = symbol(symbolName, size: big ? 22 : 14, label: title)
        toolTip = title
        setAccessibilityLabel(title)
        bezelStyle = .regularSquare
        isBordered = false
        setButtonType(toggle ? .pushOnPushOff : .momentaryChange)
        if big {
            self.title = title
            imagePosition = .imageAbove
            font = .systemFont(ofSize: 10)
        } else {
            self.title = ""
            imagePosition = .imageOnly
        }
        target = self
        action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: big ? 44 : 24).isActive = true
        heightAnchor.constraint(equalToConstant: big ? 50 : 24).isActive = true
        wantsLayer = true
        layer?.cornerRadius = 4
    }
    @objc private func fire() { handler?() }

    var isToolSelected: Bool = false {
        didSet { layer?.backgroundColor = isToolSelected ? NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor : nil }
    }
}

/// Closure-based popup button.
final class ActionPopUp: NSPopUpButton {
    var handler: ((Int) -> Void)?
    convenience init(items: [(String, NSImage?)], pullsDown: Bool = false, handler: @escaping (Int) -> Void) {
        self.init(frame: .zero, pullsDown: pullsDown)
        self.handler = handler
        for (t, img) in items { addItem(withTitle: t); lastItem?.image = img }
        target = self; action = #selector(fire)
        controlSize = .small
        font = .systemFont(ofSize: 11)
    }
    @objc private func fire() { handler?(indexOfSelectedItem) }
}

/// A group in the ribbon: content on top, caption at the bottom, separator on the right.
/// When space runs out the group collapses into one button that shows the full content in a popover
/// (like the Windows ribbon), so no command is ever hidden.
final class RibbonGroup: NSView, NSPopoverDelegate {
    let title: String
    private let content: NSView
    private let label: NSTextField
    private let collapsedButton: ActionButton
    private var contentConstraints: [NSLayoutConstraint] = []
    private var popover: NSPopover?
    /// Width of the expanded group, measured once its content is laid out.
    private(set) lazy var expandedWidth: CGFloat = fittingSize.width
    static let collapsedWidth: CGFloat = 70

    init(title: String, symbolName: String, content: NSView) {
        self.title = title
        self.content = content
        label = NSTextField(labelWithString: title)
        collapsedButton = ActionButton(symbolName: symbolName, title: title, big: true) { }
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let sep = NSBox(); sep.boxType = .separator
        collapsedButton.title = ""
        collapsedButton.image = symbol(symbolName, size: 24, label: title)
        collapsedButton.imagePosition = .imageOnly
        collapsedButton.toolTip = trf("%@ (afficher le groupe)", title)
        collapsedButton.handler = { [weak self] in self?.showPopover() }
        collapsedButton.isHidden = true
        [content, label, sep, collapsedButton].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; addSubview($0) }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor), label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            sep.trailingAnchor.constraint(equalTo: trailingAnchor), sep.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            sep.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6), sep.widthAnchor.constraint(equalToConstant: 1),
            collapsedButton.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            collapsedButton.widthAnchor.constraint(equalToConstant: 52),
            collapsedButton.centerXAnchor.constraint(equalTo: centerXAnchor, constant: -1),
        ])
        attachContent()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func attachContent() {
        content.removeFromSuperview()
        addSubview(content)
        contentConstraints = [
            content.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            content.bottomAnchor.constraint(lessThanOrEqualTo: label.topAnchor, constant: -2),
        ]
        NSLayoutConstraint.activate(contentConstraints)
    }

    private var collapsedWidthConstraint: NSLayoutConstraint?

    var isCollapsed = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            if isCollapsed {
                _ = expandedWidth   // measure before the content leaves
                NSLayoutConstraint.deactivate(contentConstraints)
                content.removeFromSuperview()
                collapsedButton.isHidden = false
                collapsedWidthConstraint = widthAnchor.constraint(equalToConstant: Self.collapsedWidth)
                collapsedWidthConstraint?.isActive = true
            } else {
                popover?.delegate = nil; popover?.close(); popover = nil
                collapsedWidthConstraint?.isActive = false
                collapsedButton.isHidden = true
                attachContent()
            }
        }
    }

    func showPopover() {
        if let p = popover, p.isShown { p.close(); return }
        let host = NSView()
        content.removeFromSuperview()
        host.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: host.topAnchor, constant: 10),
            content.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -10),
            content.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -10),
        ])
        let vc = NSViewController(); vc.view = host
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient
        p.delegate = self
        popover = p
        p.show(relativeTo: collapsedButton.bounds, of: collapsedButton, preferredEdge: .maxY)
    }

    func popoverDidClose(_ notification: Notification) {
        // The content goes back to the group only when it is expanded again.
        popover = nil
    }

    /// Closes the popover after a command was picked (tool, shape…).
    func dismissPopover() { popover?.close() }
}

func hstack(_ views: [NSView], spacing: CGFloat = 2) -> NSStackView {
    let s = NSStackView(views: views); s.orientation = .horizontal; s.spacing = spacing; s.alignment = .centerY; return s
}

func vstack(_ views: [NSView], spacing: CGFloat = 2, alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
    let s = NSStackView(views: views); s.orientation = .vertical; s.spacing = spacing; s.alignment = alignment; return s
}

/// A color swatch: left click → primary, right click → secondary.
final class SwatchView: NSView {
    var color: RGBAColor? { didSet { needsDisplay = true; setAccessibilityValue(color?.hexString()) } }
    var onPick: ((RGBAColor, Bool) -> Void)?
    var selected = false { didSet { needsDisplay = true } }
    let side: CGFloat

    init(side: CGFloat = 18) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: side).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
        setAccessibilityRole(.button)
        setAccessibilityLabel(tr("Couleur"))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        if let c = color {
            if c.a < 1 { drawChecker(r) }
            c.nsColor.setFill(); r.fill()
        } else {
            NSColor.controlBackgroundColor.setFill(); r.fill()
        }
        (selected ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        let p = NSBezierPath(rect: r); p.lineWidth = selected ? 2 : 1; p.stroke()
    }

    private func drawChecker(_ r: NSRect) {
        NSColor.white.setFill(); r.fill()
        NSColor.lightGray.setFill()
        let s: CGFloat = 4
        var y = r.minY
        var row = 0
        while y < r.maxY {
            var x = r.minX + (row % 2 == 0 ? 0 : s)
            while x < r.maxX { NSRect(x: x, y: y, width: s, height: s).intersection(r).fill(); x += s * 2 }
            y += s; row += 1
        }
    }

    override func mouseDown(with event: NSEvent) { if let c = color { onPick?(c, event.modifierFlags.contains(.control)) } }
    override func rightMouseDown(with event: NSEvent) { if let c = color { onPick?(c, true) } }
    override func accessibilityPerformPress() -> Bool { if let c = color { onPick?(c, false) }; return true }
}

/// Large "Color 1 / Color 2" selector.
final class ColorSlotView: NSView {
    let swatch = SwatchView(side: 30)
    let label: NSTextField
    var onClick: (() -> Void)?
    var isActive = false { didSet { swatch.selected = isActive } }

    init(title: String) {
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: 10); label.alignment = .center
        let s = vstack([swatch, label], spacing: 2, alignment: .centerX)
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([s.topAnchor.constraint(equalTo: topAnchor), s.bottomAnchor.constraint(equalTo: bottomAnchor),
                                     s.leadingAnchor.constraint(equalTo: leadingAnchor), s.trailingAnchor.constraint(equalTo: trailingAnchor)])
        swatch.onPick = { [weak self] _, _ in self?.onClick?() }
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) { onClick?() }
}
