import AppKit
import PaintCore

enum AITask: String, CaseIterable {
    case describe, drawSVG, generateImage, generativeFill, smartErase

    var title: String {
        switch self {
        case .describe: return tr("Décrire l'image")
        case .drawSVG: return tr("Dessiner avec l'IA (vectoriel)")
        case .generateImage: return tr("Générer une image")
        case .generativeFill: return tr("Remplissage génératif")
        case .smartErase: return tr("Effacement intelligent")
        }
    }

    var capability: AICapabilities {
        switch self {
        case .describe: return .vision
        case .drawSVG: return .text
        case .generateImage: return .imageGeneration
        case .generativeFill, .smartErase: return .imageEdit
        }
    }

    var needsPrompt: Bool { self == .drawSVG || self == .generateImage || self == .generativeFill }
    var needsSelection: Bool { self == .generativeFill || self == .smartErase }
    var sendsImage: Bool { self != .drawSVG && self != .generateImage }

    var symbol: String {
        switch self {
        case .describe: return "text.viewfinder"
        case .drawSVG: return "scribble.variable"
        case .generateImage: return "photo.badge.plus"
        case .generativeFill: return "sparkles"
        case .smartErase: return "wand.and.rays"
        }
    }

    var explanation: String {
        switch self {
        case .describe: return tr("Produit une description de l'image et un texte alternatif, à copier.")
        case .drawSVG: return tr("Le modèle dessine une illustration vectorielle, ajoutée comme nouveau calque (annulable).")
        case .generateImage: return tr("Crée une image à partir de la consigne, ajoutée comme nouveau calque (annulable).")
        case .generativeFill: return tr("Régénère la zone sélectionnée selon la consigne ; le reste de l'image n'est pas modifié.")
        case .smartErase: return tr("Fait disparaître l'objet sélectionné en reconstruisant l'arrière-plan.")
        }
    }

    /// Which providers can do it, shown when none is enabled.
    var compatibleHint: String {
        switch self {
        case .describe: return tr("Compatibles : Ollama (modèle vision : gemma3, llava, qwen2.5-vl…), LM Studio, OpenAI, Anthropic Claude, Mistral, Gemini, Apple Intelligence (approximatif).")
        case .drawSVG: return tr("Compatibles : Apple Intelligence (macOS 26), Ollama, LM Studio, llama.cpp, OpenAI, Anthropic Claude, Mistral, Gemini, OpenRouter, Groq.")
        case .generateImage: return tr("Compatibles : OpenAI (gpt-image-1), Apple Image Playground si l'appareil le permet.")
        case .generativeFill, .smartErase: return tr("Compatible : OpenAI (gpt-image-1). Aucun modèle local d'inpainting n'est pris en charge pour l'instant.")
        }
    }

    /// Style suggestions appended to the prompt.
    var styles: [String] {
        switch self {
        case .drawSVG: return [tr("Style affiche"), tr("Minimaliste"), tr("Dessin au trait"), tr("Couleurs vives"), tr("Pastel"), tr("Isométrique"), tr("Flat design")]
        case .generateImage: return [tr("Aquarelle"), tr("Photo réaliste"), tr("Pixel art"), tr("Croquis au crayon"), tr("Peinture à l'huile"), tr("Bande dessinée"), tr("3D")]
        case .generativeFill: return [tr("Raccord invisible"), tr("Même éclairage"), tr("Même style")]
        default: return []
        }
    }

    var placeholder: String {
        switch self {
        case .drawSVG: return tr("Ex. : un phare sous la lune, style affiche, couleurs vives")
        case .generateImage: return tr("Ex. : un chat roux qui peint un tableau, aquarelle")
        case .generativeFill: return tr("Ex. : un ciel orageux, un arbre en fleurs…")
        default: return ""
        }
    }
}

/// Runs AI tasks for one window. Never sends anything without an explicit user action,
/// and asks for consent before the first image upload to a cloud provider.
enum AIAssistant {
    static let svgSystemPrompt = """
    You are an illustrator that answers only with one complete, standalone SVG document. \
    Rules: start with <svg and end with </svg>; include xmlns and a viewBox matching the requested size; \
    no markdown, no explanation, no <script>, no <foreignObject>, no external references or images, \
    no text unless explicitly requested. Composition: first a full-size background <rect> (sky, ground…), then large main shapes, then details; fill the whole canvas; keep the subject recognisable and centred; use a coherent colour palette, gradients and smooth paths.
    """

    static let describeSystemPrompt = "Tu décris des images de façon précise et concise, en français, en 3 à 6 phrases, puis tu proposes un texte alternatif d'une ligne préfixé par « Texte alternatif : ». Ne décris que ce qui est réellement présent ; n'invente aucun objet, décor ou détail. En cas de doute, dis-le."

    /// Consent before sending pixels to a non-local provider (remembered per provider).
    static func confirmUpload(_ p: AIProviderConfig, window: NSWindow?) -> Bool {
        if p.isLocal { return true }
        let key = "aiConsent.\(p.id)"
        if UserDefaults.standard.bool(forKey: key) { return true }
        let a = NSAlert()
        a.messageText = trf("Envoyer l'image à %@ ?", p.name)
        a.informativeText = trf("Pour cette action, l'image (ou la zone concernée) va être envoyée au service en ligne %@ (%@). Elle sera traitée selon ses conditions d'utilisation. Les fournisseurs locaux (Apple Intelligence, Ollama, LM Studio, llama.cpp) ne transmettent rien hors de ce Mac.", p.name, p.baseURL)
        a.addButton(withTitle: tr("Envoyer")); a.addButton(withTitle: tr("Annuler"))
        a.showsSuppressionButton = true
        a.suppressionButton?.title = trf("Ne plus demander pour %@", p.name)
        let ok = a.runModal() == .alertFirstButtonReturn
        if ok, a.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: key) }
        return ok
    }

    /// PNG of an image, downscaled so the long edge is at most `maxSide` (vision models' limit).
    static func png(_ img: CGImage, maxSide: Int = 2048) throws -> Data {
        var img = img
        if max(img.width, img.height) > maxSide {
            let s = Double(maxSide) / Double(max(img.width, img.height))
            let w = max(1, Int(Double(img.width) * s)), h = max(1, Int(Double(img.height) * s))
            let l = RasterLayer(width: w, height: h, name: "scaled")
            l.draw { $0.interpolationQuality = .high; $0.drawUpright(img, in: CGRect(x: 0, y: 0, width: w, height: h)) }
            img = l.makeImage() ?? img
        }
        return try ImageCodec.encode(img, as: .png)
    }

    /// Sanitises then rasterises SVG text at the given pixel size (aspect ratio kept, centred).
    static func rasterizeSVG(_ text: String, size: CGSize) throws -> CGImage {
        let svg = try SVGSanitizer.sanitize(text)
        guard let ns = NSImage(data: Data(svg.utf8)) else { throw SVGSanitizer.SVGError.notSVG }
        let w = max(1, Int(size.width)), h = max(1, Int(size.height))
        let layer = RasterLayer(width: w, height: h, name: "svg")
        let src = ns.size.width > 0 && ns.size.height > 0 ? ns.size : size
        let s = min(CGFloat(w) / src.width, CGFloat(h) / src.height)
        let target = CGRect(x: (CGFloat(w) - src.width * s) / 2, y: (CGFloat(h) - src.height * s) / 2, width: src.width * s, height: src.height * s)
        var proposed = NSRect(origin: .zero, size: CGSize(width: target.width, height: target.height))
        guard let cg = ns.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { throw SVGSanitizer.SVGError.notSVG }
        layer.draw { $0.drawUpright(cg, in: target) }
        guard let out = layer.makeImage() else { throw SVGSanitizer.SVGError.notSVG }
        return out
    }
}
