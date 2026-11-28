import AppKit
import PaintCore
import SwiftUI
import UniformTypeIdentifiers

/// NSApplication subclass providing the optional Windows-style Ctrl shortcuts.
final class PaintApplication: NSApplication {
    private static let ctrlMap: [String: (String, NSEvent.ModifierFlags)] = [
        "z": ("z", .command), "y": ("z", [.command, .shift]), "x": ("x", .command), "c": ("c", .command),
        "v": ("v", .command), "a": ("a", .command), "s": ("s", .command), "o": ("o", .command),
        "n": ("n", .command), "p": ("p", .command), "w": ("w", .command), "e": ("e", .command),
    ]

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, Prefs.windowsShortcuts,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .control,
           let ch = event.charactersIgnoringModifiers?.lowercased(), let (key, mods) = PaintApplication.ctrlMap[ch],
           let mapped = NSEvent.keyEvent(with: .keyDown, location: event.locationInWindow, modifierFlags: mods,
                                         timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                         characters: key, charactersIgnoringModifiers: key, isARepeat: event.isARepeat, keyCode: event.keyCode),
           mainMenu?.performKeyEquivalent(with: mapped) == true {
            return
        }
        super.sendEvent(event)
    }
}

/// Document controller honouring the "recent files" preference.
final class PaintDocumentController: NSDocumentController {
    override var maximumRecentDocumentCount: Int { max(0, Prefs.recentCount) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var prefsWindow: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.registerDefaults()
        PaintCore.Canvas.layerNameFormat = tr("Calque %d")
        PaintCore.Canvas.copySuffix = tr(" copie")
        _ = PaintDocumentController()   // first instance becomes NSDocumentController.shared
        NSApp.mainMenu = MainMenu.build()
        Prefs.applyAppearance()
        applyAutosave()
        NotificationCenter.default.addObserver(self, selector: #selector(prefsChanged), name: .preferencesChanged, object: nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        // QA aid, compiled only into QA builds (QA=1 scripts/build_app.sh): MPS_SNAPSHOT=/path/out.png
        // plays MPS_SCRIPT, renders the front window to a PNG, then quits. Absent from release builds,
        // so environment variables can never drive the app (Keychain writes, file saves…).
        #if QA_HOOKS
        if let out = ProcessInfo.processInfo.environment["MPS_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                DevSnapshot.run(output: out, script: ProcessInfo.processInfo.environment["MPS_SCRIPT"])
            }
        }
        #endif
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    @objc private func prefsChanged() { applyAutosave(); Prefs.applyAppearance() }

    /// Crash-recovery autosave (drafts are stored by AppKit in ~/Library/Autosave Information).
    private func applyAutosave() {
        NSDocumentController.shared.autosavingDelay = Prefs.autosaveRecovery ? 30 : 0
    }

    @objc func showPreferences(_ sender: Any?) { showPreferences(tab: nil) }

    /// Opens the (resizable) preferences window, optionally on a given tab ("general", "ai"…).
    func showPreferences(tab: String?) {
        if let tab { PreferencesTab.shared.value = tab }
        if prefsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: true)
            w.title = tr("Réglages")
            let host = NSHostingController(rootView: PreferencesView())
            host.sizingOptions = [.minSize]
            w.contentViewController = host
            w.setContentSize(NSSize(width: 780, height: 560))
            w.contentMinSize = NSSize(width: 600, height: 440)
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("MPSPreferences")
            if w.frame.origin == .zero { w.center() }
            prefsWindow = w
        }
        prefsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func newWithSize(_ sender: Any?) {
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow else {
            NSDocumentController.shared.newDocument(nil); return
        }
        SheetPresenter.present(on: w) { close in
            NewImageDialog(onCreate: { width, height, transparent in
                guard ImageCodec.fits(width, height) else { NSApp.presentError(ImageCodec.CodecError.tooLarge(width, height)); return }
                let c = PaintCore.Canvas(width: width, height: height, background: transparent ? nil : (Prefs.defaultBackground ?? .white))
                c.dpi = Prefs.defaultDPI
                AppDelegate.open(canvas: c)
            }, close: close)
        }
    }

    @objc func newFromClipboard(_ sender: Any?) {
        guard let img = Clipboard.image() else { NSSound.beep(); return }
        let c = PaintCore.Canvas(width: img.width, height: img.height, background: nil)
        c.layers[0].draw { $0.drawUpright(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height)) }
        AppDelegate.open(canvas: c)
    }

    /// Opens an animated GIF / APNG / multi-page TIFF with one layer per frame.
    @objc func importAnimation(_ sender: Any?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.gif, .png, .tiff]
        guard p.runModal() == .OK, let u = p.url else { return }
        do {
            let frames = try Animation.frames(from: try Data(contentsOf: u))
            guard let c = Animation.canvas(from: frames) else { return }
            AppDelegate.open(canvas: c)
        } catch { NSApp.presentError(error) }
    }

    static func open(canvas: PaintCore.Canvas) {
        let doc = PaintDocument(canvas: canvas)
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
    }

    @objc func showHelp(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = trf("Aide %@", AppIdentity.name)
        a.informativeText = tr("""
        Outils : P crayon · B pinceau · E gomme · F pot de peinture · I pipette · Z loupe · T texte · U formes · L ligne · S sélection · Q sélection libre · X échanger les couleurs.
        Clic gauche : couleur 1 · clic droit : couleur 2.
        Espace + glisser ou bouton central : déplacer la vue. ⌘ + molette ou pincement : zoom.
        Maj : lignes à 45°, formes proportionnelles. Entrée : valider. Échap : annuler.
        Les raccourcis des menus sont personnalisables dans Réglages Système › Clavier › Raccourcis clavier.
        """)
        a.runModal()
    }
}
