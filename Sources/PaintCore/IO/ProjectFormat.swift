import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Native project file (`.mpaint`). See docs/PROJECT_FORMAT.md.
/// A binary property list containing only plain data (numbers, strings, PNG blobs) — never code.
public enum ProjectFormat {
    public static let formatName = "MacPaintStudio.Project"
    public static let currentVersion = 1
    public static let maxLayers = 256

    public enum ProjectError: LocalizedError {
        case notAProject, unsupportedVersion(Int), corrupted(String)
        public var errorDescription: String? {
            switch self {
            case .notAProject: return "Ce fichier n'est pas un projet \(AppIdentity.name)."
            case .unsupportedVersion(let v): return "Version de projet \(v) non prise en charge par cette version de l'application."
            case .corrupted(let why): return "Projet endommagé : \(why)"
            }
        }
    }

    public static func encode(_ canvas: Canvas) throws -> Data {
        var layers: [[String: Any]] = []
        for l in canvas.layers {
            guard let img = l.makeImage() else { throw ImageCodec.CodecError.encodeFailed }
            let png = try ImageCodec.encode(img, as: .png, dpi: canvas.dpi)
            layers.append([
                "id": l.id.uuidString, "name": l.name, "visible": l.isVisible, "locked": l.isLocked,
                "opacity": l.opacity, "png": png,
            ])
        }
        let root: [String: Any] = [
            "format": formatName, "version": currentVersion,
            "width": canvas.width, "height": canvas.height, "dpi": canvas.dpi,
            "colorSpace": canvas.colorSpace.rawValue, "activeLayer": canvas.activeLayerIndex,
            "metadata": canvas.metadata, "layers": layers,
            "app": "\(AppIdentity.name) \(AppIdentity.version)",
        ]
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    public static func decode(_ data: Data) throws -> Canvas {
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              root["format"] as? String == formatName else { throw ProjectError.notAProject }
        let version = root["version"] as? Int ?? 0
        guard version >= 1, version <= currentVersion else { throw ProjectError.unsupportedVersion(version) }
        guard let w = root["width"] as? Int, let h = root["height"] as? Int, w > 0, h > 0 else {
            throw ProjectError.corrupted("dimensions invalides")
        }
        try ImageCodec.checkSize(w, h)
        let space = WorkingColorSpace(rawValue: root["colorSpace"] as? String ?? "") ?? .sRGB
        guard let rawLayers = root["layers"] as? [[String: Any]], !rawLayers.isEmpty, rawLayers.count <= maxLayers else {
            throw ProjectError.corrupted("liste de calques invalide")
        }
        var layers: [RasterLayer] = []
        var seen = Set<UUID>()
        for (i, d) in rawLayers.enumerated() {
            var id = (d["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
            if seen.contains(id) { id = UUID() }
            seen.insert(id)
            let l = RasterLayer(width: w, height: h, name: d["name"] as? String ?? Canvas.defaultLayerName(i + 1), colorSpace: space, id: id)
            l.isVisible = d["visible"] as? Bool ?? true
            l.isLocked = d["locked"] as? Bool ?? false
            l.opacity = (d["opacity"] as? Double ?? 1).clamped01
            if let png = d["png"] as? Data {
                let loaded = try ImageCodec.load(data: png, typeHint: .png)
                guard loaded.image.width == w, loaded.image.height == h else { throw ProjectError.corrupted("taille de calque incohérente") }
                l.draw { $0.setBlendMode(.copy); $0.drawUpright(loaded.image, in: CGRect(x: 0, y: 0, width: w, height: h)) }
            }
            layers.append(l)
        }
        let c = Canvas(width: w, height: h, layers: layers, colorSpace: space)
        c.dpi = ImageCodec.sanitizedDPI(root["dpi"] as? Double ?? 96)
        c.activeLayerIndex = min(max(0, root["activeLayer"] as? Int ?? 0), layers.count - 1)
        c.metadata = root["metadata"] as? [String: String] ?? [:]
        return c
    }
}
