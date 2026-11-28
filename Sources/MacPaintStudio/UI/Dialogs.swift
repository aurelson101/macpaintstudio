import AppKit
import PaintCore
import SwiftUI

/// Hosts a SwiftUI view as a sheet on a window.
final class SheetPresenter {
    /// `preferredSize`: initial content size of a resizable sheet (default: its fitting size).
    static func present<V: View>(on window: NSWindow, resizable: Bool = false, preferredSize: NSSize? = nil,
                                 _ build: (@escaping () -> Void) -> V) {
        let sheet = NSWindow(contentRect: .zero, styleMask: resizable ? [.titled, .resizable] : [.titled], backing: .buffered, defer: true)
        let close = { [weak window, weak sheet] in
            guard let window, let sheet else { return }
            window.endSheet(sheet)
        }
        let host = NSHostingController(rootView: build(close).padding(20).frame(minWidth: 340))
        if resizable { host.sizingOptions = [.minSize] }
        sheet.contentViewController = host
        if resizable {
            // Never larger than the parent window; the user can resize within it.
            let maxSize = NSSize(width: max(420, window.frame.width - 40), height: max(260, window.frame.height - 60))
            sheet.contentMaxSize = maxSize
            let size = preferredSize ?? host.sizeThatFits(in: maxSize)
            sheet.setContentSize(NSSize(width: min(maxSize.width, size.width), height: min(maxSize.height, size.height)))
        }
        window.beginSheet(sheet)
    }
}

// MARK: Resize & skew

struct ResizeDialog: View {
    let width: Int, height: Int
    let onApply: (Int, Int, Resampling, Double, Double) -> Void
    let close: () -> Void
    @StateObject private var byPercent = VState(true)
    @StateObject private var w = VState<Double>(100)
    @StateObject private var h = VState<Double>(100)
    @StateObject private var keepRatio = VState(true)
    @StateObject private var resampling = VState<Resampling>(.high)
    @StateObject private var skewH = VState<Double>(0)
    @StateObject private var skewV = VState<Double>(0)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Redimensionner et incliner")).font(.headline)
            Picker(tr("Par"), selection: $byPercent.value) {
                Text(tr("Pourcentage")).tag(true); Text(tr("Pixels")).tag(false)
            }.pickerStyle(.segmented).onChange(of: byPercent.value) { p in
                if p { w.value = 100; h.value = 100 } else { w.value = Double(width); h.value = Double(height) }
            }
            Grid(alignment: .leading) {
                GridRow {
                    Text(tr("Horizontal"))
                    TextField("", value: $w.value, format: .number).frame(width: 90).onChange(of: w.value) { v in
                        if keepRatio.value { h.value = byPercent.value ? v : (v * Double(height) / Double(width)).rounded() }
                    }
                    Text(byPercent.value ? "%" : "px")
                }
                GridRow {
                    Text(tr("Vertical"))
                    TextField("", value: $h.value, format: .number).frame(width: 90).disabled(keepRatio.value)
                    Text(byPercent.value ? "%" : "px")
                }
            }
            Toggle(tr("Conserver les proportions"), isOn: $keepRatio.value)
            Picker(tr("Rééchantillonnage"), selection: $resampling.value) {
                Text(tr("Plus proche voisin (pixel art)")).tag(Resampling.nearest)
                Text(tr("Bilinéaire")).tag(Resampling.bilinear)
                Text(tr("Haute qualité")).tag(Resampling.high)
            }
            Divider()
            Text(tr("Incliner (degrés)")).font(.subheadline)
            HStack {
                Text(tr("Horizontal")); TextField("", value: $skewH.value, format: .number).frame(width: 60)
                Text(tr("Vertical")); TextField("", value: $skewV.value, format: .number).frame(width: 60)
            }
            Text(trf("Taille actuelle : %d × %d px", width, height)).font(.caption).foregroundColor(.secondary)
            HStack {
                Spacer()
                Button(tr("Annuler")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("OK")) {
                    let nw = byPercent.value ? Int((Double(width) * w.value / 100).rounded()) : Int(w.value)
                    let nh = byPercent.value ? Int((Double(height) * h.value / 100).rounded()) : Int(h.value)
                    close()
                    onApply(max(1, min(ImageCodec.maxDimension, nw)), max(1, min(ImageCodec.maxDimension, nh)), resampling.value,
                            max(-89, min(89, skewH.value)), max(-89, min(89, skewV.value)))
                }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: Canvas size

struct CanvasSizeDialog: View {
    let width: Int, height: Int
    let onApply: (Int, Int, CanvasAnchor) -> Void
    let close: () -> Void
    @StateObject private var w: VState<Int>
    @StateObject private var h: VState<Int>
    @StateObject private var anchor = VState(CanvasAnchor.topLeft)

    init(width: Int, height: Int, onApply: @escaping (Int, Int, CanvasAnchor) -> Void, close: @escaping () -> Void) {
        self.width = width; self.height = height; self.onApply = onApply; self.close = close
        _w = StateObject(wrappedValue: VState(width)); _h = StateObject(wrappedValue: VState(height))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Taille du canevas")).font(.headline)
            Text(tr("Agrandit ou réduit la zone de dessin sans modifier les pixels existants.")).font(.caption).foregroundColor(.secondary)
            HStack {
                Text(tr("Largeur")); TextField("", value: $w.value, format: .number).frame(width: 80)
                Text(tr("Hauteur")); TextField("", value: $h.value, format: .number).frame(width: 80)
                Text("px")
            }
            Text(tr("Ancrage")).font(.subheadline)
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(0..<3) { r in
                    GridRow {
                        ForEach(0..<3) { c in
                            let a = CanvasAnchor(rawValue: r * 3 + c)!
                            Button { anchor.value = a } label: {
                                Image(systemName: anchor.value == a ? "circle.fill" : "circle").frame(width: 24, height: 24)
                            }.buttonStyle(.bordered)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(tr("Annuler")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("OK")) {
                    close()
                    onApply(max(1, min(ImageCodec.maxDimension, w.value)), max(1, min(ImageCodec.maxDimension, h.value)), anchor.value)
                }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: Custom rotation

struct RotateDialog: View {
    let onApply: (Double) -> Void
    let close: () -> Void
    @StateObject private var degrees = VState<Double>(15)
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Rotation personnalisée")).font(.headline)
            HStack {
                Slider(value: $degrees.value, in: -180...180)
                TextField("", value: $degrees.value, format: .number).frame(width: 60)
                Text("°")
            }
            Text(tr("Sens horaire. La zone de dessin est agrandie pour contenir l'image.")).font(.caption).foregroundColor(.secondary)
            HStack {
                Spacer()
                Button(tr("Annuler")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("OK")) { close(); onApply(degrees.value) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: Image properties

struct PropertiesDialog: View {
    let width: Int, height: Int, layers: Int, colorSpace: String, fileSize: String
    @StateObject var dpi: VState<Double>
    @StateObject var author: VState<String>
    @StateObject var comment: VState<String>
    let onApply: (Double, String, String) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Propriétés de l'image")).font(.headline)
            Grid(alignment: .leading, verticalSpacing: 6) {
                GridRow { Text(tr("Dimensions")); Text("\(width) × \(height) px") }
                GridRow { Text(tr("Calques")); Text("\(layers)") }
                GridRow { Text(tr("Espace colorimétrique")); Text(colorSpace) }
                GridRow { Text(tr("Taille du fichier")); Text(fileSize) }
                GridRow {
                    Text(tr("Résolution"))
                    HStack { TextField("", value: $dpi.value, format: .number).frame(width: 70); Text("PPP (DPI)") }
                }
                GridRow { Text(tr("Taille d'impression")); Text(String(format: "%.1f × %.1f cm", Double(width) / dpi.value * 2.54, Double(height) / dpi.value * 2.54)) }
                GridRow { Text(tr("Auteur")); TextField("", text: $author.value).frame(width: 200) }
                GridRow { Text(tr("Commentaire")); TextField("", text: $comment.value).frame(width: 200) }
            }
            HStack {
                Spacer()
                Button(tr("Annuler")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("OK")) { close(); onApply(max(1, min(10000, dpi.value)), author.value, comment.value) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: New image with dimensions

struct NewImageDialog: View {
    let onCreate: (Int, Int, Bool) -> Void
    let close: () -> Void
    @StateObject private var w = VState(Prefs.defaultSize.0)
    @StateObject private var h = VState(Prefs.defaultSize.1)
    @StateObject private var transparent = VState(Prefs.defaultBackground == nil)
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Nouvelle image")).font(.headline)
            HStack {
                Text(tr("Largeur")); TextField("", value: $w.value, format: .number).frame(width: 80)
                Text(tr("Hauteur")); TextField("", value: $h.value, format: .number).frame(width: 80)
                Text("px")
            }
            Toggle(tr("Fond transparent"), isOn: $transparent.value)
            HStack {
                Spacer()
                Button(tr("Annuler")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("Créer")) { close(); onCreate(max(1, min(ImageCodec.maxDimension, w.value)), max(1, min(ImageCodec.maxDimension, h.value)), transparent.value) }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: Color editor (RGB / RGBA / HEX / HSV / HSL)

final class ColorEditorModel: ObservableObject {
    @Published var color: RGBAColor
    init(_ c: RGBAColor) { color = c }
}

struct ColorEditor: View {
    @ObservedObject var model: ColorEditorModel
    let onApply: (RGBAColor, Bool, Bool) -> Void   // color, toSecondary, addToCustom
    let close: () -> Void
    @StateObject private var hex = VState("")
    @StateObject private var target = VState(0)

    private func binding(_ get: @escaping (RGBAColor) -> Double, _ set: @escaping (inout RGBAColor, Double) -> Void) -> Binding<Double> {
        Binding(get: { get(model.color) }, set: { v in var c = model.color; set(&c, v); model.color = c; hex.value = c.hexString(includeAlpha: c.a < 1) })
    }

    var body: some View {
        let c = model.color
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Modifier les couleurs")).font(.headline)
            HStack(alignment: .top, spacing: 16) {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: c.nsColor)).frame(width: 70, height: 70)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary))
                VStack(alignment: .leading) {
                    HStack { Text("HEX"); TextField("#RRGGBB", text: $hex.value).frame(width: 110).onSubmit { if let n = RGBAColor(hex: hex.value) { model.color = n } } }
                    Button(tr("Sélecteur de couleurs du système…")) {
                        let p = NSColorPanel.shared
                        p.showsAlpha = true
                        p.color = model.color.nsColor
                        p.makeKeyAndOrderFront(nil)
                        ColorPanelBridge.shared.onChange = { ns in model.color = RGBAColor(ns); hex.value = model.color.hexString() }
                    }
                }
            }
            GroupBox("RGBA") {
                channel("R", binding({ $0.r * 255 }, { $0.r = $1 / 255 }), 255)
                channel("G", binding({ $0.g * 255 }, { $0.g = $1 / 255 }), 255)
                channel("B", binding({ $0.b * 255 }, { $0.b = $1 / 255 }), 255)
                channel("A", binding({ $0.a * 255 }, { $0.a = $1 / 255 }), 255)
            }
            GroupBox("HSV") {
                channel("H", binding({ $0.hsv.h }, { c, v in let o = c.hsv; c = RGBAColor(h: v, s: o.s, v: o.v, a: c.a) }), 360)
                channel("S", binding({ $0.hsv.s * 100 }, { c, v in let o = c.hsv; c = RGBAColor(h: o.h, s: v / 100, v: o.v, a: c.a) }), 100)
                channel("V", binding({ $0.hsv.v * 100 }, { c, v in let o = c.hsv; c = RGBAColor(h: o.h, s: o.s, v: v / 100, a: c.a) }), 100)
            }
            GroupBox("HSL") {
                channel("H", binding({ $0.hsl.h }, { c, v in let o = c.hsl; c = RGBAColor(h: v, s: o.s, l: o.l, a: c.a) }), 360)
                channel("S", binding({ $0.hsl.s * 100 }, { c, v in let o = c.hsl; c = RGBAColor(h: o.h, s: v / 100, l: o.l, a: c.a) }), 100)
                channel("L", binding({ $0.hsl.l * 100 }, { c, v in let o = c.hsl; c = RGBAColor(h: o.h, s: o.s, l: v / 100, a: c.a) }), 100)
            }
            Picker(tr("Appliquer à"), selection: $target.value) { Text(tr("Couleur 1")).tag(0); Text(tr("Couleur 2")).tag(1) }.pickerStyle(.segmented)
            HStack {
                Button(tr("Ajouter aux couleurs personnalisées")) { onApply(model.color, target.value == 1, true) }
                Spacer()
                Button(tr("Annuler")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("OK")) { onApply(model.color, target.value == 1, false); close() }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 420)
        .onAppear { hex.value = model.color.hexString(includeAlpha: model.color.a < 1) }
    }

    private func channel(_ name: String, _ v: Binding<Double>, _ max: Double) -> some View {
        HStack {
            Text(name).frame(width: 16)
            Slider(value: v, in: 0...max)
            TextField("", value: Binding(get: { v.wrappedValue.rounded() }, set: { v.wrappedValue = Swift.min(max, Swift.max(0, $0)) }), format: .number)
                .frame(width: 50)
        }
    }
}

/// Bridges NSColorPanel changes into SwiftUI.
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()
    var onChange: ((NSColor) -> Void)?
    override init() {
        super.init()
        NSColorPanel.shared.setTarget(self)
        NSColorPanel.shared.setAction(#selector(changed(_:)))
    }
    @objc func changed(_ p: NSColorPanel) { onChange?(p.color) }
}

/// Observable box used instead of `@State`: SwiftUI's `@State` is a compiler macro whose
/// plugin ships only with Xcode, and this project must build with the Command Line Tools.
final class VState<T>: ObservableObject {
    @Published var value: T
    init(_ v: T) { value = v }
}
