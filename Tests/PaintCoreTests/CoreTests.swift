import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import PaintCore

@Suite struct ColorTests {
    @Test func hexRoundTrip() {
        let c = RGBAColor(hex: "#3F48CC")!
        #expect(c.hexString() == "#3F48CC")
        #expect(RGBAColor(hex: "fff") == .white)
        #expect(RGBAColor(hex: "#11223344")?.a8 == 0x44)
        #expect(RGBAColor(hex: "zz") == nil)
    }

    @Test func hsvAndHslRoundTrip() {
        for hex in ["#FF0000", "#00FF00", "#0000FF", "#7F7F7F", "#B97A57", "#99D9EA"] {
            let c = RGBAColor(hex: hex)!
            let (h, s, v) = c.hsv
            #expect(RGBAColor(h: h, s: s, v: v).hexString() == hex)
            let hsl = c.hsl
            #expect(RGBAColor(h: hsl.h, s: hsl.s, l: hsl.l).hexString() == hex)
        }
        #expect(abs(RGBAColor(hex: "#00FF00")!.hsv.h - 120) < 0.001)
    }
}

@Suite struct LayerTests {
    @Test func regionCopyAndWrite() {
        let l = RasterLayer(width: 10, height: 10, name: "t")
        l.fill(.white)
        let r = PixelRect(x: 2, y: 3, width: 4, height: 2)
        let before = l.copyRegion(r)
        l.draw { $0.setFillColor(srgb(1, 0, 0)); $0.fill(r.cgRect) }
        #expect(l.color(x: 2, y: 3).hexString() == "#FF0000")
        #expect(l.color(x: 1, y: 3) == .white)
        l.writeRegion(r, data: before)
        #expect(l.color(x: 2, y: 3) == .white)
    }

    @Test func topLeftOrigin() {
        let l = RasterLayer(width: 4, height: 4, name: "t")
        l.draw { $0.setFillColor(srgb(0, 0, 1)); $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        #expect(l.pixel(x: 0, y: 0).2 == 255)   // row 0 is the top row in memory
        #expect(l.pixel(x: 0, y: 3).3 == 0)
    }
}

@Suite struct FloodFillTests {
    @Test func fillsEnclosedAreaOnly() throws {
        let l = RasterLayer(width: 20, height: 20, name: "t")
        l.fill(.white)
        // Black vertical wall at x = 10
        l.draw { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 10, y: 0, width: 1, height: 20)) }
        let red = RGBAColor(r: 1, g: 0, b: 0)
        let r = try FloodFill.fill(layer: l, x: 2, y: 2, color: red, options: .init(tolerance: 0, contiguous: true, antialiasEdges: false))
        #expect(r == PixelRect(x: 0, y: 0, width: 10, height: 20))
        #expect(l.color(x: 9, y: 19) == red)
        #expect(l.color(x: 15, y: 5) == .white)
    }

    @Test func globalFill() throws {
        let l = RasterLayer(width: 20, height: 20, name: "t")
        l.fill(.white)
        l.draw { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 10, y: 0, width: 1, height: 20)) }
        try FloodFill.fill(layer: l, x: 2, y: 2, color: .black, options: .init(contiguous: false, antialiasEdges: false))
        #expect(l.color(x: 15, y: 5) == .black)
    }

    @Test func largeFillDoesNotOverflowStack() throws {
        let l = RasterLayer(width: 3000, height: 3000, name: "big")
        try FloodFill.fill(layer: l, x: 0, y: 0, color: .black, options: .init(antialiasEdges: false))
        #expect(l.color(x: 2999, y: 2999) == .black)
    }

    @Test func lockedLayerRefused() {
        let l = RasterLayer(width: 4, height: 4, name: "t")
        l.isLocked = true
        #expect(throws: FloodFill.FillError.self) { try FloodFill.fill(layer: l, x: 0, y: 0, color: .black) }
    }
}

@Suite struct HistoryTests {
    @Test func pixelUndoRedo() {
        let c = Canvas(width: 8, height: 8)
        let h = History()
        let l = c.activeLayer
        let rec = PixelEditRecorder(layer: l, rect: PixelRect(x: 0, y: 0, width: 4, height: 4))!
        l.draw { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        h.record("Trait", [rec.finish(layer: l)!])
        #expect(l.color(x: 1, y: 1) == .black)
        #expect(h.undo(on: c) == "Trait")
        #expect(l.color(x: 1, y: 1) == .white)
        h.redo(on: c)
        #expect(l.color(x: 1, y: 1) == .black)
    }

    @Test func structuralUndo() {
        let c = Canvas(width: 10, height: 5)
        let h = History()
        let before = CanvasSnapshot(c)
        LayerOps.add(c)
        Transforms.rotate(c, quarterTurns: 1)
        h.record("Rotation", [.structure(before: before, after: CanvasSnapshot(c))])
        #expect(c.width == 5 && c.height == 10 && c.layers.count == 2)
        h.undo(on: c)
        #expect(c.width == 10 && c.height == 5 && c.layers.count == 1)
        h.redo(on: c)
        #expect(c.layers.count == 2)
    }

    @Test func atLeastHundredOperationsAndMemoryBound() {
        let c = Canvas(width: 64, height: 64)
        let h = History(memoryLimit: 64 * 1024 * 1024, maxEntries: 150)
        for i in 0..<150 {
            let l = c.activeLayer
            let rec = PixelEditRecorder(layer: l, rect: PixelRect(x: i % 60, y: 0, width: 4, height: 4))!
            l.draw { $0.setFillColor(CGColor(gray: CGFloat(i % 2), alpha: 1)); $0.fill(CGRect(x: i % 60, y: 0, width: 4, height: 4)) }
            if let ch = rec.finish(layer: l) { h.record("op\(i)", [ch]) }
        }
        #expect(h.undoStack.count >= 100)
        let tiny = History(memoryLimit: 1, maxEntries: 500)
        tiny.record("a", [.properties(layer: UUID(), before: LayerProperties(c.activeLayer), after: LayerProperties(c.activeLayer))])
        tiny.record("b", [.properties(layer: UUID(), before: LayerProperties(c.activeLayer), after: LayerProperties(c.activeLayer))])
        #expect(tiny.undoStack.count == 1)
    }
}

@Suite struct TransformTests {
    @Test func rotate90MovesPixels() {
        let c = Canvas(width: 3, height: 2, background: nil)
        c.activeLayer.draw { $0.setFillColor(srgb(1, 0, 0)); $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        Transforms.rotate(c, quarterTurns: 1)
        #expect(c.width == 2 && c.height == 3)
        // top-left goes to top-right after a clockwise turn
        #expect(c.activeLayer.color(x: 1, y: 0).hexString() == "#FF0000")
    }

    @Test func canvasExtensionKeepsPixels() {
        let c = Canvas(width: 4, height: 4)
        c.activeLayer.draw { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 3, y: 3, width: 1, height: 1)) }
        Transforms.resizeCanvas(c, width: 10, height: 8)
        #expect(c.activeLayer.color(x: 3, y: 3) == .black)
        #expect(c.activeLayer.color(x: 9, y: 7) == .white)
    }

    @Test func nearestResizeKeepsHardEdges() {
        let c = Canvas(width: 2, height: 1, background: nil)
        c.activeLayer.draw { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        Transforms.resize(c, width: 8, height: 4, resampling: .nearest)
        #expect(c.activeLayer.color(x: 3, y: 2) == .black)
        #expect(c.activeLayer.color(x: 4, y: 2).a == 0)
    }

    @Test func flipAndInvert() {
        let l = RasterLayer(width: 2, height: 1, name: "t")
        l.fill(.white)
        l.draw { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        Transforms.flip(l, horizontal: true)
        #expect(l.color(x: 1, y: 0) == .black)
        Transforms.invertColors(l)
        #expect(l.color(x: 1, y: 0) == .white && l.color(x: 0, y: 0) == .black)
    }

    @Test func mergeDownAndFlatten() {
        let c = Canvas(width: 4, height: 4)
        let top = LayerOps.add(c)
        top.draw { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let bottomID = c.layers[0].id
        LayerOps.mergeDown(c, at: 1)
        #expect(c.layers.count == 1 && c.layers[0].id == bottomID)
        #expect(c.activeLayer.color(x: 0, y: 0) == .black)
    }
}

@Suite struct IOTests {
    @Test func pngRoundTripKeepsAlpha() throws {
        let c = Canvas(width: 5, height: 5, background: nil)
        c.activeLayer.draw { $0.setFillColor(srgb(0, 0, 1)); $0.fill(CGRect(x: 1, y: 1, width: 2, height: 2)) }
        let data = try ImageCodec.export(c, as: .png)
        let back = ImageCodec.canvas(from: try ImageCodec.load(data: data))
        #expect(back.activeLayer.color(x: 1, y: 1).hexString() == "#0000FF")
        #expect(back.activeLayer.color(x: 4, y: 4).a == 0)
    }

    @Test func everyAdvertisedWritableFormatRoundTrips() throws {
        let c = Canvas(width: 16, height: 16)
        for t in ImageCodec.preferredExportTypes {
            let data = try ImageCodec.export(c, as: t)
            #expect(data.count > 0, "\(t.identifier)")
            let loaded = try ImageCodec.load(data: data, typeHint: t)
            #expect(loaded.image.width > 0, "\(t.identifier)")
        }
    }

    @Test func pdfImportHonorsCropAndRotation() throws {
        let paint = "0 0 0 rg 10 5 36 36 re f"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 160 100] /CropBox [10 5 154 77] /Rotate 90 /Contents 4 0 R >>",
            "<< /Length \(paint.utf8.count) >>\nstream\n\(paint)\nendstream",
        ]
        var pdf = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 5\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d 00000 n \n", offset) }
        pdf += "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"

        let canvas = ImageCodec.canvas(from: try ImageCodec.load(data: Data(pdf.utf8)))
        #expect(canvas.width == 150 && canvas.height == 300)
        #expect(canvas.activeLayer.color(x: 20, y: 20) == .black)
        #expect(canvas.activeLayer.color(x: 20, y: 200) == .white)
    }

    @Test func projectRoundTrip() throws {
        let c = Canvas(width: 6, height: 4)
        let l = LayerOps.add(c, name: "Haut")
        l.opacity = 0.5; l.isLocked = true
        l.draw { $0.setFillColor(srgb(1, 0, 0)); $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2)) }
        c.dpi = 300
        c.metadata["auteur"] = "test"
        let back = try ProjectFormat.decode(try ProjectFormat.encode(c))
        #expect(back.width == 6 && back.height == 4 && back.layers.count == 2)
        #expect(back.layers[1].name == "Haut" && back.layers[1].opacity == 0.5 && back.layers[1].isLocked)
        #expect(back.layers[1].color(x: 1, y: 1).hexString() == "#FF0000")
        #expect(back.dpi == 300 && back.metadata["auteur"] == "test")
    }

    @Test func rejectsGarbage() {
        #expect(throws: (any Error).self) { try ProjectFormat.decode(Data("hello".utf8)) }
        #expect(throws: (any Error).self) { try ImageCodec.load(data: Data([1, 2, 3])) }
    }
}

@Suite struct ShapeAndBrushTests {
    @Test func everyShapeProducesAPath() {
        let r = CGRect(x: 0, y: 0, width: 100, height: 80)
        for k in ShapeKind.allCases where k.isRectBased {
            #expect(!k.path(in: r).isEmpty, "\(k)")
            #expect(k.path(in: r).boundingBoxOfPath.width > 10, "\(k)")
        }
    }

    @Test func squareConstraint() {
        let r = ShapeGeometry.dragRect(from: .zero, to: CGPoint(x: 30, y: 10), square: true)
        #expect(r.width == 30 && r.height == 30)
    }

    @Test func bresenhamIsContinuous() {
        let pts = LineRaster.points(from: (0, 0), to: (17, 5))
        #expect(pts.first! == (0, 0) && pts.last! == (17, 5))
        for i in 1..<pts.count { #expect(abs(pts[i].0 - pts[i - 1].0) <= 1 && abs(pts[i].1 - pts[i - 1].1) <= 1) }
    }

    @Test func fastStrokeHasNoGaps() {
        let l = RasterLayer(width: 200, height: 20, name: "t")
        var b = BrushRenderer(kind: .brush, size: 6, color: CGColor(gray: 0, alpha: 1))
        b.addPoint(CGPoint(x: 5, y: 10), in: l.context)
        b.addPoint(CGPoint(x: 195, y: 10), in: l.context) // one huge jump
        for x in stride(from: 6, to: 195, by: 3) { #expect(l.color(x: x, y: 10).a > 0.9, "gap at \(x)") }
    }

    @Test func everyBrushPaints() {
        for k in BrushKind.allCases {
            let l = RasterLayer(width: 60, height: 60, name: "t")
            var b = BrushRenderer(kind: k, size: 12, color: CGColor(gray: 0, alpha: 1))
            b.addPoint(CGPoint(x: 10, y: 30), in: l.context)
            b.addPoint(CGPoint(x: 50, y: 30), in: l.context)
            #expect(l.opaqueBounds() != nil, "\(k)")
        }
    }
}

@Suite struct SelectionTests {
    @Test func extractAndErase() {
        let l = RasterLayer(width: 10, height: 10, name: "t")
        l.fill(.black)
        let region = SelectionRegion(rect: CGRect(x: 2, y: 2, width: 3, height: 3))
        let (img, r) = SelectionOps.extract(from: l, region: region)!
        #expect(img.width == 3 && r == PixelRect(x: 2, y: 2, width: 3, height: 3))
        SelectionOps.erase(l, region: region)
        #expect(l.color(x: 3, y: 3).a == 0 && l.color(x: 6, y: 6) == .black)
    }

    @Test func invertedSelection() {
        let l = RasterLayer(width: 10, height: 10, name: "t")
        l.fill(.black)
        let inv = SelectionRegion(rect: CGRect(x: 2, y: 2, width: 3, height: 3)).inverted(canvas: l.bounds)
        SelectionOps.erase(l, region: inv)
        #expect(l.color(x: 3, y: 3) == .black && l.color(x: 8, y: 8).a == 0)
    }
}

/// sRGB color helper (tests must not use device-generic RGB).
func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, 1])!
}

@Suite struct CheapHistoryTests {
    private func paint(_ l: RasterLayer, _ x: Int, _ hist: History, _ c: CGColor) {
        let rec = PixelEditRecorder(layer: l, rect: PixelRect(x: x, y: 0, width: 1, height: 1))!
        l.draw { $0.setFillColor(c); $0.fill(CGRect(x: x, y: 0, width: 1, height: 1)) }
        hist.record("p", [rec.finish(layer: l)!])
    }

    @Test func layerStackUndoAfterLaterEdits() {
        let c = Canvas(width: 4, height: 1)
        let h = History()
        // add layer (by reference)
        var before = c.layers, ab = c.activeLayerIndex
        let top = LayerOps.add(c)
        h.record("add", [.layerStack(before: before, after: c.layers, activeBefore: ab, activeAfter: c.activeLayerIndex)])
        paint(top, 0, h, srgb(1, 0, 0))
        // merge down (top into bottom), then edit the merged layer
        before = c.layers; ab = c.activeLayerIndex
        LayerOps.mergeDown(c, at: 1)
        h.record("merge", [.layerStack(before: before, after: c.layers, activeBefore: ab, activeAfter: c.activeLayerIndex)])
        paint(c.layers[0], 1, h, srgb(0, 0, 1))
        #expect(c.layers.count == 1 && c.activeLayer.color(x: 0, y: 0).hexString() == "#FF0000")
        h.undo(on: c) // blue pixel
        h.undo(on: c) // merge
        #expect(c.layers.count == 2 && c.layers[0].color(x: 0, y: 0) == .white && c.layers[0].color(x: 1, y: 0) == .white)
        #expect(c.layers[1].color(x: 0, y: 0).hexString() == "#FF0000")
        h.undo(on: c); h.undo(on: c)
        #expect(c.layers.count == 1 && c.layers[0].color(x: 0, y: 0) == .white)
        for _ in 0..<4 { h.redo(on: c) }
        #expect(c.layers.count == 1 && c.activeLayer.color(x: 0, y: 0).hexString() == "#FF0000"
                && c.activeLayer.color(x: 1, y: 0).hexString() == "#0000FF")
    }

    @Test func invertibleOperation() {
        let c = Canvas(width: 3, height: 2)
        c.activeLayer.draw { $0.setFillColor(srgb(1, 0, 0)); $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let h = History()
        Transforms.rotate(c, quarterTurns: 1)
        h.record("rot", [.operation(forward: { Transforms.rotate($0, quarterTurns: 1) }, backward: { Transforms.rotate($0, quarterTurns: 3) })])
        h.undo(on: c)
        #expect(c.width == 3 && c.activeLayer.color(x: 0, y: 0).hexString() == "#FF0000")
        h.redo(on: c)
        #expect(c.width == 2 && c.activeLayer.color(x: 1, y: 0).hexString() == "#FF0000")
    }
}

@Suite struct SVGSanitizerTests {
    @Test func stripsDangerousContent() throws {
        let evil = """
        Voici le dessin :
        ```svg
        <!DOCTYPE svg [<!ENTITY x SYSTEM "file:///etc/passwd">]>
        <svg xmlns="http://www.w3.org/2000/svg" width="120" height="80" onload="alert(1)">
          <script>alert(2)</script>
          <foreignObject><div>hi</div></foreignObject>
          <image href="https://evil.example/track.png"/>
          <image xlink:href="file:///etc/passwd"/>
          <use href="#ok"/>
          <rect id="ok" style="fill:url(https://evil.example/a)" width="10" height="10"/>
          <a href="javascript:alert(3)"><circle r="3"/></a>
        </svg>
        ```
        """
        let s = try SVGSanitizer.sanitize(evil)
        for bad in ["<script", "onload", "foreignObject", "evil.example", "file://", "javascript:", "ENTITY"] {
            #expect(!s.contains(bad), "\(bad) survived")
        }
        #expect(s.contains("href=\"#ok\"") && s.hasPrefix("<svg") && s.hasSuffix("</svg>"))
        #expect(!s.contains("<image"), "external <image> elements must be removed entirely")
        let embedded = try SVGSanitizer.sanitize("<svg><image href=\"data:image/png;base64,AAAA\" width=\"1\"/></svg>")
        #expect(embedded.contains("<image"))
        #expect(SVGSanitizer.intrinsicSize(s)! == (120, 80))
    }

    @Test func viewBoxSizeAndRejection() {
        #expect(SVGSanitizer.intrinsicSize("<svg viewBox=\"0 0 300 150\"></svg>")! == (300, 150))
        #expect(throws: (any Error).self) { try SVGSanitizer.sanitize("no svg here") }
    }
}

@Suite struct AnimationTests {
    @Test func gifRoundTripKeepsFramesAndDelay() throws {
        let c = Canvas(width: 8, height: 8, background: nil)
        c.activeLayer.fill(.white)
        let l2 = LayerOps.add(c); l2.fill(.black)
        let l3 = LayerOps.add(c); l3.draw { $0.setFillColor(srgb(1, 0, 0)); $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        let data = try Animation.encodeGIF(c, delay: 0.25)
        let frames = try Animation.frames(from: data)
        #expect(frames.count == 3)
        #expect(abs(frames[1].delay - 0.25) < 0.011)
        let back = Animation.canvas(from: frames)!
        #expect(back.layers.count == 3 && back.layers[0].isVisible && !back.layers[1].isVisible)
        #expect(back.layers[1].color(x: 4, y: 4) == .black)
        #expect(back.layers[2].color(x: 4, y: 4).r > 0.9)
    }
}

@Suite struct AuditRegressionTests {
    @Test func pixelRectNeverTrapsOnDegenerateRects() {
        #expect(PixelRect(CGRect.null).isEmpty)
        #expect(PixelRect(CGRect.infinite).isEmpty)
        #expect(PixelRect(CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)).isEmpty)
        let empty = SelectionRegion(path: CGMutablePath())
        #expect(empty.pixelBounds(clippedTo: PixelRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
    }

    @Test func svgNamespacePrefixesAreFiltered() throws {
        let evil = """
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:svg="http://www.w3.org/2000/svg" xmlns:a="http://www.w3.org/1999/xlink">
        <svg:script>alert(1)</svg:script><svg:image a:href="http://tracker.example/x.png"/>
        <use a:href="file:///etc/passwd"/><rect svg:onload="x()" width="1" height="1"/>
        <set attributeName="href" to="javascript:alert(1)"/></svg>
        """
        let s = try SVGSanitizer.sanitize(evil)
        #expect(!s.contains("script") && !s.contains("tracker") && !s.contains("passwd") && !s.contains("onload") && !s.contains("<set"))
    }

    @Test func geometryHistoryUsesReferencesAndRestoresExactly() {
        let c = Canvas(width: 40, height: 30)
        c.activeLayer.draw { $0.setFillColor(srgb(1, 0, 0)); $0.fill(CGRect(x: 5, y: 5, width: 10, height: 10)) }
        let before = c.layers, size = c.bounds
        c.layers = before.map { $0.shallowClone() }
        Transforms.crop(c, to: PixelRect(x: 5, y: 5, width: 10, height: 10))
        #expect(!c.layers[0].sharesStorage(with: before[0]))
        let h = History()
        h.record("crop", [.geometry(before: before, after: c.layers, sizeBefore: size, sizeAfter: c.bounds, activeBefore: 0, activeAfter: 0)])
        #expect(c.width == 10 && c.layers[0].color(x: 0, y: 0).r > 0.99)
        h.undo(on: c)
        #expect(c.width == 40 && c.height == 30 && c.layers[0].color(x: 0, y: 0) == .white && c.layers[0].color(x: 6, y: 6).r > 0.99)
        h.redo(on: c)
        #expect(c.width == 10 && c.height == 10)
    }

    @Test func compositeColorMatchesRealComposite() {
        let c = Canvas(width: 4, height: 4)
        let top = LayerOps.add(c)
        top.opacity = 0.5
        top.fill(RGBAColor(r: 0, g: 0, b: 1, a: 0.8))
        let fast = c.compositeColor(x: 1, y: 1)
        let probe = RasterLayer(width: 4, height: 4, name: "p")
        probe.draw { $0.drawUpright(c.compositeImage()!, in: CGRect(x: 0, y: 0, width: 4, height: 4)) }
        let ref = probe.color(x: 1, y: 1)
        #expect(abs(fast.r - ref.r) < 0.02 && abs(fast.b - ref.b) < 0.02 && abs(fast.a - ref.a) < 0.02)
    }

    @Test func sizeLimitsAndUntrustedNumbers() {
        #expect(ImageCodec.fits(1000, 1000))
        #expect(!ImageCodec.fits(32_768, 32_768))        // each side OK, total over the pixel budget
        #expect(!ImageCodec.fits(0, 10))
        #expect(ImageCodec.sanitizedDPI(.nan) == 72 && ImageCodec.sanitizedDPI(-3) == 72 && ImageCodec.sanitizedDPI(300) == 300)
        #expect(Transforms.skewedSize(width: 100, height: 100, horizontal: 90, vertical: 0) == nil)
        #expect(Transforms.rotatedSize(width: 100, height: 50, degrees: .infinity) == nil)
        let r = Transforms.rotatedSize(width: 100, height: 50, degrees: 90)!
        #expect(r.0 == 50 && r.1 == 100)
        let c = Canvas(width: 10, height: 10)
        Transforms.resizeCanvas(c, width: 32_768, height: 32_768)   // refused, no allocation
        #expect(c.width == 10)
    }
}
