import AppKit
import CoreGraphics
import Foundation
import PaintCore
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(ImagePlayground)
import ImagePlayground
#endif

enum AIError: LocalizedError {
    case notConfigured(String), missingKey(String), unsupported(String), http(Int, String), badResponse(String)
    case refused(String), unavailable(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured(let p): return trf("Le fournisseur %@ n'est pas configuré.", p)
        case .missingKey(let p): return trf("Clé d'API manquante pour %@ (Réglages › IA).", p)
        case .unsupported(let s): return s
        case .http(let code, let msg): return "HTTP \(code) — \(msg)"
        case .badResponse(let s): return trf("Réponse inattendue du fournisseur : %@", s)
        case .refused(let s): return trf("Le modèle a refusé la demande. %@", s)
        case .unavailable(let s): return s
        }
    }
}

/// Uniform interface over every provider.
protocol AIClient {
    /// Text completion. `image` is PNG data when vision is needed.
    func complete(system: String, prompt: String, image: Data?) async throws -> String
    func generateImage(prompt: String, size: CGSize) async throws -> CGImage
    /// Inpainting: `image` and `mask` are PNGs of the same size; transparent mask pixels are regenerated.
    func editImage(image: Data, mask: Data, prompt: String) async throws -> CGImage
    func listModels() async throws -> [String]
}

extension AIClient {
    func generateImage(prompt: String, size: CGSize) async throws -> CGImage { throw AIError.unsupported(tr("Ce fournisseur ne génère pas d'images.")) }
    func editImage(image: Data, mask: Data, prompt: String) async throws -> CGImage { throw AIError.unsupported(tr("Ce fournisseur ne sait pas modifier une zone d'image.")) }
    func listModels() async throws -> [String] { [] }
}

enum AIClientFactory {
    static func make(_ c: AIProviderConfig) throws -> AIClient {
        let key = Keychain.get(c.id)
        if c.needsAPIKey && (key ?? "").isEmpty { throw AIError.missingKey(c.name) }
        switch c.kind {
        case .appleIntelligence: return AppleIntelligenceClient()
        case .ollama: return OllamaClient(config: c)
        case .openAICompatible, .openAI: return OpenAIClient(config: c, key: key)
        case .anthropic: return AnthropicClient(config: c, key: key ?? "")
        }
    }
}

// MARK: - HTTP helpers

/// Refuses redirects that change host or downgrade to http: API keys and images must never be
/// forwarded to a server the user did not configure.
final class SameOriginRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let from = task.originalRequest?.url, to = request.url
        let same = from?.host?.lowercased() == to?.host?.lowercased() && from?.port == to?.port
            && (to?.scheme == "https" || from?.scheme == to?.scheme)
        completionHandler(same ? request : nil)
    }
}

enum HTTP {
    static let maxResponseBytes = 64 * 1024 * 1024
    private static let redirectPolicy = SameOriginRedirects()
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral          // no cookies, no disk cache
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 600
        cfg.httpShouldSetCookies = false
        cfg.urlCache = nil
        return URLSession(configuration: cfg, delegate: redirectPolicy, delegateQueue: nil)
    }()

    static func url(_ base: String, _ path: String) throws -> URL {
        let b = base.trimmingCharacters(in: .whitespaces)
        let trimmed = b.hasSuffix("/") ? String(b.dropLast()) : b
        guard let u = URL(string: trimmed + path), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = u.host, !host.isEmpty, u.user == nil, u.password == nil else {
            throw AIError.notConfigured(base)
        }
        // Clear-text HTTP only towards this Mac or the local network (keys / images would be readable on the way).
        if scheme == "http", NetworkScope.classify(host: host) == .internet {
            throw AIError.unavailable(tr("HTTPS obligatoire pour un serveur sur Internet"))
        }
        return u
    }

    static func json(_ url: URL, method: String = "POST", headers: [String: String] = [:], body: [String: Any]?) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = method
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return try await send(req)
    }

    static func send(_ req: URLRequest) async throws -> [String: Any] {
        let (data, resp) = try await session.data(for: req)
        guard data.count <= maxResponseBytes else { throw AIError.badResponse(tr("réponse trop volumineuse")) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(code) else {
            // Most providers: {"error": {"message": …}} ; Ollama: {"error": "…"}
            let msg = ((obj?["error"] as? [String: Any])?["message"] as? String) ?? (obj?["error"] as? String)
                ?? String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw AIError.http(code, msg)
        }
        guard let obj else { throw AIError.badResponse(String(data: data.prefix(200), encoding: .utf8) ?? "") }
        return obj
    }

    static func multipart(_ url: URL, headers: [String: String], fields: [String: String], files: [(name: String, filename: String, data: Data)]) async throws -> [String: Any] {
        let boundary = "MPS-\(UUID().uuidString)"
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (k, v) in fields { add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n") }
        for f in files {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(f.name)\"; filename=\"\(f.filename)\"\r\nContent-Type: image/png\r\n\r\n")
            body.append(f.data); add("\r\n")
        }
        add("--\(boundary)--\r\n")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return try await send(req)
    }

    static func decodeImage(b64: String) throws -> CGImage {
        guard b64.utf8.count <= maxResponseBytes, let d = Data(base64Encoded: b64), let img = try? ImageCodec.load(data: d).image else { throw AIError.badResponse("image") }
        return img
    }
}

// MARK: - Anthropic (Messages API over HTTPS; there is no official Swift SDK)

struct AnthropicClient: AIClient {
    let config: AIProviderConfig
    let key: String

    private var headers: [String: String] {
        var h = ["x-api-key": key, "anthropic-version": "2026-10-21"]
        if serverFallbackModels.contains(config.model) { h["anthropic-beta"] = "server-side-fallback-2026-07-01" }
        return h
    }
    /// Models for which the API's server-side refusal fallback is enabled by default.
    private let serverFallbackModels: Set<String> = ["claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5", "claude-fable-5-2", "claude-fable-5-1"]

    func complete(system: String, prompt: String, image: Data?) async throws -> String {
        var content: [[String: Any]] = []
        if let image {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": image.base64EncodedString()]])
        }
        content.append(["type": "text", "text": prompt])
        var body: [String: Any] = [
            "model": config.model.isEmpty ? "claude-opus-5-5" : config.model,
            "max_tokens": 16000,
            "system": system,
            "messages": [["role": "user", "content": content]],
        ]
        if serverFallbackModels.contains(config.model) { body["fallbacks"] = "default" }
        let r = try await HTTP.json(try HTTP.url(config.baseURL, "/v1/messages"), headers: headers, body: body)
        if r["stop_reason"] as? String == "refusal" {
            let why = ((r["stop_details"] as? [String: Any])?["explanation"] as? String) ?? ""
            throw AIError.refused(why)
        }
        let blocks = (r["content"] as? [[String: Any]]) ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw AIError.badResponse("content vide") }
        return text
    }

    func listModels() async throws -> [String] {
        let r = try await HTTP.json(try HTTP.url(config.baseURL, "/v1/models?limit=100"), method: "GET", headers: headers, body: nil)
        return ((r["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
    }
}

// MARK: - OpenAI and OpenAI-compatible servers (LM Studio, llama.cpp, Mistral, Gemini, OpenRouter, Groq…)

struct OpenAIClient: AIClient {
    let config: AIProviderConfig
    let key: String?

    private var headers: [String: String] { (key ?? "").isEmpty ? [:] : ["Authorization": "Bearer \(key!)"] }

    private func resolvedModel() async throws -> String {
        if !config.model.isEmpty { return config.model }
        // Local servers: use the first loaded model.
        guard let first = try await listModels().first else { throw AIError.notConfigured(config.name + " (" + tr("aucun modèle") + ")") }
        return first
    }

    func complete(system: String, prompt: String, image: Data?) async throws -> String {
        var user: Any = prompt
        if let image {
            let dataURL = "data:image/png;base64," + image.base64EncodedString()
            let img: [String: Any] = config.imageURLAsString ? ["type": "image_url", "image_url": dataURL]
                                                              : ["type": "image_url", "image_url": ["url": dataURL]]
            user = [["type": "text", "text": prompt], img]
        }
        let body: [String: Any] = ["model": try await resolvedModel(),
                                   "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
        let r = try await HTTP.json(try HTTP.url(config.baseURL, "/chat/completions"), headers: headers, body: body)
        guard let msg = ((r["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]) else { throw AIError.badResponse("choices") }
        if let s = msg["content"] as? String, !s.isEmpty { return s }
        if let parts = msg["content"] as? [[String: Any]] { return parts.compactMap { $0["text"] as? String }.joined() }
        if let refusal = msg["refusal"] as? String { throw AIError.refused(refusal) }
        throw AIError.badResponse("content")
    }

    func generateImage(prompt: String, size: CGSize) async throws -> CGImage {
        guard config.kind == .openAI else { return try await unsupportedImage() }
        let body: [String: Any] = ["model": config.imageModel.isEmpty ? "gpt-image-1" : config.imageModel,
                                   "prompt": prompt, "n": 1, "size": OpenAIClient.sizeString(size)]
        let r = try await HTTP.json(try HTTP.url(config.baseURL, "/images/generations"), headers: headers, body: body)
        guard let b64 = ((r["data"] as? [[String: Any]])?.first?["b64_json"] as? String) else { throw AIError.badResponse("data") }
        return try HTTP.decodeImage(b64: b64)
    }

    func editImage(image: Data, mask: Data, prompt: String) async throws -> CGImage {
        guard config.kind == .openAI else { return try await unsupportedImage() }
        let r = try await HTTP.multipart(try HTTP.url(config.baseURL, "/images/edits"), headers: headers,
                                         fields: ["model": config.imageModel.isEmpty ? "gpt-image-1" : config.imageModel, "prompt": prompt, "n": "1",
                                                  "size": (try? ImageCodec.load(data: image)).map { OpenAIClient.sizeString(CGSize(width: $0.image.width, height: $0.image.height)) } ?? "auto"],
                                         files: [("image", "image.png", image), ("mask", "mask.png", mask)])
        guard let b64 = ((r["data"] as? [[String: Any]])?.first?["b64_json"] as? String) else { throw AIError.badResponse("data") }
        return try HTTP.decodeImage(b64: b64)
    }

    private func unsupportedImage() async throws -> CGImage { throw AIError.unsupported(tr("Ce fournisseur ne génère pas d'images.")) }

    func listModels() async throws -> [String] {
        let r = try await HTTP.json(try HTTP.url(config.baseURL, "/models"), method: "GET", headers: headers, body: nil)
        return ((r["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }.sorted()
    }

    /// Closest size accepted by the OpenAI image models.
    static func sizeString(_ s: CGSize) -> String {
        let r = s.width / max(1, s.height)
        return r > 1.2 ? "1536x1024" : (r < 0.83 ? "1024x1536" : "1024x1024")
    }
}

// MARK: - Ollama (native API)

struct OllamaClient: AIClient {
    let config: AIProviderConfig

    func complete(system: String, prompt: String, image: Data?) async throws -> String {
        var user: [String: Any] = ["role": "user", "content": prompt]
        if let image { user["images"] = [image.base64EncodedString()] }
        let body: [String: Any] = ["model": config.model.isEmpty ? "gemma3" : config.model, "stream": false,
                                   "messages": [["role": "system", "content": system], user]]
        let r = try await HTTP.json(try HTTP.url(config.baseURL, "/api/chat"), body: body)
        guard let s = (r["message"] as? [String: Any])?["content"] as? String else { throw AIError.badResponse("message") }
        return s
    }

    func listModels() async throws -> [String] {
        let r = try await HTTP.json(try HTTP.url(config.baseURL, "/api/tags"), method: "GET", body: nil)
        return ((r["models"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
    }
}

// MARK: - Apple Intelligence (on-device: Foundation Models + Image Playground + Vision)

struct AppleIntelligenceClient: AIClient {
    static var textAvailability: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(let reason): return trf("Apple Intelligence indisponible : %@", String(describing: reason))
            }
        }
        #endif
        return tr("Apple Intelligence (texte) nécessite macOS 26 ou ultérieur.")
    }

    func complete(system: String, prompt: String, image: Data?) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if let why = AppleIntelligenceClient.textAvailability { throw AIError.unavailable(why) }
            var fullPrompt = prompt
            // The on-device language model reads text only: describe the image with Vision first.
            if let image, let cg = try? ImageCodec.load(data: image).image {
                fullPrompt = "\(prompt)\n\n" + tr("Analyse locale de l'image (Vision) :") + "\n" + AppleIntelligenceClient.visionSummary(cg)
                    + "\n\n" + "Base-toi uniquement sur cette analyse : n'ajoute aucun élément qui n'y figure pas."
            }
            let session = LanguageModelSession(instructions: system)
            return try await session.respond(to: fullPrompt).content
        }
        #endif
        throw AIError.unavailable(tr("Apple Intelligence (texte) nécessite macOS 26 ou ultérieur."))
    }

    func generateImage(prompt: String, size: CGSize) async throws -> CGImage {
        #if canImport(ImagePlayground)
        if #available(macOS 15.4, *) {
            let creator = try await ImageCreator()
            guard let style = creator.availableStyles.first else { throw AIError.unavailable(tr("Aucun style Image Playground disponible.")) }
            for try await created in creator.images(for: [.text(prompt)], style: style, limit: 1) {
                return created.cgImage
            }
            throw AIError.badResponse("Image Playground")
        }
        #endif
        throw AIError.unavailable(tr("La génération d'images Apple nécessite macOS 15.4 ou ultérieur."))
    }

    /// Labels + recognised text, computed on-device.
    static func visionSummary(_ img: CGImage) -> String {
        let classify = VNClassifyImageRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: img, options: [:])
        try? handler.perform([classify, text, saliency])
        let labels = (classify.results ?? []).filter { $0.confidence > 0.15 }.prefix(12)
            .map { "\($0.identifier) (\(Int($0.confidence * 100)) %)" }
        let words = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }.prefix(20)
        var out = "- " + tr("Éléments détectés") + " : " + (labels.isEmpty ? "—" : labels.joined(separator: ", "))
        out += "\n- " + tr("Texte présent") + " : " + (words.isEmpty ? "—" : words.joined(separator: " / "))
        out += "\n- " + tr("Couleurs dominantes") + " : " + colorSummary(img)
        let objects = (saliency.results?.first?.salientObjects ?? []).prefix(4).map { o -> String in
            let b = o.boundingBox   // normalised, origin bottom-left
            let area = Int((b.width * b.height * 100).rounded())
            return trf("zone à %@ (%d %% de l'image)", place(CGPoint(x: b.midX, y: 1 - b.midY)), area)
        }
        out += "\n- " + tr("Zones saillantes") + " : " + (objects.isEmpty ? "—" : objects.joined(separator: ", "))
        out += "\n- " + tr("Dimensions") + " : \(img.width) × \(img.height) px"
        return out
    }

    /// Rough position name for a normalised point (origin top-left).
    private static func place(_ p: CGPoint) -> String {
        let v = p.y < 0.33 ? tr("en haut") : (p.y > 0.66 ? tr("en bas") : "")
        let h = p.x < 0.33 ? tr("à gauche") : (p.x > 0.66 ? tr("à droite") : "")
        if v.isEmpty && h.isEmpty { return tr("au centre") }
        return [v, h].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Dominant named colours with their share and position, from a 48×48 sRGB thumbnail.
    static func colorSummary(_ img: CGImage) -> String {
        let n = 48
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return "—" }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let data = ctx.data else { return "—" }
        let px = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        var buckets: [String: (count: Int, sx: Double, sy: Double)] = [:]
        var opaque = 0
        for y in 0..<n { for x in 0..<n {
            let i = (y * n + x) * 4
            let a = Double(px[i + 3]) / 255
            guard a > 0.1 else { continue }
            opaque += 1
            let name = colorName(r: Double(px[i]) / 255 / a, g: Double(px[i + 1]) / 255 / a, b: Double(px[i + 2]) / 255 / a)
            var e = buckets[name] ?? (0, 0, 0)
            e.count += 1; e.sx += Double(x) / Double(n); e.sy += Double(n - 1 - y) / Double(n)   // CG rows are bottom-up
            buckets[name] = e
        }}
        if opaque == 0 { return tr("image entièrement transparente") }
        return buckets.sorted { $0.value.count > $1.value.count }.prefix(5).compactMap { k, v in
            let pct = Int((Double(v.count) * 100 / Double(n * n)).rounded())
            guard pct >= 2 else { return nil }
            return "\(k) \(pct) % (" + place(CGPoint(x: v.sx / Double(v.count), y: v.sy / Double(v.count))) + ")"
        }.joined(separator: ", ")
    }

    private static func colorName(r: Double, g: Double, b: Double) -> String {
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2, d = mx - mn
        if d < 0.08 { return l > 0.9 ? tr("blanc") : (l < 0.12 ? tr("noir") : tr("gris")) }
        var h: Double
        if mx == r { h = (g - b) / d } else if mx == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h = (h * 60).truncatingRemainder(dividingBy: 360); if h < 0 { h += 360 }
        let base: String
        switch h {
        case ..<15, 345...: base = tr("rouge")
        case ..<40: base = l < 0.4 ? tr("brun") : tr("orange")
        case ..<65: base = tr("jaune")
        case ..<165: base = tr("vert")
        case ..<195: base = tr("cyan")
        case ..<255: base = tr("bleu")
        case ..<290: base = tr("violet")
        default: base = tr("rose")
        }
        return l < 0.25 ? base + " " + tr("foncé") : (l > 0.8 ? base + " " + tr("clair") : base)
    }
}
