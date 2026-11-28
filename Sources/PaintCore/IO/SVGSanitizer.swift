import Foundation

/// Makes untrusted SVG (files, AI output) safe to rasterise: removes scripts, event handlers,
/// foreign content and every reference outside the document, so rendering never executes code
/// or touches the network / file system.
public enum SVGSanitizer {
    public static let maxBytes = 8 * 1024 * 1024

    public enum SVGError: LocalizedError {
        case notSVG, tooLarge
        public var errorDescription: String? {
            switch self {
            case .notSVG: return "Aucun document SVG valide n'a été trouvé."
            case .tooLarge: return "Le document SVG est trop volumineux."
            }
        }
    }

    /// Extracts the first `<svg …>…</svg>` document from free text (e.g. a model reply wrapped in markdown).
    public static func extractSVG(from text: String) -> String? {
        guard let start = text.range(of: "<svg", options: .caseInsensitive),
              let end = text.range(of: "</svg>", options: [.caseInsensitive, .backwards]), end.lowerBound > start.lowerBound
        else { return nil }
        return String(text[start.lowerBound..<end.upperBound])
    }

    public static func sanitize(_ input: String) throws -> String {
        guard input.utf8.count <= maxBytes else { throw SVGError.tooLarge }
        guard var s = extractSVG(from: input) else { throw SVGError.notSVG }
        // Whole elements whose content is dangerous.
        // Element names may carry a namespace prefix (<svg:script>), hence the optional "(?:[\w.-]+:)?".
        let ns = "(?:[\\w.-]+:)?"
        for tag in ["script", "foreignObject", "iframe", "object", "embed", "audio", "video", "handler", "listener", "set", "animate"] {   // <set>/<animate> can rewrite href at render time
            s = replace(s, "<\(ns)\(tag)\\b[^>]*>[\\s\\S]*?</\(ns)\(tag)\\s*>", "")
            s = replace(s, "<\(ns)\(tag)\\b[^>]*/?>", "")
        }
        // <image>/<feImage> are kept only when they embed raster data; otherwise the whole element goes
        // (an <image> without a usable source also breaks the system SVG renderer).
        s = removeElements(s, names: ["image", "feImage"]) { tag in
            tag.range(of: "href\\s*=\\s*[\"']data:image/(png|jpe?g|gif|webp);base64,", options: [.regularExpression, .caseInsensitive]) == nil
        }
        // DOCTYPE / entities (billion laughs, external entities).
        s = replace(s, "<!DOCTYPE[\\s\\S]*?(\\[[\\s\\S]*?\\])?\\s*>", "")
        s = replace(s, "<!ENTITY[\\s\\S]*?>", "")
        // Event handlers: onload=, onclick=…
        s = replace(s, "\\s(?:[\\w.-]+:)?on[a-zA-Z]+\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", "")
        // References: keep only internal (#id) and embedded raster data URIs.
        s = replace(s, "\\s(?:[\\w.-]+:)?(href|src)\\s*=\\s*(\"(?!#|data:image/(png|jpe?g|gif|webp);base64,)[^\"]*\"|'(?!#|data:image/(png|jpe?g|gif|webp);base64,)[^']*')", "")
        // CSS url(...) pointing outside the document, @import.
        s = replace(s, "url\\(\\s*['\"]?(?!#)[^)]*\\)", "none")
        s = replace(s, "@import[^;]*;?", "")
        s = replace(s, "javascript:", "")
        return s
    }

    /// Canvas size suggested by the SVG (width/height or viewBox), if any.
    public static func intrinsicSize(_ svg: String) -> (Double, Double)? {
        func attr(_ name: String) -> String? {
            guard let r = try? NSRegularExpression(pattern: "<svg[^>]*\\s\(name)\\s*=\\s*[\"']([^\"']+)[\"']", options: .caseInsensitive),
                  let m = r.firstMatch(in: svg, range: NSRange(svg.startIndex..., in: svg)),
                  let rr = Range(m.range(at: 1), in: svg) else { return nil }
            return String(svg[rr])
        }
        func number(_ s: String?) -> Double? {
            guard let s else { return nil }
            let digits = s.prefix { "0123456789.".contains($0) }
            return Double(digits)
        }
        if let w = number(attr("width")), let h = number(attr("height")), w > 0, h > 0, !(attr("width") ?? "").hasSuffix("%") { return (w, h) }
        if let vb = attr("viewBox") {
            let p = vb.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            if p.count == 4, p[2] > 0, p[3] > 0 { return (p[2], p[3]) }
        }
        return nil
    }

    /// Removes `<name …/>` or `<name …>…</name>` elements whose opening tag matches `predicate`.
    private static func removeElements(_ s: String, names: [String], where predicate: (String) -> Bool) -> String {
        var out = s
        for name in names {
            guard let r = try? NSRegularExpression(pattern: "<(?:[\\w.-]+:)?\(name)\\b[^>]*?(/>|>[\\s\\S]*?</(?:[\\w.-]+:)?\(name)\\s*>)", options: .caseInsensitive) else { continue }
            let ns = out as NSString
            let matches = r.matches(in: out, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let whole = ns.substring(with: m.range)
                let openTag = String(whole.prefix { $0 != ">" })
                if predicate(openTag) { out = (out as NSString).replacingCharacters(in: m.range, with: "") }
            }
        }
        return out
    }

    private static func replace(_ s: String, _ pattern: String, _ with: String) -> String {
        guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        return r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
    }
}
