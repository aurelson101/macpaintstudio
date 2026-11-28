import AppKit
import CoreImage
import PaintCore
import Vision

/// On-device "smart" features. Isolated from the drawing engine: they only read a CGImage
/// and return a mask. Nothing is ever sent over the network.
enum SmartFeatures {
    enum SmartError: LocalizedError {
        case unavailable, disabled, noSubject, cancelled, failed(String)
        var errorDescription: String? {
            switch self {
            case .unavailable: return tr("Cette fonction nécessite macOS 14 ou ultérieur (Vision, détection du sujet au premier plan).")
            case .disabled: return tr("Les fonctionnalités IA locales sont désactivées dans les réglages.")
            case .noSubject: return tr("Aucun sujet n'a été détecté dans l'image.")
            case .cancelled: return tr("Opération annulée.")
            case .failed(let s): return s
            }
        }
    }

    static var subjectMaskAvailable: Bool {
        if #available(macOS 14.0, *) { return true }
        return false
    }

    /// Returns a canvas-sized grayscale mask (white = subject) produced by Vision, fully on-device.
    static func subjectMask(for image: CGImage) async throws -> CGImage {
        guard Prefs.aiEnabled else { throw SmartError.disabled }
        guard #available(macOS 14.0, *) else { throw SmartError.unavailable }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let work = Task.detached(priority: .userInitiated) { () throws -> CGImage in
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            try Task.checkCancellation()
            guard let result = request.results?.first, !result.allInstances.isEmpty else { throw SmartError.noSubject }
            let buffer = try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)
            try Task.checkCancellation()
            let ci = CIImage(cvPixelBuffer: buffer)
            let ctx = CIContext(options: [.useSoftwareRenderer: !Prefs.hardwareAcceleration])
            guard let cg = ctx.createCGImage(ci, from: ci.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else {
                throw SmartError.failed(tr("Impossible de créer le masque."))
            }
            return cg
        }
        // Cancelling the caller cancels the detached work and the Vision request itself.
        return try await withTaskCancellationHandler {
            do {
                let r = try await work.value
                try Task.checkCancellation()
                return r
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw error
            }
        } onCancel: {
            work.cancel()
            request.cancel()
        }
    }

    /// Bounding box of the white area of a grayscale mask.
    static func maskBounds(_ mask: CGImage) -> CGRect? {
        let w = mask.width, h = mask.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where p[y * w + x] > 127 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        // Bitmap memory row 0 is the top of the image.
        return maxX < 0 ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// Image of `layer` with alpha multiplied by `mask` (white keeps, black removes).
    static func applyMask(_ mask: CGImage, to layer: RasterLayer) {
        let w = layer.width, h = layer.height
        guard let mctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        mctx.interpolationQuality = .high
        mctx.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
        let m = mctx.data!.assumingMemoryBound(to: UInt8.self)
        let p = layer.pixels
        for i in 0..<(w * h) {
            let k = Int(m[i])
            if k == 255 { continue }
            let o = i * 4
            for j in 0..<4 { p[o + j] = UInt8(Int(p[o + j]) * k / 255) }   // premultiplied: scale all channels
        }
    }
}

/// Optional architecture for local generative models (inpainting, generative fill, image generation).
/// No model ships with the app; nothing is downloaded automatically. A provider must declare its
/// license and hardware requirements and is only enabled after explicit user consent.
protocol LocalModelProvider {
    var name: String { get }
    var license: String { get }
    var minimumMemoryBytes: UInt64 { get }
    var isInstalled: Bool { get }
    func inpaint(image: CGImage, mask: CGImage, progress: @escaping (Double) -> Void) async throws -> CGImage
}

enum LocalModelRegistry {
    /// Registered providers. Empty in this build: smart erase / generative fill are therefore disabled.
    static var providers: [LocalModelProvider] = []
    static var inpaintingProvider: LocalModelProvider? {
        providers.first { $0.isInstalled && ProcessInfo.processInfo.physicalMemory >= $0.minimumMemoryBytes }
    }
}

/// Before / after preview sheet for background removal.
final class MaskPreviewController: NSViewController {
    private let before: CGImage, after: CGImage
    var onApply: (() -> Void)?
    var onCancel: (() -> Void)?

    init(before: CGImage, after: CGImage) { self.before = before; self.after = after; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        func imageView(_ img: CGImage, _ caption: String) -> NSView {
            let iv = NSImageView(image: NSImage(cgImage: img, size: .zero))
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.wantsLayer = true
            iv.layer?.backgroundColor = NSColor(patternImage: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
                NSColor.white.setFill(); r.fill(); NSColor.lightGray.setFill()
                NSRect(x: 0, y: 0, width: 8, height: 8).fill(); NSRect(x: 8, y: 8, width: 8, height: 8).fill(); return true
            }).cgColor
            iv.widthAnchor.constraint(equalToConstant: 300).isActive = true
            iv.heightAnchor.constraint(equalToConstant: 260).isActive = true
            return vstack([iv, NSTextField(labelWithString: caption)], alignment: .centerX)
        }
        let title = NSTextField(labelWithString: tr("Suppression de l'arrière-plan — aperçu"))
        title.font = .boldSystemFont(ofSize: 13)
        let note = NSTextField(wrappingLabelWithString: tr("Traitement effectué localement avec Vision. Après validation, vous pouvez affiner le résultat avec la gomme et le pinceau, ou annuler (⌘Z)."))
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 610
        let cancel = NSButton(title: tr("Annuler"), target: self, action: #selector(doCancel))
        cancel.keyEquivalent = "\u{1b}"
        let apply = NSButton(title: tr("Appliquer"), target: self, action: #selector(doApply))
        apply.keyEquivalent = "\r"
        let buttons = hstack([NSView(), cancel, apply], spacing: 8)
        let s = vstack([title, hstack([imageView(before, tr("Avant")), imageView(after, tr("Après"))], spacing: 10), note, buttons], spacing: 10)
        s.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        buttons.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -32).isActive = true
        view = s
    }

    @objc private func doApply() { onApply?(); dismiss(nil) }
    @objc private func doCancel() { onCancel?(); dismiss(nil) }
}
