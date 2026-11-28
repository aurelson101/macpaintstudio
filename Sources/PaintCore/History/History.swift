import Foundation

/// Pixel data compressed with LZFSE (fast, lossless). Falls back to raw storage.
public struct PackedPixels {
    public let data: Data
    public let isCompressed: Bool
    public let rawCount: Int

    public init(_ raw: Data) {
        rawCount = raw.count
        if raw.count > 4096, let c = try? (raw as NSData).compressed(using: .lzfse) as Data, c.count < raw.count {
            data = c; isCompressed = true
        } else {
            data = raw; isCompressed = false
        }
    }

    public func unpack() -> Data {
        guard isCompressed else { return data }
        return ((try? (data as NSData).decompressed(using: .lzfse)) as Data?) ?? Data(count: rawCount)
    }

    public var byteCount: Int { data.count }
}

/// Properties of a layer that don't involve pixels.
public struct LayerProperties: Equatable {
    public var name: String
    public var isVisible: Bool
    public var isLocked: Bool
    public var opacity: Double
    public init(_ l: RasterLayer) { name = l.name; isVisible = l.isVisible; isLocked = l.isLocked; opacity = l.opacity }
    public func apply(to l: RasterLayer) { l.name = name; l.isVisible = isVisible; l.isLocked = isLocked; l.opacity = opacity }
}

/// A full, compressed copy of the canvas (used for structural edits: resize, merge, delete…).
public struct CanvasSnapshot {
    struct LayerState { let id: UUID; let props: LayerProperties; let pixels: PackedPixels }
    let width: Int, height: Int, activeIndex: Int, dpi: Double
    let layers: [LayerState]

    public init(_ c: Canvas) {
        width = c.width; height = c.height; activeIndex = c.activeLayerIndex; dpi = c.dpi
        layers = c.layers.map { LayerState(id: $0.id, props: LayerProperties($0), pixels: PackedPixels($0.copyRegion($0.bounds))) }
    }

    public func restore(into c: Canvas) {
        c.setSize(width: width, height: height)
        c.dpi = dpi
        c.layers = layers.map { s in
            let l = RasterLayer(width: width, height: height, name: s.props.name, colorSpace: c.colorSpace, id: s.id)
            s.props.apply(to: l)
            l.writeRegion(l.bounds, data: s.pixels.unpack())
            return l
        }
        c.activeLayerIndex = min(max(0, activeIndex), c.layers.count - 1)
    }

    public var byteCount: Int { layers.reduce(0) { $0 + $1.pixels.byteCount } }
}

/// One logical, undoable operation.
public enum HistoryChange {
    /// Pixels of `rect` on a layer changed (only that rectangle is stored: a delta).
    case pixels(layer: UUID, rect: PixelRect, before: PackedPixels, after: PackedPixels)
    case properties(layer: UUID, before: LayerProperties, after: LayerProperties)
    case reorder(before: [UUID], after: [UUID], activeBefore: Int, activeAfter: Int)
    case structure(before: CanvasSnapshot, after: CanvasSnapshot)
    /// Layer list change (add, delete, duplicate, merge, flatten) that leaves the pixels of
    /// surviving layers untouched: layer objects are kept by reference, nothing is copied.
    /// Valid because history is strictly linear: when this entry is undone, every later edit
    /// on those layers has already been undone.
    case layerStack(before: [RasterLayer], after: [RasterLayer], activeBefore: Int, activeAfter: Int)
    /// Exactly invertible whole-canvas operation (rotate by 90°, flip): no pixel storage.
    case operation(forward: (Canvas) -> Void, backward: (Canvas) -> Void)
    /// Geometry change (crop, resize, canvas size, free rotation, skew): the old and new layer
    /// objects are kept by reference with the canvas size — no compressed snapshot, no copy.
    case geometry(before: [RasterLayer], after: [RasterLayer], sizeBefore: PixelRect, sizeAfter: PixelRect,
                  activeBefore: Int, activeAfter: Int)

    var byteCount: Int {
        switch self {
        case let .pixels(_, _, b, a): return b.byteCount + a.byteCount + 64
        case .properties: return 128
        case .reorder(let b, let a, _, _): return (b.count + a.count) * 16 + 64
        case let .structure(b, a): return b.byteCount + a.byteCount + 128
        case let .layerStack(b, a, _, _):
            // Memory kept alive only by this entry: layers present on one side only.
            let ai = Set(a.map { ObjectIdentifier($0) }), bi = Set(b.map { ObjectIdentifier($0) })
            return b.filter { !ai.contains(ObjectIdentifier($0)) }.reduce(0) { $0 + $1.byteCount }
                + a.filter { !bi.contains(ObjectIdentifier($0)) }.reduce(0) { $0 + $1.byteCount } + 128
        case .operation: return 64
        case let .geometry(b, _, _, _, _, _):
            // The "after" layers are the live canvas (or owned by later entries): only the old
            // buffers are kept alive by this entry.
            return b.reduce(0) { $0 + $1.byteCount } + 128
        }
    }
}

public struct HistoryEntry {
    public let name: String
    public let changes: [HistoryChange]
    public var byteCount: Int { changes.reduce(0) { $0 + $1.byteCount } }
}

/// Undo/redo stack with a memory budget. Never claims to be unlimited:
/// the oldest entries are dropped once `memoryLimit` or `maxEntries` is exceeded.
public final class History {
    public private(set) var undoStack: [HistoryEntry] = []
    public private(set) var redoStack: [HistoryEntry] = []
    public var memoryLimit: Int
    public var maxEntries: Int
    public var onChange: (() -> Void)?

    public init(memoryLimit: Int = 512 * 1024 * 1024, maxEntries: Int = 200) {
        self.memoryLimit = memoryLimit; self.maxEntries = maxEntries
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoName: String? { undoStack.last?.name }
    public var redoName: String? { redoStack.last?.name }
    public var byteCount: Int { (undoStack + redoStack).reduce(0) { $0 + $1.byteCount } }

    public func record(_ name: String, _ changes: [HistoryChange]) {
        guard !changes.isEmpty else { return }
        undoStack.append(HistoryEntry(name: name, changes: changes))
        redoStack.removeAll()
        trim()
        onChange?()
    }

    public func clear() { undoStack.removeAll(); redoStack.removeAll(); onChange?() }

    private func trim() {
        while undoStack.count > maxEntries { undoStack.removeFirst() }
        var total = byteCount
        while total > memoryLimit, undoStack.count > 1 {
            total -= undoStack.removeFirst().byteCount
        }
    }

    @discardableResult
    public func undo(on canvas: Canvas) -> String? {
        guard let e = undoStack.popLast() else { return nil }
        for c in e.changes.reversed() { History.apply(c, on: canvas, forward: false) }
        redoStack.append(e)
        onChange?()
        return e.name
    }

    @discardableResult
    public func redo(on canvas: Canvas) -> String? {
        guard let e = redoStack.popLast() else { return nil }
        for c in e.changes { History.apply(c, on: canvas, forward: true) }
        undoStack.append(e)
        onChange?()
        return e.name
    }

    static func apply(_ change: HistoryChange, on canvas: Canvas, forward: Bool) {
        switch change {
        case let .pixels(id, rect, before, after):
            canvas.layer(id: id)?.writeRegion(rect, data: (forward ? after : before).unpack())
        case let .properties(id, before, after):
            if let l = canvas.layer(id: id) { (forward ? after : before).apply(to: l) }
        case let .reorder(before, after, ab, aa):
            let order = forward ? after : before
            let byID = Dictionary(uniqueKeysWithValues: canvas.layers.map { ($0.id, $0) })
            let reordered = order.compactMap { byID[$0] }
            if reordered.count == canvas.layers.count { canvas.layers = reordered }
            canvas.activeLayerIndex = min(max(0, forward ? aa : ab), canvas.layers.count - 1)
        case let .structure(before, after):
            (forward ? after : before).restore(into: canvas)
        case let .layerStack(before, after, ab, aa):
            canvas.layers = forward ? after : before
            canvas.activeLayerIndex = min(max(0, forward ? aa : ab), canvas.layers.count - 1)
        case let .operation(f, b):
            (forward ? f : b)(canvas)
        case let .geometry(before, after, sb, sa, ab, aa):
            let size = forward ? sa : sb
            canvas.setSize(width: size.width, height: size.height)
            canvas.layers = forward ? after : before
            canvas.activeLayerIndex = min(max(0, forward ? aa : ab), canvas.layers.count - 1)
        }
    }
}

/// Helper capturing a region before an edit and producing a `.pixels` change after it.
public struct PixelEditRecorder {
    public let layerID: UUID
    public let rect: PixelRect
    let before: Data

    public init?(layer: RasterLayer, rect: PixelRect) {
        let r = rect.intersection(layer.bounds)
        guard !r.isEmpty else { return nil }
        layerID = layer.id; self.rect = r; before = layer.copyRegion(r)
    }

    public func finish(layer: RasterLayer) -> HistoryChange? {
        let after = layer.copyRegion(rect)
        guard after != before else { return nil }
        return .pixels(layer: layerID, rect: rect, before: PackedPixels(before), after: PackedPixels(after))
    }
}
