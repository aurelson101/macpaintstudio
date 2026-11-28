import Foundation

/// Scanline flood fill — iterative (no recursion), bounded memory.
public enum FloodFill {
    public struct Options {
        /// 0...1 — maximum per-channel distance from the seed color.
        public var tolerance: Double = 0
        /// false = fill every matching pixel of the layer (global fill).
        public var contiguous: Bool = true
        /// Blend partially-matching antialiased edge pixels proportionally.
        public var antialiasEdges: Bool = true
        public init(tolerance: Double = 0, contiguous: Bool = true, antialiasEdges: Bool = true) {
            self.tolerance = tolerance; self.contiguous = contiguous; self.antialiasEdges = antialiasEdges
        }
    }

    public enum FillError: Error { case outOfBounds, layerLocked }

    /// Fills `layer` starting at (x, y). `sample` (optional) is the layer whose pixels
    /// decide the region (defaults to `layer`). Returns the modified bounding box.
    @discardableResult
    public static func fill(layer: RasterLayer, sample: RasterLayer? = nil, x: Int, y: Int,
                            color: RGBAColor, options: Options = Options()) throws -> PixelRect? {
        guard x >= 0, y >= 0, x < layer.width, y < layer.height else { throw FillError.outOfBounds }
        guard !layer.isLocked else { throw FillError.layerLocked }
        let src = sample ?? layer
        let w = layer.width, h = layer.height
        let sp = src.pixels
        let seedO = src.offset(x, y)
        let seed = (Int(sp[seedO]), Int(sp[seedO + 1]), Int(sp[seedO + 2]), Int(sp[seedO + 3]))
        let tol = Int((options.tolerance.clamped01 * 255).rounded())

        // Premultiplied target color.
        let ta = Int(color.a8)
        let tr = Int((color.r * Double(ta)).rounded()), tg = Int((color.g * Double(ta)).rounded()), tb = Int((color.b * Double(ta)).rounded())

        @inline(__always) func distance(_ o: Int) -> Int {
            max(abs(Int(sp[o]) - seed.0), abs(Int(sp[o + 1]) - seed.1), abs(Int(sp[o + 2]) - seed.2), abs(Int(sp[o + 3]) - seed.3))
        }
        @inline(__always) func matches(_ o: Int) -> Bool { distance(o) <= tol }

        // Mask: 0 = untouched, 1..255 = coverage. One byte per pixel — bounded memory.
        var mask = [UInt8](repeating: 0, count: w * h)
        var minX = w, minY = h, maxX = -1, maxY = -1
        @inline(__always) func mark(_ px: Int, _ py: Int) {
            mask[py * w + px] = 255
            if px < minX { minX = px }; if px > maxX { maxX = px }
            if py < minY { minY = py }; if py > maxY { maxY = py }
        }

        if options.contiguous {
            var stack: [(Int, Int)] = [(x, y)]
            stack.reserveCapacity(1024)
            while let (sx, sy) = stack.popLast() {
                var lx = sx
                if mask[sy * w + lx] != 0 || !matches(src.offset(lx, sy)) { continue }
                while lx > 0, mask[sy * w + lx - 1] == 0, matches(src.offset(lx - 1, sy)) { lx -= 1 }
                var rx = sx
                while rx < w - 1, mask[sy * w + rx + 1] == 0, matches(src.offset(rx + 1, sy)) { rx += 1 }
                for px in lx...rx { mark(px, sy) }
                for ny in [sy - 1, sy + 1] where ny >= 0 && ny < h {
                    var px = lx
                    while px <= rx {
                        if mask[ny * w + px] == 0, matches(src.offset(px, ny)) {
                            stack.append((px, ny))
                            // skip the rest of this run
                            while px <= rx, mask[ny * w + px] == 0, matches(src.offset(px, ny)) { px += 1 }
                        }
                        px += 1
                    }
                }
            }
        } else {
            for py in 0..<h { for px in 0..<w where matches(src.offset(px, py)) { mark(px, py) } }
        }
        guard maxX >= 0 else { return nil }

        // Antialiased edge: pixels adjacent to the region that are "close" get partial coverage.
        if options.antialiasEdges {
            let soft = max(tol * 2, 96)
            for py in max(0, minY - 1)...min(h - 1, maxY + 1) {
                for px in max(0, minX - 1)...min(w - 1, maxX + 1) where mask[py * w + px] == 0 {
                    let n = (px > 0 && mask[py * w + px - 1] == 255) || (px < w - 1 && mask[py * w + px + 1] == 255)
                        || (py > 0 && mask[(py - 1) * w + px] == 255) || (py < h - 1 && mask[(py + 1) * w + px] == 255)
                    guard n else { continue }
                    let d = distance(src.offset(px, py))
                    if d < soft {
                        mask[py * w + px] = UInt8(max(1, min(254, 255 * (soft - d) / soft)))
                        if px < minX { minX = px }; if px > maxX { maxX = px }
                        if py < minY { minY = py }; if py > maxY { maxY = py }
                    }
                }
            }
        }

        // Apply: coverage 255 = replace, partial = source-over blend.
        let dp = layer.pixels
        for py in minY...maxY {
            for px in minX...maxX {
                let m = Int(mask[py * w + px])
                guard m > 0 else { continue }
                let o = layer.offset(px, py)
                if m == 255 {
                    dp[o] = UInt8(tr); dp[o + 1] = UInt8(tg); dp[o + 2] = UInt8(tb); dp[o + 3] = UInt8(ta)
                } else {
                    let sa = ta * m / 255
                    let inv = 255 - sa
                    dp[o] = UInt8(min(255, tr * m / 255 + Int(dp[o]) * inv / 255))
                    dp[o + 1] = UInt8(min(255, tg * m / 255 + Int(dp[o + 1]) * inv / 255))
                    dp[o + 2] = UInt8(min(255, tb * m / 255 + Int(dp[o + 2]) * inv / 255))
                    dp[o + 3] = UInt8(min(255, sa + Int(dp[o + 3]) * inv / 255))
                }
            }
        }
        return PixelRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}
