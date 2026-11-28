import CoreGraphics
import Foundation

public enum Resampling: String, CaseIterable, Codable, Sendable {
    /// Nearest neighbour — keeps hard pixel edges (pixel art).
    case nearest
    /// Bilinear-type interpolation.
    case bilinear
    /// Core Graphics high-quality (Lanczos-like) interpolation.
    case high
    public var quality: CGInterpolationQuality {
        switch self { case .nearest: return .none; case .bilinear: return .low; case .high: return .high }
    }
}

public enum CanvasAnchor: Int, CaseIterable, Sendable {
    case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight
    var fx: CGFloat { [0, 0.5, 1][rawValue % 3] }
    var fy: CGFloat { [0, 0.5, 1][rawValue / 3] }
}

/// Whole-image operations. They mutate the canvas; the caller records a history snapshot.
public enum Transforms {
    /// Scale every layer to a new pixel size.
    public static func resize(_ c: Canvas, width w: Int, height h: Int, resampling: Resampling) {
        guard ImageCodec.fits(w, h) else { return }
        for l in c.layers {
            let img = l.makeImage()
            l.rebuild(width: w, height: h) { ctx in
                ctx.interpolationQuality = resampling.quality
                ctx.setShouldAntialias(resampling != .nearest)
                if let img { ctx.drawUpright(img, in: CGRect(x: 0, y: 0, width: w, height: h)) }
            }
        }
        c.setSize(width: w, height: h)
    }

    /// Changes the canvas size without scaling pixels. Existing pixels are copied 1:1.
    /// New area of the bottom layer is filled with `background` (others stay transparent).
    public static func resizeCanvas(_ c: Canvas, width w: Int, height h: Int, anchor: CanvasAnchor = .topLeft, background: RGBAColor? = .white) {
        guard ImageCodec.fits(w, h) else { return }
        let ox = ((CGFloat(w - c.width)) * anchor.fx).rounded(.down)
        let oy = ((CGFloat(h - c.height)) * anchor.fy).rounded(.down)
        let oldW = c.width, oldH = c.height
        for (i, l) in c.layers.enumerated() {
            let img = l.makeImage()
            l.rebuild(width: w, height: h) { ctx in
                if i == 0, let background {
                    ctx.setFillColor(background.cgColor(in: c.colorSpace.cgColorSpace))
                    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    ctx.clear(CGRect(x: ox, y: oy, width: CGFloat(oldW), height: CGFloat(oldH)))
                }
                ctx.interpolationQuality = .none
                ctx.setBlendMode(.normal)
                if let img { ctx.drawUpright(img, in: CGRect(x: ox, y: oy, width: CGFloat(oldW), height: CGFloat(oldH))) }
            }
        }
        c.setSize(width: w, height: h)
    }

    public static func crop(_ c: Canvas, to rect: PixelRect) {
        let r = rect.intersection(c.bounds)
        guard !r.isEmpty else { return }
        for l in c.layers {
            let data = l.copyRegion(r)
            l.rebuild(width: r.width, height: r.height) { _ in }
            l.writeRegion(l.bounds, data: data)
        }
        c.setSize(width: r.width, height: r.height)
    }

    /// Rotation by a multiple of 90° (exact, lossless).
    public static func rotate(_ c: Canvas, quarterTurns: Int) {
        let q = ((quarterTurns % 4) + 4) % 4
        guard q != 0 else { return }
        let w = c.width, h = c.height
        let nw = q % 2 == 0 ? w : h, nh = q % 2 == 0 ? h : w
        for l in c.layers {
            let src = l.copyRegion(l.bounds)
            l.rebuild(width: nw, height: nh) { _ in }
            let dst = l.pixels
            src.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
                let s = buf.baseAddress!.assumingMemoryBound(to: UInt32.self)
                let d = UnsafeMutableRawPointer(dst).assumingMemoryBound(to: UInt32.self)
                for y in 0..<h {
                    for x in 0..<w {
                        let (dx, dy): (Int, Int)
                        switch q {
                        case 1: (dx, dy) = (h - 1 - y, x)        // 90° clockwise
                        case 2: (dx, dy) = (w - 1 - x, h - 1 - y)
                        default: (dx, dy) = (y, w - 1 - x)       // 270° clockwise
                        }
                        d[dy * nw + dx] = s[y * w + x]
                    }
                }
            }
        }
        c.setSize(width: nw, height: nh)
    }

    /// Canvas size after a free rotation (nil when the angle is not finite).
    public static func rotatedSize(width w: Int, height h: Int, degrees: Double) -> (Int, Int)? {
        guard degrees.isFinite else { return nil }
        let a = degrees * .pi / 180, fw = Double(w), fh = Double(h)
        let nw = abs(fw * cos(a)) + abs(fh * sin(a)), nh = abs(fw * sin(a)) + abs(fh * cos(a))
        guard nw.isFinite, nh.isFinite, nw < 1e7, nh < 1e7 else { return nil }
        return (max(1, Int(nw.rounded())), max(1, Int(nh.rounded())))
    }

    /// Canvas size after a skew (nil when it would be unbounded, e.g. close to 90°).
    public static func skewedSize(width w: Int, height h: Int, horizontal hd: Double, vertical vd: Double) -> (Int, Int)? {
        guard hd.isFinite, vd.isFinite, abs(hd) < 90, abs(vd) < 90 else { return nil }
        let nw = Double(w) + abs(tan(hd * .pi / 180)) * Double(h), nh = Double(h) + abs(tan(vd * .pi / 180)) * Double(w)
        guard nw.isFinite, nh.isFinite, nw < 1e7, nh < 1e7 else { return nil }
        return (max(1, Int(nw.rounded())), max(1, Int(nh.rounded())))
    }

    /// Free rotation (degrees, clockwise). The canvas grows to fit; new area is transparent
    /// except the bottom layer, filled with `background`.
    public static func rotate(_ c: Canvas, degrees: Double, resampling: Resampling = .high, background: RGBAColor? = .white) {
        guard let (nw, nh) = rotatedSize(width: c.width, height: c.height, degrees: degrees), ImageCodec.fits(nw, nh) else { return }
        let a = CGFloat(degrees * .pi / 180)
        let w = CGFloat(c.width), h = CGFloat(c.height)
        applyAffine(c, newWidth: nw, newHeight: nh, resampling: resampling, background: background) { ctx in
            ctx.translateBy(x: CGFloat(nw) / 2, y: CGFloat(nh) / 2)
            ctx.rotate(by: a)
            ctx.translateBy(x: -w / 2, y: -h / 2)
        }
    }

    /// Skew (degrees) horizontally and/or vertically. The canvas grows to fit.
    public static func skew(_ c: Canvas, horizontal hd: Double, vertical vd: Double, background: RGBAColor? = .white) {
        guard let (nw, nh) = skewedSize(width: c.width, height: c.height, horizontal: hd, vertical: vd), ImageCodec.fits(nw, nh) else { return }
        let tx = CGFloat(tan(hd * .pi / 180)), ty = CGFloat(tan(vd * .pi / 180))
        let w = CGFloat(c.width), h = CGFloat(c.height)
        applyAffine(c, newWidth: nw, newHeight: nh, resampling: .high, background: background) { ctx in
            ctx.translateBy(x: tx < 0 ? -tx * h : 0, y: ty < 0 ? -ty * w : 0)
            ctx.concatenate(CGAffineTransform(a: 1, b: ty, c: tx, d: 1, tx: 0, ty: 0))
        }
    }

    static func applyAffine(_ c: Canvas, newWidth nw: Int, newHeight nh: Int, resampling: Resampling,
                            background: RGBAColor?, transform: (CGContext) -> Void) {
        let w = CGFloat(c.width), h = CGFloat(c.height)
        for (i, l) in c.layers.enumerated() {
            let img = l.makeImage()
            l.rebuild(width: nw, height: nh) { ctx in
                if i == 0, let background {
                    ctx.setFillColor(background.cgColor(in: c.colorSpace.cgColorSpace))
                    ctx.fill(CGRect(x: 0, y: 0, width: nw, height: nh))
                }
                ctx.interpolationQuality = resampling.quality
                transform(ctx)
                if let img { ctx.drawUpright(img, in: CGRect(x: 0, y: 0, width: w, height: h)) }
            }
        }
        c.setSize(width: nw, height: nh)
    }

    public static func flip(_ layer: RasterLayer, horizontal: Bool, rect: PixelRect? = nil) {
        let r = (rect ?? layer.bounds).intersection(layer.bounds)
        guard !r.isEmpty else { return }
        let p = UnsafeMutableRawPointer(layer.pixels).assumingMemoryBound(to: UInt32.self)
        let w = layer.width
        if horizontal {
            for y in r.y..<r.maxY {
                var a = r.x, b = r.maxX - 1
                while a < b { p.swapAt(y * w + a, y * w + b); a += 1; b -= 1 }
            }
        } else {
            var a = r.y, b = r.maxY - 1
            while a < b {
                for x in r.x..<r.maxX { p.swapAt(a * w + x, b * w + x) }
                a += 1; b -= 1
            }
        }
    }

    public static func flip(_ c: Canvas, horizontal: Bool) { c.layers.forEach { flip($0, horizontal: horizontal) } }

    /// Inverts RGB (keeps alpha) inside `rect`, optionally restricted by a mask (0...255 per pixel of rect).
    public static func invertColors(_ layer: RasterLayer, rect: PixelRect? = nil) {
        let r = (rect ?? layer.bounds).intersection(layer.bounds)
        let p = layer.pixels
        for y in r.y..<r.maxY {
            var o = layer.offset(r.x, y)
            for _ in r.x..<r.maxX {
                let a = p[o + 3]
                // premultiplied: inverted = a - c
                p[o] = a &- min(a, p[o]); p[o + 1] = a &- min(a, p[o + 1]); p[o + 2] = a &- min(a, p[o + 2])
                o += 4
            }
        }
    }
}

extension UnsafeMutablePointer where Pointee == UInt32 {
    @inline(__always) func swapAt(_ i: Int, _ j: Int) { let t = self[i]; self[i] = self[j]; self[j] = t }
}

// MARK: - Layer stack operations

public enum LayerOps {
    @discardableResult
    public static func add(_ c: Canvas, above index: Int? = nil, name: String? = nil) -> RasterLayer {
        let l = RasterLayer(width: c.width, height: c.height, name: name ?? c.nextLayerName(), colorSpace: c.colorSpace)
        let at = min(c.layers.count, (index ?? c.activeLayerIndex) + 1)
        c.layers.insert(l, at: at)
        c.activeLayerIndex = at
        return l
    }

    public static func delete(_ c: Canvas, at index: Int) {
        guard c.layers.count > 1, c.layers.indices.contains(index) else { return }
        c.layers.remove(at: index)
        c.activeLayerIndex = min(max(0, index - 1), c.layers.count - 1)
    }

    public static func duplicate(_ c: Canvas, at index: Int) {
        guard c.layers.indices.contains(index) else { return }
        let copy = c.layers[index].duplicate(name: c.layers[index].name + Canvas.copySuffix)
        c.layers.insert(copy, at: index + 1)
        c.activeLayerIndex = index + 1
    }

    public static func move(_ c: Canvas, from: Int, to: Int) {
        guard c.layers.indices.contains(from), c.layers.indices.contains(to), from != to else { return }
        let l = c.layers.remove(at: from)
        c.layers.insert(l, at: to)
        c.activeLayerIndex = to
    }

    /// Merges layer `index` into the one below it.
    public static func mergeDown(_ c: Canvas, at index: Int) {
        guard index > 0, c.layers.indices.contains(index) else { return }
        let lower = c.layers[index - 1], upper = c.layers[index]
        // Result keeps the lower layer's identity and properties; the upper layer is
        // drawn on top with its own opacity (a hidden upper layer contributes nothing).
        let result = lower.duplicate(keepID: true)
        if upper.isVisible, let img = upper.makeImage() {
            result.draw { ctx in
                ctx.setAlpha(CGFloat(upper.opacity))
                ctx.drawUpright(img, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
            }
        }
        c.layers.replaceSubrange((index - 1)...index, with: [result])
        c.activeLayerIndex = index - 1
    }

    public static func mergeVisible(_ c: Canvas) {
        let visible = c.layers.indices.filter { c.layers[$0].isVisible }
        guard visible.count > 1 else { return }
        let merged = c.mergedLayer(visible, name: c.layers[visible[0]].name)
        let firstIndex = visible[0]
        var newLayers: [RasterLayer] = []
        for (i, l) in c.layers.enumerated() {
            if i == firstIndex { newLayers.append(merged) } else if !l.isVisible { newLayers.append(l) }
        }
        c.layers = newLayers
        c.activeLayerIndex = newLayers.firstIndex { $0 === merged } ?? 0
    }

    public static func flatten(_ c: Canvas, background: RGBAColor? = nil) {
        let merged = c.mergedLayer(Array(c.layers.indices), name: Canvas.defaultLayerName(1))
        if let background {
            let out = RasterLayer(width: c.width, height: c.height, name: merged.name, colorSpace: c.colorSpace)
            out.fill(background)
            if let img = merged.makeImage() { out.draw { $0.drawUpright(img, in: CGRect(x: 0, y: 0, width: c.width, height: c.height)) } }
            c.layers = [out]
        } else {
            c.layers = [merged]
        }
        c.activeLayerIndex = 0
    }
}
