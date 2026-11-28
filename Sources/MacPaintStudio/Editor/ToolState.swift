import AppKit
import PaintCore

enum Tool: String, CaseIterable {
    case pencil, brush, eraser, fill, picker, magnifier, text, shape, selectRect, selectFree

    var title: String {
        switch self {
        case .pencil: return tr("Crayon")
        case .brush: return tr("Pinceau")
        case .eraser: return tr("Gomme")
        case .fill: return tr("Pot de peinture")
        case .picker: return tr("Pipette")
        case .magnifier: return tr("Loupe")
        case .text: return tr("Texte")
        case .shape: return tr("Formes")
        case .selectRect: return tr("Sélection rectangulaire")
        case .selectFree: return tr("Sélection libre")
        }
    }

    var symbol: String {
        switch self {
        case .pencil: return "pencil"
        case .brush: return "paintbrush.pointed"
        case .eraser: return "eraser"
        case .fill: return "drop.fill"
        case .picker: return "eyedropper"
        case .magnifier: return "magnifyingglass"
        case .text: return "textformat"
        case .shape: return "square.on.circle"
        case .selectRect: return "rectangle.dashed"
        case .selectFree: return "lasso"
        }
    }

    var isSelection: Bool { self == .selectRect || self == .selectFree }
}

extension BrushKind {
    var title: String {
        switch self {
        case .pencil: return tr("Crayon")
        case .brush: return tr("Pinceau")
        case .calligraphy: return tr("Pinceau calligraphique")
        case .calligraphyInverse: return tr("Pinceau calligraphique inversé")
        case .airbrush: return tr("Aérographe")
        case .oil: return tr("Pinceau huile")
        case .crayon: return tr("Crayon pastel")
        case .marker: return tr("Marqueur")
        case .naturalPencil: return tr("Crayon naturel")
        case .watercolor: return tr("Aquarelle")
        case .eraser: return tr("Gomme")
        }
    }
    var symbol: String {
        switch self {
        case .pencil: return "pencil"
        case .brush: return "paintbrush.pointed"
        case .calligraphy: return "pencil.tip"
        case .calligraphyInverse: return "pencil.tip.crop.circle"
        case .airbrush: return "aqi.medium"
        case .oil: return "paintbrush"
        case .crayon: return "highlighter"
        case .marker: return "marker"
        case .naturalPencil: return "pencil.line"
        case .watercolor: return "drop.halffull"
        case .eraser: return "eraser"
        }
    }
    static var paintBrushes: [BrushKind] { allCases.filter { $0 != .eraser && $0 != .pencil } }
}

extension ShapeKind {
    var title: String {
        let names: [ShapeKind: String] = [
            .line: "Ligne", .curve: "Courbe", .rectangle: "Rectangle", .roundedRectangle: "Rectangle arrondi",
            .square: "Carré", .ellipse: "Ellipse", .circle: "Cercle", .triangle: "Triangle",
            .rightTriangle: "Triangle rectangle", .diamond: "Losange", .pentagon: "Pentagone", .hexagon: "Hexagone",
            .arrowRight: "Flèche droite", .arrowLeft: "Flèche gauche", .arrowUp: "Flèche haute", .arrowDown: "Flèche basse",
            .star4: "Étoile à quatre branches", .star5: "Étoile à cinq branches", .star6: "Étoile à six branches",
            .calloutRectangle: "Bulle rectangulaire", .calloutRounded: "Bulle arrondie", .calloutCloud: "Bulle de pensée",
            .heart: "Cœur", .lightning: "Éclair", .polygon: "Polygone",
        ]
        return tr(names[self] ?? rawValue)
    }
}

extension ShapeStyle {
    var title: String {
        switch self {
        case .none: return tr("Aucun")
        case .solid: return tr("Uni")
        case .dashed: return tr("Pointillés")
        case .crayon: return trc("Pastel", "brush")
        case .marker: return tr("Marqueur")
        case .watercolor: return tr("Aquarelle")
        }
    }
}

struct TextOptions: Equatable {
    var fontName: String = "Helvetica"
    var fontSize: CGFloat = 24
    var bold = false, italic = false, underline = false, strikethrough = false
    var alignment: NSTextAlignment = .left
    var opaqueBackground = false

    func font(scale: CGFloat = 1) -> NSFont {
        var f = NSFont(name: fontName, size: fontSize * scale) ?? .systemFont(ofSize: fontSize * scale)
        let fm = NSFontManager.shared
        if bold { f = fm.convert(f, toHaveTrait: .boldFontMask) }
        if italic { f = fm.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }

    func attributes(color: NSColor, scale: CGFloat = 1) -> [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle(); ps.alignment = alignment
        var a: [NSAttributedString.Key: Any] = [.font: font(scale: scale), .foregroundColor: color, .paragraphStyle: ps]
        if underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if strikethrough { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }
}

/// Tool + color settings for one document window. Observers are notified on every change.
final class ToolState {
    var tool: Tool = .pencil { didSet { if oldValue != tool { previousTool = oldValue }; notify() } }
    private(set) var previousTool: Tool = .pencil
    var brush: BrushKind = .brush { didSet { notify() } }
    var shape: ShapeKind = .rectangle { didSet { notify() } }
    var outline: ShapeStyle = .solid { didSet { notify() } }
    var shapeFill: ShapeStyle = .none { didSet { notify() } }
    var size: CGFloat = 3 { didSet { notify() } }
    var primary: RGBAColor = .black { didSet { notify() } }
    var secondary: RGBAColor = .white { didSet { notify() } }
    var recentColors: [RGBAColor] = [] { didSet { notify() } }
    var fillTolerance: Double = 0.1 { didSet { notify() } }
    var fillContiguous = true { didSet { notify() } }
    var fillSampleAllLayers = false { didSet { notify() } }
    var transparentSelection = false { didSet { notify() } }
    var antialias = Prefs.antialias { didSet { notify() } }
    var smoothing: Double = Prefs.smoothing { didSet { notify() } }
    var text = TextOptions() { didSet { notify() } }
    /// Eraser paints with the secondary color instead of making pixels transparent.
    var eraseToSecondary = false { didSet { notify() } }

    private var observers: [UUID: () -> Void] = [:]

    @discardableResult
    func observe(_ f: @escaping () -> Void) -> UUID { let id = UUID(); observers[id] = f; return id }
    private func notify() { observers.values.forEach { $0() } }

    func swapColors() { (primary, secondary) = (secondary, primary) }

    func noteUsed(_ c: RGBAColor) {
        var r = recentColors.filter { $0 != c }
        r.insert(c, at: 0)
        recentColors = Array(r.prefix(10))
    }

    static let sizes: [CGFloat] = [1, 2, 3, 5, 8, 12, 16, 24, 32, 48, 64, 96]
}

extension RGBAColor {
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    func nsColor(in space: WorkingColorSpace) -> NSColor {
        NSColor(cgColor: cgColor(in: space.cgColorSpace)) ?? nsColor
    }
    /// Converts any NSColor to the given working space.
    init(_ ns: NSColor, space: WorkingColorSpace = .sRGB) {
        let target = space == .sRGB ? NSColorSpace.sRGB : NSColorSpace.displayP3
        let c = ns.usingColorSpace(target) ?? ns.usingColorSpace(.sRGB) ?? .black
        self.init(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent), a: Double(c.alphaComponent))
    }
}

extension RGBAColor {
    /// Tool colors are expressed in sRGB; Core Graphics color-matches them into the document space.
    func cgColor(in space: WorkingColorSpace) -> CGColor { cgColor(in: space.cgColorSpace) }
}
