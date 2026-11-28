import Foundation
import Security

/// What an AI back-end can do for the editor.
struct AICapabilities: OptionSet, Hashable {
    let rawValue: Int
    static let text = AICapabilities(rawValue: 1)          // write text / SVG
    static let vision = AICapabilities(rawValue: 2)        // read an image
    static let imageGeneration = AICapabilities(rawValue: 4)
    static let imageEdit = AICapabilities(rawValue: 8)     // inpainting with a mask
}

enum AIProviderKind: String, Codable, CaseIterable {
    case appleIntelligence, ollama, openAICompatible, openAI, anthropic

    var title: String {
        switch self {
        case .appleIntelligence: return "Apple Intelligence"
        case .ollama: return "Ollama"
        case .openAICompatible: return tr("Compatible OpenAI")
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic (Claude)"
        }
    }
}

/// One configured AI back-end. API keys are never stored here (Keychain only).
struct AIProviderConfig: Codable, Identifiable, Equatable {
    var id: String
    var kind: AIProviderKind
    var name: String
    var baseURL: String
    var model: String
    var imageModel: String = ""
    var enabled: Bool = false
    /// Mistral expects `image_url` as a plain string instead of `{url:}`.
    var imageURLAsString: Bool = false
    var needsAPIKey: Bool = false

    enum Locality { case device, lan, internet }

    /// Where requests go. A hostname such as "10.example.com" is NOT local: only real loopback /
    /// private IP literals, "localhost" and mDNS ".local" names count.
    var locality: Locality {
        if kind == .appleIntelligence { return .device }
        guard let host = URL(string: baseURL)?.host else { return .internet }
        return NetworkScope.classify(host: host)
    }

    /// Nothing leaves the local machine / network (no consent prompt needed).
    var isLocal: Bool { locality != .internet }

    /// Added by the user (can be renamed / deleted), as opposed to a built-in preset.
    var isCustom: Bool { id.hasPrefix("custom-") }

    /// Why the provider cannot be used yet (nil = ready).
    var problem: String? {
        if kind == .appleIntelligence { return AppleIntelligenceClient.textAvailability }
        if URL(string: baseURL)?.host == nil { return tr("Adresse du serveur invalide") }
        if needsAPIKey, !Keychain.has(id) { return tr("Clé d'API manquante") }
        if URL(string: baseURL)?.scheme?.lowercased() == "http", locality == .internet {
            return tr("HTTPS obligatoire pour un serveur sur Internet")
        }
        if model.trimmingCharacters(in: .whitespaces).isEmpty, kind != .openAICompatible { return tr("Aucun modèle choisi") }
        return nil
    }

    var capabilities: AICapabilities {
        switch kind {
        case .appleIntelligence: return [.text, .vision, .imageGeneration]   // vision = Vision labels + on-device model
        case .ollama, .openAICompatible, .anthropic: return [.text, .vision]
        case .openAI: return [.text, .vision, .imageGeneration, .imageEdit]
        }
    }

    /// Ready-to-use presets. Model names are defaults only: "Lister les modèles" queries the server.
    static let presets: [AIProviderConfig] = [
        AIProviderConfig(id: "apple", kind: .appleIntelligence, name: "Apple Intelligence", baseURL: "", model: "", enabled: true),
        AIProviderConfig(id: "ollama", kind: .ollama, name: "Ollama", baseURL: "http://localhost:11434", model: "gemma3"),
        AIProviderConfig(id: "lmstudio", kind: .openAICompatible, name: "LM Studio", baseURL: "http://localhost:1234/v1", model: ""),
        AIProviderConfig(id: "llamacpp", kind: .openAICompatible, name: "llama.cpp server", baseURL: "http://localhost:8080/v1", model: ""),
        AIProviderConfig(id: "mistral", kind: .openAICompatible, name: "Mistral AI", baseURL: "https://api.mistral.ai/v1",
                         model: "mistral-medium-latest", imageURLAsString: true, needsAPIKey: true),
        AIProviderConfig(id: "openai", kind: .openAI, name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-5",
                         imageModel: "gpt-image-1", needsAPIKey: true),
        AIProviderConfig(id: "anthropic", kind: .anthropic, name: "Anthropic Claude", baseURL: "https://api.anthropic.com",
                         model: "claude-opus-5-5", needsAPIKey: true),
        AIProviderConfig(id: "gemini", kind: .openAICompatible, name: "Google Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
                         model: "gemini-2.5-flash", needsAPIKey: true),
        AIProviderConfig(id: "openrouter", kind: .openAICompatible, name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1",
                         model: "", needsAPIKey: true),
        AIProviderConfig(id: "groq", kind: .openAICompatible, name: "Groq", baseURL: "https://api.groq.com/openai/v1", model: "", needsAPIKey: true),
    ]
}

/// Persists provider settings (UserDefaults) and keys (Keychain).
final class AIProviderStore: ObservableObject {
    static let shared = AIProviderStore()
    private static let defaultsKey = "aiProviders"

    @Published var providers: [AIProviderConfig] { didSet { save() } }
    /// Preferred provider id per task.
    @Published var preferred: [String: String] {
        didSet { UserDefaults.standard.set(preferred, forKey: "aiPreferred") }
    }

    private init() {
        var list = AIProviderConfig.presets
        if let data = UserDefaults.standard.data(forKey: AIProviderStore.defaultsKey),
           let saved = try? JSONDecoder().decode([AIProviderConfig].self, from: data) {
            // Saved values win; new presets added in later versions are appended.
            list = saved + list.filter { p in !saved.contains { $0.id == p.id } }
        }
        providers = list
        preferred = (UserDefaults.standard.dictionary(forKey: "aiPreferred") as? [String: String]) ?? [:]
    }

    private func save() {
        if let d = try? JSONEncoder().encode(providers) { UserDefaults.standard.set(d, forKey: AIProviderStore.defaultsKey) }
    }

    func available(for cap: AICapabilities) -> [AIProviderConfig] {
        providers.filter { $0.enabled && $0.capabilities.contains(cap) && (!$0.needsAPIKey || Keychain.has($0.id)) }
    }

    func provider(id: String) -> AIProviderConfig? { providers.first { $0.id == id } }

    /// Enabled providers able to do `cap`, ready or not (the dialog explains what is missing).
    func enabled(for cap: AICapabilities) -> [AIProviderConfig] {
        providers.filter { $0.enabled && $0.capabilities.contains(cap) }
    }

    /// Adds a user-defined endpoint (e.g. a second Ollama on another Mac, vLLM, LocalAI, Jan…).
    @discardableResult
    func addCustom(kind: AIProviderKind) -> AIProviderConfig {
        let base: String
        switch kind {
        case .ollama: base = "http://localhost:11434"
        case .anthropic: base = "https://api.anthropic.com"
        case .openAI: base = "https://api.openai.com/v1"
        default: base = "http://localhost:8000/v1"
        }
        let n = providers.filter(\.isCustom).count + 1
        let p = AIProviderConfig(id: "custom-\(UUID().uuidString.prefix(8))", kind: kind, name: trf("Serveur personnalisé %d", n),
                                 baseURL: base, model: kind == .anthropic ? "claude-opus-5-5" : "", enabled: true,
                                 needsAPIKey: kind == .anthropic || kind == .openAI)
        providers.append(p)
        return p
    }

    func remove(id: String) {
        guard let p = provider(id: id), p.isCustom else { return }
        Keychain.delete(id)
        UserDefaults.standard.removeObject(forKey: "aiConsent.\(id)")
        providers.removeAll { $0.id == id }
        for (k, v) in preferred where v == id { preferred[k] = nil }
    }

    /// Looks for AI servers running on this Mac (Ollama, LM Studio, llama.cpp, Jan, LocalAI…),
    /// enables the matching providers and returns their names with their models.
    @MainActor
    func detectLocalServers() async -> [(name: String, models: [String])] {
        var found: [(String, [String])] = []
        for i in providers.indices where providers[i].isLocal && providers[i].kind != .appleIntelligence {
            var probe = providers[i]
            probe.needsAPIKey = false
            guard let client = try? AIClientFactory.make(probe) else { continue }
            let models: [String]? = await withTaskGroup(of: [String]?.self) { g in
                g.addTask { try? await client.listModels() }
                g.addTask { try? await Task.sleep(nanoseconds: 1_500_000_000); return nil }
                let first = await g.next() ?? nil
                g.cancelAll()
                return first
            }
            if let models {
                providers[i].enabled = true
                if providers[i].model.isEmpty || !models.contains(providers[i].model), let m = models.first { providers[i].model = m }
                found.append((providers[i].name, models))
            }
        }
        return found
    }

    func reset() {
        providers.forEach { Keychain.delete($0.id) }
        providers = AIProviderConfig.presets
        preferred = [:]
    }
}

/// Classifies hosts by parsing IP literals (no string-prefix tricks).
enum NetworkScope {
    static func classify(host raw: String) -> AIProviderConfig.Locality {
        let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") { return .device }
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let b = withUnsafeBytes(of: v4.s_addr) { Array($0) }   // network order
            if b[0] == 127 { return .device }
            if b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168)
                || (b[0] == 169 && b[1] == 254) || (b[0] == 100 && (64...127).contains(b[1])) { return .lan }
            return .internet
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            let b = withUnsafeBytes(of: v6) { Array($0) }
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return .device }      // ::1
            if b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80) { return .lan } // fc00::/7, fe80::/10
            return .internet
        }
        if host.hasSuffix(".local") && !host.dropLast(6).isEmpty { return .lan }
        return .internet
    }
}

/// Minimal Keychain wrapper for API keys (generic passwords, this user only).
/// Presence is cached in memory: SwiftUI evaluates readiness on every render.
enum Keychain {
    private static let service = "com.macpaintstudio.ai"
    private static var presence: [String: Bool] = [:]

    static func has(_ account: String) -> Bool {
        if let p = presence[account] { return p }
        let p = get(account) != nil
        presence[account] = p
        return p
    }

    static func set(_ value: String, for account: String) {
        delete(account)
        presence[account] = !value.isEmpty
        guard !value.isEmpty else { return }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(_ account: String) {
        presence[account] = false
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}
