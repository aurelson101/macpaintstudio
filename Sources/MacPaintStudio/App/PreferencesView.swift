import PaintCore
import SwiftUI
import UniformTypeIdentifiers

/// Native preferences window (SwiftUI), stored in UserDefaults.
/// Currently shown preferences tab (lets menus open a given tab, e.g. "IA › Fournisseurs…").
final class PreferencesTab: ObservableObject {
    static let shared = PreferencesTab()
    @Published var value = "general"
}

struct PreferencesView: View {
    @ObservedObject private var tab = PreferencesTab.shared
    var body: some View {
        TabView(selection: $tab.value) {
            GeneralPrefs().tabItem { Label(tr("Général"), systemImage: "gearshape") }.tag("general")
            DocumentPrefs().tabItem { Label(tr("Document"), systemImage: "doc") }.tag("document")
            EditingPrefs().tabItem { Label(tr("Édition"), systemImage: "paintbrush") }.tag("editing")
            AIPrefs().tabItem { Label(tr("IA"), systemImage: "sparkles") }.tag("ai")
            ShortcutPrefs().tabItem { Label(tr("Raccourcis"), systemImage: "keyboard") }.tag("shortcuts")
        }
        .formStyle(.grouped)
        .padding(16)
        .frame(minWidth: 600, idealWidth: 780, maxWidth: .infinity, minHeight: 440, idealHeight: 560, maxHeight: .infinity)
    }
}

private func notify() { Prefs.changed() }

struct GeneralPrefs: View {
    @AppStorage(Prefs.Key.theme) private var theme = ThemeChoice.system.rawValue
    @AppStorage(Prefs.Key.interfaceMode) private var mode = InterfaceMode.paint.rawValue
    @AppStorage(Prefs.Key.language) private var language = "system"
    @AppStorage(Prefs.Key.windowsShortcuts) private var winShortcuts = false
    @AppStorage(Prefs.Key.autosaveRecovery) private var autosave = true
    @AppStorage(Prefs.Key.recentCount) private var recent = 10
    @AppStorage(Prefs.Key.aiEnabled) private var ai = true
    @AppStorage(Prefs.Key.hardwareAcceleration) private var hw = true
    @StateObject private var confirmReset = VState(false)

    var body: some View {
        Form {
            Picker(tr("Thème"), selection: $theme) {
                Text(tr("Système")).tag(ThemeChoice.system.rawValue)
                Text(tr("Clair")).tag(ThemeChoice.light.rawValue)
                Text(tr("Sombre")).tag(ThemeChoice.dark.rawValue)
            }.onChange(of: theme) { _ in notify() }
            Picker(tr("Interface"), selection: $mode) {
                Text(tr("Mode Paint")).tag(InterfaceMode.paint.rawValue)
                Text(tr("Mode macOS")).tag(InterfaceMode.mac.rawValue)
            }.onChange(of: mode) { _ in notify() }
            Picker(tr("Langue"), selection: $language) {
                Text(tr("Langue du système")).tag("system"); Text("Français").tag("fr"); Text("English").tag("en")
            }.onChange(of: language) { v in Prefs.applyLanguage(v) }
            Text(tr("Le changement de langue prend effet au prochain lancement.")).font(.caption).foregroundColor(.secondary)
            Toggle(tr("Raccourcis compatibles Windows (Ctrl+Z, Ctrl+Y, Ctrl+C…)"), isOn: $winShortcuts).onChange(of: winShortcuts) { _ in notify() }
            Toggle(tr("Enregistrement automatique de récupération"), isOn: $autosave).onChange(of: autosave) { _ in notify() }
            Stepper(trf("Fichiers récents : %d", recent), value: $recent, in: 0...50)
            Toggle(tr("Accélération matérielle (rendu et filtres)"), isOn: $hw).onChange(of: hw) { _ in notify() }
            Toggle(tr("Fonctionnalités IA (Vision locale et fournisseurs configurés)"), isOn: $ai).onChange(of: ai) { _ in notify() }
            HStack {
                Spacer()
                Button(tr("Réinitialiser les préférences…")) { confirmReset.value = true }
            }
        }
        .alert(tr("Réinitialiser toutes les préférences ?"), isPresented: $confirmReset.value) {
            Button(tr("Réinitialiser"), role: .destructive) { Prefs.resetAll() }
            Button(tr("Annuler"), role: .cancel) {}
        }
    }
}

struct DocumentPrefs: View {
    @AppStorage(Prefs.Key.defaultWidth) private var w = 1152
    @AppStorage(Prefs.Key.defaultHeight) private var h = 648
    @AppStorage(Prefs.Key.defaultBackground) private var bg = "#FFFFFF"
    @AppStorage(Prefs.Key.preferredFormat) private var format = UTType.png.identifier
    @AppStorage(Prefs.Key.jpegQuality) private var quality = 0.9
    @AppStorage(Prefs.Key.defaultDPI) private var dpi = 96.0

    var body: some View {
        Form {
            HStack {
                Text(tr("Taille par défaut"))
                TextField("", value: $w, format: .number).frame(width: 70)
                Text("×")
                TextField("", value: $h, format: .number).frame(width: 70)
                Text("px")
            }
            Picker(tr("Fond par défaut"), selection: $bg) {
                Text(tr("Blanc")).tag("#FFFFFF"); Text(tr("Noir")).tag("#000000"); Text(tr("Transparent")).tag("transparent")
            }
            HStack { Text(tr("Résolution par défaut")); TextField("", value: $dpi, format: .number).frame(width: 70); Text("PPP") }
            Picker(tr("Format d'export préféré"), selection: $format) {
                ForEach(ImageCodec.preferredExportTypes, id: \.identifier) { t in
                    Text(t.localizedDescription ?? t.identifier).tag(t.identifier)
                }
            }
            HStack {
                Text(tr("Qualité JPEG / HEIC / WebP"))
                Slider(value: $quality, in: 0.1...1)
                Text("\(Int(quality * 100)) %").frame(width: 44)
            }
        }
    }
}

struct EditingPrefs: View {
    @AppStorage(Prefs.Key.antialias) private var aa = true
    @AppStorage(Prefs.Key.initialZoom) private var zoom = 0.0
    @AppStorage(Prefs.Key.historyMemoryMB) private var mem = 1024
    @AppStorage(Prefs.Key.historyMaxSteps) private var steps = 200
    @AppStorage(Prefs.Key.pixelPerfect) private var pixelPerfect = true
    @AppStorage(Prefs.Key.checkerSize) private var checker = 8
    @AppStorage(Prefs.Key.checkerDark) private var checkerDark = false
    @AppStorage(Prefs.Key.smoothing) private var smoothing = 0.0

    var body: some View {
        Form {
            Toggle(tr("Anticrénelage par défaut"), isOn: $aa)
            HStack { Text(tr("Lissage du trait par défaut")); Slider(value: $smoothing, in: 0...0.9) }
            Picker(tr("Zoom initial"), selection: $zoom) {
                Text(tr("Ajuster à la fenêtre")).tag(0.0)
                Text("50 %").tag(0.5); Text("100 %").tag(1.0); Text("200 %").tag(2.0)
            }
            Toggle(tr("Pixels nets à fort zoom (sans flou)"), isOn: $pixelPerfect).onChange(of: pixelPerfect) { _ in notify() }
            Stepper(trf("Damier de transparence : %d px", checker), value: $checker, in: 2...32).onChange(of: checker) { _ in notify() }
            Toggle(tr("Damier sombre"), isOn: $checkerDark).onChange(of: checkerDark) { _ in notify() }
            Stepper(trf("Mémoire maximale de l'historique : %d Mo", mem), value: $mem, in: 64...16384, step: 64)
            Stepper(trf("Nombre maximal d'étapes d'annulation : %d", steps), value: $steps, in: 10...2000, step: 10)
            Text(tr("Les étapes les plus anciennes sont supprimées lorsque l'une des limites est atteinte. Les modifications sont stockées sous forme de zones compressées (LZFSE).")).font(.caption).foregroundColor(.secondary)
        }
    }
}

struct ShortcutPrefs: View {
    @StateObject private var map = VState(Prefs.toolShortcuts)
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Touches simples des outils (sans modificateur)")).font(.headline)
            ScrollView {
                Grid(alignment: .leading) {
                    ForEach(Array(Prefs.defaultToolShortcuts.keys.sorted()), id: \.self) { k in
                        GridRow {
                            Text(toolName(k))
                            TextField("", text: Binding(get: { map.value[k] ?? "" }, set: { v in
                                map.value[k] = String(v.lowercased().prefix(1)); Prefs.toolShortcuts = map.value
                            })).frame(width: 40)
                        }
                    }
                }
            }
            Button(tr("Rétablir les touches par défaut")) { map.value = Prefs.defaultToolShortcuts; Prefs.toolShortcuts = map.value }
            Text(tr("Les raccourcis des menus (⌘N, ⌘S…) se personnalisent dans Réglages Système › Clavier › Raccourcis clavier › Raccourcis des apps.")).font(.caption).foregroundColor(.secondary)
        }
    }

    private func toolName(_ k: String) -> String {
        if k == "line" { return tr("Ligne") }
        if k == "move" { return tr("Déplacement de sélection") }
        if k == "shape" { return tr("Formes") }
        return Tool(rawValue: k)?.title ?? k
    }
}
