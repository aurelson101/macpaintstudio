import AppKit
import PaintCore

/// Contextual options for the current tool (size, tolerance, text formatting…).
final class OptionsBar: NSView {
    private unowned let state: ToolState
    private unowned let controller: DocumentWindowController
    private let stack = NSStackView()
    private var shownTool: Tool?
    private var updating = false

    init(state: ToolState, controller: DocumentWindowController) {
        self.state = state; self.controller = controller
        super.init(frame: .zero)
        stack.orientation = .horizontal; stack.spacing = 10; stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let trailing = stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        trailing.priority = .defaultHigh
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: leadingAnchor), trailing,
                                     stack.centerYAnchor.constraint(equalTo: centerYAnchor), heightAnchor.constraint(equalToConstant: 30)])
        // Narrow window: items are detached from the end instead of being clipped or widening the window.
        stack.setClippingResistancePriority(.defaultLow, for: .horizontal)
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        clipsToBounds = true
        state.observe { [weak self] in self?.refreshIfNeeded() }
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refreshIfNeeded() {
        guard !updating else { return }
        if shownTool != state.tool { rebuild() } else { rebuild(keepTool: true) }
    }

    private func label(_ s: String, bold: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = bold ? .boldSystemFont(ofSize: 11) : .systemFont(ofSize: 11)
        return l
    }

    private func slider(_ value: Double, _ min: Double, _ max: Double, width: CGFloat = 110, title: String, _ f: @escaping (Double) -> Void) -> NSView {
        let s = ClosureSlider(value: value, min: min, max: max) { [weak self] v in self?.updating = true; f(v); self?.updating = false }
        s.controlSize = .small
        s.widthAnchor.constraint(equalToConstant: width).isActive = true
        s.setAccessibilityLabel(title)
        return hstack([label(title), s], spacing: 4)
    }

    private func check(_ title: String, _ on: Bool, _ f: @escaping (Bool) -> Void) -> NSButton {
        let b = ClosureCheckbox(title: title, on: on) { [weak self] v in self?.updating = true; f(v); self?.updating = false }
        b.controlSize = .small; b.font = .systemFont(ofSize: 11)
        return b
    }

    private func rebuild(keepTool: Bool = false) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        shownTool = state.tool
        let s = state
        var items: [NSView] = [label(s.tool == .brush ? s.brush.title : (s.tool == .shape ? s.shape.title : s.tool.title), bold: true)]
        let sizeLabel = label("\(Int(s.size)) px")
        let sizeSlider = slider(Double(s.size), 1, 200, title: tr("Taille")) { v in
            s.size = CGFloat(v.rounded()); sizeLabel.stringValue = "\(Int(v.rounded())) px"
        }
        let tolLabel = label("\(Int(s.fillTolerance * 100)) %")
        switch s.tool {
        case .pencil:
            items += [sizeSlider, sizeLabel, slider(s.primary.a * 100, 1, 100, width: 80, title: tr("Opacité")) { s.primary = s.primary.withAlpha($0 / 100) }]
        case .brush:
            items += [sizeSlider, sizeLabel,
                      slider(s.primary.a * 100, 1, 100, width: 80, title: tr("Opacité")) { s.primary = s.primary.withAlpha($0 / 100) },
                      slider(s.smoothing * 100, 0, 90, width: 80, title: tr("Lissage")) { s.smoothing = $0 / 100 },
                      check(tr("Anticrénelage"), s.antialias) { s.antialias = $0 }]
        case .eraser:
            items += [sizeSlider, sizeLabel, check(tr("Effacer avec la couleur 2"), s.eraseToSecondary) { s.eraseToSecondary = $0 }]
        case .fill:
            items += [slider(s.fillTolerance * 100, 0, 100, title: tr("Tolérance")) { v in
                          s.fillTolerance = v / 100; tolLabel.stringValue = "\(Int(v.rounded())) %" },
                      tolLabel,
                      check(tr("Contigu"), s.fillContiguous) { s.fillContiguous = $0 },
                      check(tr("Échantillonner tous les calques"), s.fillSampleAllLayers) { s.fillSampleAllLayers = $0 },
                      check(tr("Bords lissés"), s.antialias) { s.antialias = $0 }]
        case .text:
            items += textControls()
        case .shape:
            items += [sizeSlider, sizeLabel, check(tr("Anticrénelage"), s.antialias) { s.antialias = $0 },
                      label(tr("Maj : proportions · Option : depuis le centre · Entrée : valider · Échap : annuler"))]
        case .selectRect, .selectFree:
            let c = controller
            items += [check(tr("Sélection transparente"), s.transparentSelection) { s.transparentSelection = $0 },
                      ActionButton(symbolName: "rotate.right", title: tr("Rotation à droite de 90°")) { c.rotate90(nil) },
                      ActionButton(symbolName: "arrow.left.and.right.righttriangle.left.righttriangle.right", title: tr("Retourner horizontalement")) { c.flipHorizontal(nil) },
                      ActionButton(symbolName: "arrow.up.and.down.righttriangle.up.righttriangle.down", title: tr("Retourner verticalement")) { c.flipVertical(nil) },
                      ActionButton(symbolName: "crop", title: tr("Rogner")) { c.cropToSelection(nil) },
                      label(tr("Option-glisser : dupliquer · ⌘-glisser : exporter vers une autre app"))]
        case .picker:
            let c = controller
            items.append(label(tr("Clic : couleur 1 · Clic droit : couleur 2")))
            items.append(ActionButton(symbolName: "eyedropper.halffull", title: tr("Pipette d'écran…")) { c.sampleScreenColor(nil) })
        case .magnifier:
            items.append(label(tr("Clic : zoom avant · Clic droit ou Option-clic : zoom arrière")))
        }
        // The tool name and the first controls stay; later items (hints, extra options) go first when space runs out.
        var hints: [String] = []
        for (i, v) in items.enumerated() {
            stack.addArrangedSubview(v)
            if i > 0 {
                let p = max(1, 999 - Float(i) * 20)
                stack.setVisibilityPriority(NSStackView.VisibilityPriority(rawValue: p), for: v)
            }
            if let l = v as? NSTextField, i > 0, l.stringValue.count > 20 { hints.append(l.stringValue) }
        }
        toolTip = hints.isEmpty ? nil : hints.joined(separator: "\n")
    }

    private func textControls() -> [NSView] {
        let s = state
        let fonts = NSFontManager.shared.availableFontFamilies
        let fontPopup = ActionPopUp(items: fonts.map { ($0, nil) }) { [weak self] i in self?.updating = true; s.text.fontName = fonts[i]; self?.updating = false }
        let family = NSFont(name: s.text.fontName, size: 12)?.familyName ?? s.text.fontName
        fontPopup.selectItem(withTitle: family)
        if fontPopup.indexOfSelectedItem < 0 { fontPopup.selectItem(at: fonts.firstIndex(of: "Helvetica") ?? 0) }
        fontPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
        let sizes: [CGFloat] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72, 96, 144]
        let sizePopup = ActionPopUp(items: sizes.map { ("\(Int($0))", nil) }) { [weak self] i in self?.updating = true; s.text.fontSize = sizes[i]; self?.updating = false }
        sizePopup.selectItem(withTitle: "\(Int(s.text.fontSize))")
        func toggle(_ sym: String, _ title: String, _ on: Bool, _ f: @escaping (Bool) -> Void) -> NSButton {
            let b = ActionButton(symbolName: sym, title: title, toggle: true) { }
            b.state = on ? .on : .off
            b.isToolSelected = on
            b.handler = { [weak b, weak self] in guard let b else { return }; self?.updating = true; f(b.state == .on); b.isToolSelected = b.state == .on; self?.updating = false }
            return b
        }
        let align = NSSegmentedControl(images: [symbol("text.alignleft")!, symbol("text.aligncenter")!, symbol("text.alignright")!],
                                       trackingMode: .selectOne, target: nil, action: nil)
        align.controlSize = .small
        align.selectedSegment = s.text.alignment == .center ? 1 : (s.text.alignment == .right ? 2 : 0)
        let alignTarget = ClosureTarget { [weak self, weak align] in
            guard let a = align else { return }
            self?.updating = true
            s.text.alignment = [NSTextAlignment.left, .center, .right][a.selectedSegment]
            self?.updating = false
        }
        align.target = alignTarget; align.action = #selector(ClosureTarget.fire)
        objc_setAssociatedObject(align, "t", alignTarget, .OBJC_ASSOCIATION_RETAIN)
        return [fontPopup, sizePopup,
                toggle("bold", tr("Gras"), s.text.bold) { s.text.bold = $0 },
                toggle("italic", tr("Italique"), s.text.italic) { s.text.italic = $0 },
                toggle("underline", tr("Souligné"), s.text.underline) { s.text.underline = $0 },
                toggle("strikethrough", tr("Barré"), s.text.strikethrough) { s.text.strikethrough = $0 },
                align,
                check(tr("Fond opaque (couleur 2)"), s.text.opaqueBackground) { s.text.opaqueBackground = $0 },
                label(tr("Esc ou clic à l'extérieur : valider"))]
    }
}

final class ClosureSlider: NSSlider {
    private var handler: ((Double) -> Void)?
    convenience init(value: Double, min: Double, max: Double, handler: @escaping (Double) -> Void) {
        self.init(value: value, minValue: min, maxValue: max, target: nil, action: nil)
        self.handler = handler
        target = self; action = #selector(fire); isContinuous = true
    }
    @objc private func fire() { handler?(doubleValue) }
}

final class ClosureCheckbox: NSButton {
    private var handler: ((Bool) -> Void)?
    convenience init(title: String, on: Bool, handler: @escaping (Bool) -> Void) {
        self.init(checkboxWithTitle: title, target: nil, action: nil)
        self.handler = handler
        state = on ? .on : .off
        target = self; action = #selector(fire)
    }
    @objc private func fire() { handler?(state == .on) }
}

final class ClosureTarget: NSObject {
    let f: () -> Void
    init(_ f: @escaping () -> Void) { self.f = f }
    @objc func fire() { f() }
}
