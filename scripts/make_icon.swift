// Generates the original application icon (1024×1024 PNG). Usage: swift make_icon.swift out.png
import AppKit

let size = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let s = CGFloat(size)
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }

// Rounded-square background with a soft gradient.
let bg = CGPath(roundedRect: CGRect(x: 100, y: 100, width: s - 200, height: s - 200), cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.addPath(bg); ctx.clip()
let grad = CGGradient(colorsSpace: space, colors: [c(0.20, 0.47, 0.96), c(0.47, 0.30, 0.90)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
ctx.restoreGState()

// White canvas sheet.
let sheet = CGRect(x: 230, y: 260, width: 564, height: 470)
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: c(0, 0, 0, 0.3))
ctx.setFillColor(c(1, 1, 1)); ctx.addPath(CGPath(roundedRect: sheet, cornerWidth: 28, cornerHeight: 28, transform: nil)); ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

// Paint strokes on the sheet.
ctx.setLineCap(.round); ctx.setLineWidth(46)
let strokes: [(CGColor, [CGPoint])] = [
    (c(0.93, 0.26, 0.26), [CGPoint(x: 300, y: 620), CGPoint(x: 420, y: 680), CGPoint(x: 540, y: 600)]),
    (c(1.0, 0.76, 0.10), [CGPoint(x: 300, y: 500), CGPoint(x: 450, y: 560), CGPoint(x: 600, y: 470)]),
    (c(0.16, 0.70, 0.36), [CGPoint(x: 310, y: 380), CGPoint(x: 470, y: 430), CGPoint(x: 700, y: 350)]),
]
for (col, p) in strokes {
    ctx.setStrokeColor(col)
    ctx.move(to: p[0]); ctx.addQuadCurve(to: p[2], control: p[1]); ctx.strokePath()
}

// Brush: handle + ferrule + tip, diagonal.
ctx.saveGState()
ctx.translateBy(x: 690, y: 560); ctx.rotate(by: -.pi / 4.2)
ctx.setFillColor(c(0.55, 0.33, 0.18)); ctx.addPath(CGPath(roundedRect: CGRect(x: -34, y: 40, width: 68, height: 330), cornerWidth: 34, cornerHeight: 34, transform: nil)); ctx.fillPath()
ctx.setFillColor(c(0.80, 0.82, 0.86)); ctx.fill(CGRect(x: -40, y: -40, width: 80, height: 90))
ctx.setFillColor(c(0.12, 0.12, 0.14))
ctx.move(to: CGPoint(x: -40, y: -40)); ctx.addQuadCurve(to: CGPoint(x: 0, y: -170), control: CGPoint(x: -50, y: -120))
ctx.addQuadCurve(to: CGPoint(x: 40, y: -40), control: CGPoint(x: 50, y: -120)); ctx.closePath(); ctx.fillPath()
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("icon written to \(out)")
