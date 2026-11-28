import AppKit

/// Pixel rulers (top and left), following scroll and zoom.
final class PixelRulerView: NSView {
    let horizontal: Bool
    weak var canvasView: CanvasView?
    var cursorImagePos: CGFloat? { didSet { needsDisplay = true } }
    static let thickness: CGFloat = 18

    init(horizontal: Bool) {
        self.horizontal = horizontal
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        (horizontal ? heightAnchor : widthAnchor).constraint(equalToConstant: PixelRulerView.thickness).isActive = true
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        NSColor.separatorColor.setFill()
        (horizontal ? NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1) : NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height)).fill()
        guard let cv = canvasView, let clip = cv.enclosingScrollView?.contentView else { return }
        let zoom = cv.zoom
        let origin = cv.imageOrigin
        // Image coordinate at ruler position 0.
        let start = horizontal ? (clip.bounds.minX - origin.x) / zoom : (clip.bounds.minY - origin.y) / zoom
        let length = horizontal ? bounds.width : bounds.height
        let steps: [CGFloat] = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000]
        let major = steps.first { $0 * zoom >= 60 } ?? 5000
        let minor = major / 5
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.secondaryLabelColor]
        var v = (start / minor).rounded(.down) * minor
        NSColor.tertiaryLabelColor.setFill()
        while (v - start) * zoom < length {
            let pos = (v - start) * zoom
            let isMajor = v.truncatingRemainder(dividingBy: major) == 0
            let tick: CGFloat = isMajor ? 8 : 4
            if horizontal {
                NSRect(x: pos, y: bounds.maxY - tick, width: 1, height: tick).fill()
                if isMajor { ("\(Int(v))" as NSString).draw(at: NSPoint(x: pos + 2, y: 1), withAttributes: attrs) }
            } else {
                NSRect(x: bounds.maxX - tick, y: pos, width: tick, height: 1).fill()
                if isMajor { ("\(Int(v))" as NSString).draw(at: NSPoint(x: 1, y: pos + 1), withAttributes: attrs) }
            }
            v += minor
        }
        if let c = cursorImagePos {
            NSColor.systemRed.setFill()
            let pos = (c - start) * zoom
            (horizontal ? NSRect(x: pos, y: 0, width: 1, height: bounds.height) : NSRect(x: 0, y: pos, width: bounds.width, height: 1)).fill()
        }
    }
}
