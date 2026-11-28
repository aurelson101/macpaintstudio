import AppKit
import PaintCore
import UniformTypeIdentifiers

enum InterfaceMode: String, CaseIterable { case paint, mac }
enum ThemeChoice: String, CaseIterable { case system, light, dark }

extension Notification.Name {
    static let preferencesChanged = Notification.Name("MPSPreferencesChanged")
}

/// User preferences, stored in the standard macOS user defaults domain.
enum Prefs {
    static let d = UserDefaults.standard

    enum Key {
        static let theme = "theme", interfaceMode = "interfaceMode", language = "language"
        static let defaultWidth = "defaultWidth", defaultHeight = "defaultHeight", defaultBackground = "defaultBackground"
        static let preferredFormat = "preferredFormat", jpegQuality = "jpegQuality", defaultDPI = "defaultDPI"
        static let antialias = "antialias", initialZoom = "initialZoom", historyMemoryMB = "historyMemoryMB"
        static let historyMaxSteps = "historyMaxSteps", autosaveRecovery = "autosaveRecovery", recentCount = "recentCount"
        static let hardwareAcceleration = "hardwareAcceleration", aiEnabled = "aiEnabled"
        static let windowsShortcuts = "windowsShortcuts", pixelPerfect = "pixelPerfect", checkerSize = "checkerSize"
        static let checkerDark = "checkerDark", showRulers = "showRulers", showGrid = "showGrid", showStatusBar = "showStatusBar"
        static let toolShortcuts = "toolShortcuts", customColors = "customColors", smoothing = "smoothing"
    }

    static let defaultToolShortcuts: [String: String] = [
        "pencil": "p", "brush": "b", "fill": "f", "text": "t", "eraser": "e", "picker": "i", "magnifier": "z",
        "shape": "u", "line": "l", "selectRect": "s", "selectFree": "q", "move": "m",
    ]

    static func registerDefaults() {
        d.register(defaults: [
            Key.theme: ThemeChoice.system.rawValue, Key.interfaceMode: InterfaceMode.paint.rawValue, Key.language: "system",
            Key.defaultWidth: 1152, Key.defaultHeight: 648, Key.defaultBackground: "#FFFFFF",
            Key.preferredFormat: UTType.png.identifier, Key.jpegQuality: 0.9, Key.defaultDPI: 96.0,
            Key.antialias: true, Key.initialZoom: 0.0, Key.historyMemoryMB: 1024, Key.historyMaxSteps: 200,
            Key.autosaveRecovery: true, Key.recentCount: 10, Key.hardwareAcceleration: true, Key.aiEnabled: true,
            Key.windowsShortcuts: false, Key.pixelPerfect: true, Key.checkerSize: 8, Key.checkerDark: false,
            Key.showRulers: false, Key.showGrid: false, Key.showStatusBar: true, Key.smoothing: 0.0,
        ])
    }

    static var theme: ThemeChoice { ThemeChoice(rawValue: d.string(forKey: Key.theme) ?? "") ?? .system }
    static var interfaceMode: InterfaceMode {
        get { InterfaceMode(rawValue: d.string(forKey: Key.interfaceMode) ?? "") ?? .paint }
        set { d.set(newValue.rawValue, forKey: Key.interfaceMode); changed() }
    }
    static var defaultSize: (Int, Int) { (max(1, d.integer(forKey: Key.defaultWidth)), max(1, d.integer(forKey: Key.defaultHeight))) }
    static var defaultBackground: RGBAColor? {
        let s = d.string(forKey: Key.defaultBackground) ?? "#FFFFFF"
        return s == "transparent" ? nil : (RGBAColor(hex: s) ?? .white)
    }
    static var jpegQuality: Double { d.double(forKey: Key.jpegQuality) }
    static var defaultDPI: Double { d.double(forKey: Key.defaultDPI) }
    static var preferredFormat: UTType { UTType(d.string(forKey: Key.preferredFormat) ?? "") ?? .png }
    static var antialias: Bool { d.bool(forKey: Key.antialias) }
    /// 0 = fit to window.
    static var initialZoom: Double { d.double(forKey: Key.initialZoom) }
    static var historyMemoryBytes: Int { max(32, d.integer(forKey: Key.historyMemoryMB)) * 1024 * 1024 }
    static var historyMaxSteps: Int { max(10, d.integer(forKey: Key.historyMaxSteps)) }
    static var autosaveRecovery: Bool { d.bool(forKey: Key.autosaveRecovery) }
    static var recentCount: Int { d.integer(forKey: Key.recentCount) }
    static var hardwareAcceleration: Bool { d.bool(forKey: Key.hardwareAcceleration) }
    static var aiEnabled: Bool { d.bool(forKey: Key.aiEnabled) }
    static var windowsShortcuts: Bool { d.bool(forKey: Key.windowsShortcuts) }
    static var pixelPerfect: Bool { get { d.bool(forKey: Key.pixelPerfect) } set { d.set(newValue, forKey: Key.pixelPerfect); changed() } }
    static var checkerSize: Int { max(2, d.integer(forKey: Key.checkerSize)) }
    static var checkerDark: Bool { d.bool(forKey: Key.checkerDark) }
    static var showRulers: Bool { get { d.bool(forKey: Key.showRulers) } set { d.set(newValue, forKey: Key.showRulers); changed() } }
    static var showGrid: Bool { get { d.bool(forKey: Key.showGrid) } set { d.set(newValue, forKey: Key.showGrid); changed() } }
    static var showStatusBar: Bool { get { d.bool(forKey: Key.showStatusBar) } set { d.set(newValue, forKey: Key.showStatusBar); changed() } }
    static var smoothing: Double { d.double(forKey: Key.smoothing) }

    static var toolShortcuts: [String: String] {
        get { (d.dictionary(forKey: Key.toolShortcuts) as? [String: String]) ?? defaultToolShortcuts }
        set { d.set(newValue, forKey: Key.toolShortcuts); changed() }
    }

    static var customColors: [RGBAColor] {
        get { (d.stringArray(forKey: Key.customColors) ?? []).compactMap { RGBAColor(hex: $0) } }
        set { d.set(newValue.suffix(10).map { $0.hexString(includeAlpha: true) }, forKey: Key.customColors) }
    }

    static func changed() { NotificationCenter.default.post(name: .preferencesChanged, object: nil) }

    static func resetAll() {
        if let id = Bundle.main.bundleIdentifier { d.removePersistentDomain(forName: id) }
        for k in [Key.theme, Key.interfaceMode, Key.language, Key.defaultWidth, Key.defaultHeight, Key.defaultBackground,
                  Key.preferredFormat, Key.jpegQuality, Key.defaultDPI, Key.antialias, Key.initialZoom, Key.historyMemoryMB,
                  Key.historyMaxSteps, Key.autosaveRecovery, Key.recentCount, Key.hardwareAcceleration, Key.aiEnabled,
                  Key.windowsShortcuts, Key.pixelPerfect, Key.checkerSize, Key.checkerDark, Key.showRulers, Key.showGrid,
                  Key.showStatusBar, Key.toolShortcuts, Key.customColors, Key.smoothing] { d.removeObject(forKey: k) }
        d.removeObject(forKey: "AppleLanguages")
        applyAppearance()
        changed()
    }

    static func applyAppearance() {
        switch theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Language override: takes effect on next launch (standard macOS behaviour).
    static func applyLanguage(_ code: String) {
        d.set(code, forKey: Key.language)
        if code == "system" { d.removeObject(forKey: "AppleLanguages") } else { d.set([code], forKey: "AppleLanguages") }
    }
}
