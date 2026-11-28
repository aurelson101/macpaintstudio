import AppKit
import PaintCore

/// Builds the menu bar programmatically (no nib). Shortcuts follow macOS conventions;
/// users can still remap any menu item in System Settings › Keyboard › Keyboard Shortcuts.
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(sub(AppIdentity.name, appMenu()))
        main.addItem(sub(tr("Fichier"), fileMenu()))
        main.addItem(sub(tr("Édition"), editMenu()))
        main.addItem(sub(tr("Image"), imageMenu()))
        main.addItem(sub(tr("Calques"), layersMenu()))
        main.addItem(sub(tr("Outils"), toolsMenu()))
        main.addItem(sub(tr("Couleurs"), colorsMenu()))
        main.addItem(sub(tr("Affichage"), viewMenu()))
        main.addItem(sub(tr("IA"), aiMenu()))
        let window = windowMenu()
        main.addItem(sub(tr("Fenêtre"), window))
        NSApp.windowsMenu = window
        let help = helpMenu()
        main.addItem(sub(tr("Aide"), help))
        NSApp.helpMenu = help
        return main
    }

    private static func sub(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        menu.title = title
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = menu; return i
    }

    @discardableResult
    private static func add(_ m: NSMenu, _ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
                            represented: Any? = nil, image: String? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        i.representedObject = represented
        if let image { i.image = symbol(image, size: 13) }
        m.addItem(i)
        return i
    }

    private static func appMenu() -> NSMenu {
        let m = NSMenu()
        add(m, trf("À propos de %@", AppIdentity.name), #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        m.addItem(.separator())
        add(m, tr("Réglages…"), #selector(AppDelegate.showPreferences(_:)), ",")
        m.addItem(.separator())
        let services = NSMenu(); add(m, tr("Services"), nil).submenu = services; NSApp.servicesMenu = services
        m.addItem(.separator())
        add(m, trf("Masquer %@", AppIdentity.name), #selector(NSApplication.hide(_:)), "h")
        add(m, tr("Masquer les autres"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(m, tr("Tout afficher"), #selector(NSApplication.unhideAllApplications(_:)))
        m.addItem(.separator())
        add(m, trf("Quitter %@", AppIdentity.name), #selector(NSApplication.terminate(_:)), "q")
        return m
    }

    private static func fileMenu() -> NSMenu {
        let m = NSMenu()
        add(m, tr("Nouveau"), #selector(NSDocumentController.newDocument(_:)), "n", image: "doc.badge.plus")
        add(m, tr("Nouveau avec dimensions…"), #selector(AppDelegate.newWithSize(_:)), "n", [.command, .option])
        add(m, tr("Nouveau depuis le presse-papiers"), #selector(AppDelegate.newFromClipboard(_:)), "n", [.command, .shift])
        add(m, tr("Ouvrir…"), #selector(NSDocumentController.openDocument(_:)), "o", image: "folder")
        let recent = NSMenu()
        add(recent, tr("Effacer le menu"), #selector(NSDocumentController.clearRecentDocuments(_:)))
        add(m, tr("Ouvrir l'élément récent"), nil).submenu = recent
        m.addItem(.separator())
        add(m, tr("Fermer"), #selector(NSWindow.performClose(_:)), "w")
        add(m, tr("Enregistrer"), #selector(NSDocument.save(_:)), "s", image: "square.and.arrow.down")
        add(m, tr("Enregistrer sous…"), #selector(NSDocument.saveAs(_:)), "s", [.command, .shift])
        add(m, tr("Exporter…"), #selector(DocumentWindowController.exportImage(_:)), "e", [.command, .shift])
        add(m, tr("Exporter en GIF animé (un calque = une image)…"), #selector(DocumentWindowController.exportAnimatedGIF(_:)))
        add(m, tr("Importer une animation en calques…"), #selector(AppDelegate.importAnimation(_:)))
        add(m, tr("Revenir à la version enregistrée"), #selector(NSDocument.revertToSaved(_:)))
        m.addItem(.separator())
        add(m, tr("Propriétés de l'image…"), #selector(DocumentWindowController.showProperties(_:)), "e")
        m.addItem(.separator())
        add(m, tr("Format d'impression…"), #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift])
        add(m, tr("Imprimer…"), #selector(NSDocument.printDocument(_:)), "p", image: "printer")
        return m
    }

    private static func editMenu() -> NSMenu {
        let m = NSMenu()
        add(m, trc("Annuler", "undo"), #selector(DocumentWindowController.undo(_:)), "z")
        add(m, tr("Rétablir"), #selector(DocumentWindowController.redo(_:)), "z", [.command, .shift])
        m.addItem(.separator())
        add(m, tr("Couper"), #selector(DocumentWindowController.cut(_:)), "x", image: "scissors")
        add(m, tr("Copier"), #selector(DocumentWindowController.copy(_:)), "c", image: "doc.on.doc")
        add(m, tr("Coller"), #selector(DocumentWindowController.paste(_:)), "v", image: "doc.on.clipboard")
        add(m, tr("Coller depuis un fichier…"), #selector(DocumentWindowController.pasteFromFile(_:)), "v", [.command, .option])
        add(m, tr("Supprimer"), #selector(DocumentWindowController.delete(_:)))
        m.addItem(.separator())
        add(m, tr("Tout sélectionner"), #selector(DocumentWindowController.selectAll(_:)), "a")
        add(m, tr("Désélectionner"), #selector(DocumentWindowController.deselect(_:)), "d")
        add(m, tr("Inverser la sélection"), #selector(DocumentWindowController.invertSelection(_:)), "i", [.command, .shift])
        add(m, tr("Sélection transparente"), #selector(DocumentWindowController.toggleTransparentSelection(_:)))
        m.addItem(.separator())
        add(m, tr("Émoji et symboles"), #selector(NSApplication.orderFrontCharacterPalette(_:)), " ", [.command, .control])
        return m
    }

    private static func imageMenu() -> NSMenu {
        let m = NSMenu()
        add(m, tr("Rogner"), #selector(DocumentWindowController.cropToSelection(_:)), "k", [.command, .shift], image: "crop")
        add(m, tr("Redimensionner et incliner…"), #selector(DocumentWindowController.showResizeDialog(_:)), "w", [.command, .control])
        add(m, tr("Taille du canevas…"), #selector(DocumentWindowController.showCanvasSizeDialog(_:)), "c", [.command, .option])
        m.addItem(.separator())
        add(m, tr("Rotation à droite de 90°"), #selector(DocumentWindowController.rotate90(_:)), "r", image: "rotate.right")
        add(m, tr("Rotation à gauche de 90°"), #selector(DocumentWindowController.rotate270(_:)), "l", image: "rotate.left")
        add(m, tr("Rotation de 180°"), #selector(DocumentWindowController.rotate180(_:)))
        add(m, tr("Rotation personnalisée…"), #selector(DocumentWindowController.showRotateDialog(_:)))
        m.addItem(.separator())
        add(m, tr("Retourner horizontalement"), #selector(DocumentWindowController.flipHorizontal(_:)))
        add(m, tr("Retourner verticalement"), #selector(DocumentWindowController.flipVertical(_:)))
        m.addItem(.separator())
        add(m, tr("Inverser les couleurs"), #selector(DocumentWindowController.invertColors(_:)), "i", [.command, .control])
        add(m, tr("Aplatir l'image"), #selector(DocumentWindowController.flattenImage(_:)))
        return m
    }

    private static func layersMenu() -> NSMenu {
        let m = NSMenu()
        add(m, tr("Nouveau calque"), #selector(DocumentWindowController.addLayer(_:)), "n", [.command, .control])
        add(m, tr("Dupliquer le calque"), #selector(DocumentWindowController.duplicateLayer(_:)), "j")
        add(m, tr("Supprimer le calque"), #selector(DocumentWindowController.deleteLayer(_:)))
        m.addItem(.separator())
        add(m, tr("Monter le calque"), #selector(DocumentWindowController.moveLayerUp(_:)), "]")
        add(m, tr("Descendre le calque"), #selector(DocumentWindowController.moveLayerDown(_:)), "[")
        m.addItem(.separator())
        add(m, tr("Fusionner avec le calque inférieur"), #selector(DocumentWindowController.mergeDown(_:)), "e", [.command, .option])
        add(m, tr("Fusionner les calques visibles"), #selector(DocumentWindowController.mergeVisible(_:)), "e", [.command, .option, .shift])
        add(m, tr("Aplatir l'image"), #selector(DocumentWindowController.flattenImage(_:)))
        m.addItem(.separator())
        add(m, tr("Afficher le panneau des calques"), #selector(DocumentWindowController.toggleLayersPanel(_:)), "l", [.command, .option])
        return m
    }

    private static func toolsMenu() -> NSMenu {
        let m = NSMenu()
        let keys = Prefs.toolShortcuts
        for t in Tool.allCases {
            let i = add(m, t.title, #selector(DocumentWindowController.chooseTool(_:)), represented: t.rawValue, image: t.symbol)
            if let k = keys[t.rawValue] { i.toolTip = "\(tr("Raccourci")) : \(k.uppercased())" }
        }
        m.addItem(.separator())
        let brushes = NSMenu()
        for b in BrushKind.paintBrushes {
            add(brushes, b.title, #selector(DocumentWindowController.chooseBrush(_:)), represented: b.rawValue, image: b.symbol)
        }
        add(m, tr("Pinceaux"), nil).submenu = brushes
        let shapes = NSMenu()
        for s in ShapeKind.allCases {
            add(shapes, s.title, #selector(DocumentWindowController.chooseShape(_:)), represented: s.rawValue, image: s.symbolName)
        }
        add(m, tr("Formes"), nil).submenu = shapes
        return m
    }

    private static func colorsMenu() -> NSMenu {
        let m = NSMenu()
        add(m, tr("Modifier les couleurs…"), #selector(DocumentWindowController.showColorEditor(_:)), "k", [.command, .option])
        add(m, tr("Échanger les couleurs"), #selector(DocumentWindowController.swapColors(_:)))
        add(m, tr("Pipette d'écran…"), #selector(DocumentWindowController.sampleScreenColor(_:)), "i", [.command, .option])
        return m
    }

    private static func viewMenu() -> NSMenu {
        let m = NSMenu()
        add(m, tr("Zoom avant"), #selector(DocumentWindowController.zoomIn(_:)), "+")
        add(m, tr("Zoom avant"), #selector(DocumentWindowController.zoomIn(_:)), "=").isAlternate = false
        m.items.last?.isHidden = true
        m.items.last?.allowsKeyEquivalentWhenHidden = true
        add(m, tr("Zoom arrière"), #selector(DocumentWindowController.zoomOut(_:)), "-")
        add(m, tr("Taille réelle (100 %)"), #selector(DocumentWindowController.actualSize(_:)), "0")
        add(m, tr("Ajuster à la fenêtre"), #selector(DocumentWindowController.zoomToFit(_:)), "9")
        m.addItem(.separator())
        add(m, tr("Grille de pixels"), #selector(DocumentWindowController.togglePixelGrid(_:)), "g", [.command, .shift])
        add(m, tr("Règles"), #selector(DocumentWindowController.toggleRulers(_:)), "r", [.command, .shift])
        add(m, tr("Barre d'état"), #selector(DocumentWindowController.toggleStatusBar(_:)))
        add(m, tr("Pixels nets à fort zoom"), #selector(DocumentWindowController.togglePixelPerfect(_:)))
        m.addItem(.separator())
        add(m, tr("Interface Paint"), #selector(DocumentWindowController.setPaintMode(_:)))
        add(m, tr("Interface macOS"), #selector(DocumentWindowController.setMacMode(_:)))
        m.addItem(.separator())
        add(m, tr("Afficher la barre d'outils"), #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option])
        add(m, tr("Plein écran"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        return m
    }

    /// Shared by the menu bar and the ribbon "IA" button (nil target → responder chain, so items
    /// are validated: greyed out while a task runs, "Annuler" enabled only then).
    static func aiMenu() -> NSMenu {
        let m = NSMenu()
        add(m, tr("Supprimer l'arrière-plan…"), #selector(DocumentWindowController.smartRemoveBackground(_:)), image: "person.crop.rectangle.badge.xmark")
        add(m, tr("Sélectionner le sujet"), #selector(DocumentWindowController.smartSelectSubject(_:)), image: "person.crop.rectangle")
        add(m, tr("Extraire le sujet vers un nouveau calque"), #selector(DocumentWindowController.smartExtractSubject(_:)))
        m.addItem(.separator())
        add(m, tr("Décrire l'image…"), #selector(DocumentWindowController.aiDescribe(_:)), image: "text.viewfinder")
        add(m, tr("Dessiner avec l'IA (vectoriel)…"), #selector(DocumentWindowController.aiDrawSVG(_:)), image: "scribble.variable")
        add(m, tr("Générer une image…"), #selector(DocumentWindowController.aiGenerateImage(_:)), image: "photo.badge.plus")
        add(m, tr("Remplissage génératif…"), #selector(DocumentWindowController.generativeFill(_:)), image: "sparkles")
        add(m, tr("Effacement intelligent…"), #selector(DocumentWindowController.smartErase(_:)), image: "wand.and.rays")
        m.addItem(.separator())
        add(m, tr("Annuler l'opération IA"), #selector(DocumentWindowController.cancelAI(_:)), ".", [.command], image: "xmark.circle")
        m.addItem(.separator())
        add(m, tr("Fournisseurs d'IA…"), #selector(DocumentWindowController.showAISettings(_:)), image: "gearshape")
        return m
    }

    private static func windowMenu() -> NSMenu {
        let m = NSMenu()
        add(m, tr("Placer dans le Dock"), #selector(NSWindow.performMiniaturize(_:)), "m")
        add(m, tr("Réduire/agrandir"), #selector(NSWindow.performZoom(_:)))
        m.addItem(.separator())
        add(m, tr("Afficher l'onglet précédent"), #selector(NSWindow.selectPreviousTab(_:)), "\t", [.control, .shift])
        add(m, tr("Afficher l'onglet suivant"), #selector(NSWindow.selectNextTab(_:)), "\t", [.control])
        add(m, tr("Fusionner toutes les fenêtres"), #selector(NSWindow.mergeAllWindows(_:)))
        m.addItem(.separator())
        add(m, tr("Tout ramener au premier plan"), #selector(NSApplication.arrangeInFront(_:)))
        return m
    }

    private static func helpMenu() -> NSMenu {
        let m = NSMenu()
        add(m, trf("Aide %@", AppIdentity.name), #selector(AppDelegate.showHelp(_:)), "?")
        return m
    }
}
