#if QA_HOOKS
import AppKit
import PaintCore

/// Development / QA aid, only active when the MPS_SNAPSHOT environment variable is set.
/// Optionally plays a small script of real tool interactions (MPS_SCRIPT) through the same
/// event path as the mouse, renders the window to a PNG and quits.
enum DevSnapshot {
    static func run(output: String, script: String?, attempt: Int = 0) {
        guard let wc = NSApp.windows.compactMap({ $0.windowController as? DocumentWindowController }).first,
              let window = wc.window else {
            if attempt < 60 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { run(output: output, script: script, attempt: attempt + 1) }
                return
            }
            print("no window"); exit(2)
        }
        if let script { play(script, on: wc) }
        waitAI(wc) { snapshot(wc, window, output) }
    }

    /// Waits (up to 3 min) for a running AI task, so its result is in the snapshot.
    static func waitAI(_ wc: DocumentWindowController, tries: Int = 0, _ done: @escaping () -> Void) {
        if wc.isRunningAI, tries < 720 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { waitAI(wc, tries: tries + 1, done) }
        } else { done() }
    }

    static func snapshot(_ wc: DocumentWindowController, _ window: NSWindow, _ output: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
            // Real on-screen capture when allowed (needs Screen Recording permission), else offscreen render.
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", output]
            try? p.run(); p.waitUntilExit()
            if p.terminationStatus != 0 || !FileManager.default.fileExists(atPath: output) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output))
            }
            // Other visible windows (sheets, preferences…) → output-1.png, output-2.png…
            var n = 0
            for other in NSApp.windows where other !== window && other.isVisible && other.frame.width > 50 {
                n += 1
                let q = Process()
                q.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                q.arguments = ["-x", "-o", "-l", "\(other.windowNumber)", output.replacingOccurrences(of: ".png", with: "-\(n).png")]
                try? q.run(); q.waitUntilExit()
                print("WINDOW \(n) \(other.title) \(other.frame.size)")
            }
            if let doc = wc.document as? PaintDocument {
                let c = doc.canvas
                print("SNAPSHOT ok canvas=\(c.width)x\(c.height) layers=\(c.layers.count) undo=\(doc.history.undoStack.count) zoom=\(wc.canvasView.zoom)")
                if let probe = ProcessInfo.processInfo.environment["MPS_PROBE"] {
                    for p in probe.split(separator: ";") {
                        let xy = p.split(separator: ",").compactMap { Int($0) }
                        if xy.count == 2 { print("PIXEL \(xy[0]),\(xy[1]) = \(c.compositeColor(x: xy[0], y: xy[1]).hexString(includeAlpha: true))") }
                    }
                }
            }
            NSApp.terminate(nil)
            exit(0)
        }
    }

    /// Script: commands separated by ";" — e.g. "tool pencil;drag 10,10 200,10;tool shape;shape ellipse;drag 50,50 150,120;commit"
    static func play(_ script: String, on wc: DocumentWindowController) {
        let cv = wc.canvasView!
        func ev(_ x: Double, _ y: Double, secondary: Bool = false, shift: Bool = false) -> PointerEvent {
            PointerEvent(p: CGPoint(x: x, y: y), secondary: secondary, shift: shift, option: false, command: false, pressure: 1, clickCount: 1)
        }
        for raw in script.split(separator: ";") {
            let parts = raw.split(separator: " ").map(String.init)
            guard let cmd = parts.first else { continue }
            let nums = parts.dropFirst().flatMap { $0.split(separator: ",").compactMap { Double($0) } }
            switch cmd {
            case "tool": cv.selectTool(named: parts[1])
            case "brush": wc.state.brush = BrushKind(rawValue: parts[1]) ?? .brush
            case "shape": wc.state.shape = ShapeKind(rawValue: parts[1]) ?? .rectangle
            case "fillstyle": wc.state.shapeFill = ShapeStyle(rawValue: parts[1]) ?? .solid
            case "size": wc.state.size = CGFloat(nums.first ?? 3)
            case "color": if let c = RGBAColor(hex: parts[1]) { wc.state.primary = c }
            case "color2": if let c = RGBAColor(hex: parts[1]) { wc.state.secondary = c }
            case "drag":
                guard nums.count >= 4 else { continue }
                cv.activeTool.mouseDown(ev(nums[0], nums[1]))
                let steps = 12
                for i in 1...steps {
                    let t = Double(i) / Double(steps)
                    cv.activeTool.mouseDragged(ev(nums[0] + (nums[2] - nums[0]) * t, nums[1] + (nums[3] - nums[1]) * t))
                }
                cv.activeTool.mouseUp(ev(nums[2], nums[3]))
            case "click": if nums.count >= 2 { cv.activeTool.mouseDown(ev(nums[0], nums[1])); cv.activeTool.mouseUp(ev(nums[0], nums[1])) }
            case "commit": cv.commitAll()
            case "undo": wc.undo(nil)
            case "redo": wc.redo(nil)
            case "addlayer": wc.addLayer(nil)
            case "selectall": wc.selectAll(nil)
            case "rotate90": wc.rotate90(nil)
            case "flipH": wc.flipHorizontal(nil)
            case "zoom": cv.setZoom(CGFloat(nums.first ?? 1))
            case "mac": Prefs.interfaceMode = .mac
            case "paint": Prefs.interfaceMode = .paint
            case "rulers": Prefs.showRulers = true
            case "crop": wc.cropToSelection(nil)
            case "resize": if nums.count >= 2 { wc.paintDocument.performGeometry("resize") { Transforms.resize($0, width: Int(nums[0]), height: Int(nums[1]), resampling: .high) } }
            case "rotate": if let d = nums.first { wc.paintDocument.performGeometry("rotate") { Transforms.rotate($0, degrees: d, background: .white) } }
            case "pick": if nums.count >= 2 { print("PICK \(wc.paintDocument.canvas.compositeColor(x: Int(nums[0]), y: Int(nums[1])).hexString(includeAlpha: true))") }
            case "fits": if nums.count >= 2 { print("FITS \(wc.checkFits(Int(nums[0]), Int(nums[1])))") }
            case "opengroup":   // opengroup <title…>
                let name = parts.dropFirst().joined(separator: " ")
                func find(_ v: NSView) -> RibbonGroup? {
                    if let g = v as? RibbonGroup, g.title == name { return g }
                    for s in v.subviews { if let g = find(s) { return g } }
                    return nil
                }
                find(wc.window!.contentView!)?.showPopover()
            case "prefs": (NSApp.delegate as? AppDelegate)?.showPreferences(tab: parts.count > 1 ? parts[1] : nil)
            case "aidialog": if let t = AITask(rawValue: parts[1]) { wc.debugShowAIDialog(t) }
            case "dumpribbon":
                func walk(_ v: NSView) {
                    if let g = v as? RibbonGroup {
                        print("GROUP \(g.title) frame=\(g.frame) collapsed=\(g.isCollapsed)")
                        for s in g.subviews { print("   \(type(of: s)) frame=\(s.frame) hidden=\(s.isHidden)") }
                    }
                    v.subviews.forEach(walk)
                }
                wc.window!.layoutIfNeeded(); walk(wc.window!.contentView!)
            case "winsize": if nums.count >= 2 { wc.window?.setContentSize(NSSize(width: nums[0], height: nums[1])); wc.window?.layoutIfNeeded() }
            case "aiconfig":   // aiconfig <id> <baseURL> <model> [key]
                if let i = AIProviderStore.shared.providers.firstIndex(where: { $0.id == parts[1] }) {
                    AIProviderStore.shared.providers[i].baseURL = parts[2]
                    AIProviderStore.shared.providers[i].model = parts[3]
                    AIProviderStore.shared.providers[i].enabled = true
                    if parts.count > 4 { Keychain.set(parts[4], for: parts[1]) }
                    UserDefaults.standard.set(true, forKey: "aiConsent.\(parts[1])")
                }
            case "ai":   // ai <task> <providerID> <prompt…>
                if let t = AITask(rawValue: parts[1]) { wc.debugRunAI(t, providerID: parts[2], prompt: parts.dropFirst(3).joined(separator: " ")) }
            case "selectrect": if nums.count >= 4 { cv.selection = SelectionRegion(rect: CGRect(x: nums[0], y: nums[1], width: nums[2], height: nums[3])) }
            case "saveas":   // saveas <path> <uti>
                let doc = wc.paintDocument
                doc.save(to: URL(fileURLWithPath: parts[1]), ofType: parts[2], for: .saveAsOperation) { err in
                    print(err.map { "SAVE error \($0)" } ?? "SAVE ok \(parts[1])")
                }
            case "revert":
                do { try wc.paintDocument.revert(toContentsOf: wc.paintDocument.fileURL!, ofType: wc.paintDocument.fileType!); print("REVERT ok") }
                catch { print("REVERT error \(error)") }
            case "text":
                cv.selectTool(named: "text")
                cv.activeTool.mouseDown(ev(nums[0], nums[1]))
                if let tv = cv.subviews.compactMap({ $0 as? TextBoxView }).first?.textView {
                    tv.insertText(parts.dropFirst(2).joined(separator: " "), replacementRange: NSRange(location: NSNotFound, length: 0))
                }
            default: print("unknown command \(cmd)")
            }
        }
    }
}
#endif
