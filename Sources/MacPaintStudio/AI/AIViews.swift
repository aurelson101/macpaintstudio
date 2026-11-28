import AppKit
import SwiftUI

// MARK: - Prompt dialog

/// Sheet asking for the provider and the prompt of an AI task. Resizable; ⌘↩ runs.
struct AIPromptDialog: View {
    let task: AITask
    let onRun: (AIProviderConfig, String) -> Void
    let openSettings: () -> Void
    let close: () -> Void
    @ObservedObject private var store = AIProviderStore.shared
    @StateObject private var selected: VState<String>
    @StateObject private var prompt = VState("")

    init(task: AITask, preferred: String?, onRun: @escaping (AIProviderConfig, String) -> Void,
         openSettings: @escaping () -> Void, close: @escaping () -> Void) {
        self.task = task; self.onRun = onRun; self.openSettings = openSettings; self.close = close
        let list = AIProviderStore.shared.enabled(for: task.capability)
        let ready = list.filter { $0.problem == nil }
        let initial = ready.first { $0.id == preferred }?.id ?? ready.first?.id ?? list.first?.id ?? ""
        _selected = StateObject(wrappedValue: VState(initial))
    }

    private var providers: [AIProviderConfig] { store.enabled(for: task.capability) }
    private var current: AIProviderConfig? { providers.first { $0.id == selected.value } }
    private var trimmed: String { prompt.value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canRun: Bool { current != nil && current?.problem == nil && (!task.needsPrompt || !trimmed.isEmpty) }

    /// With a prompt editor the sheet is freely resizable; otherwise it hugs its content.
    private var expandable: Bool { task.needsPrompt && !providers.isEmpty }

    var body: some View {
        if expandable {
            content.frame(minWidth: 420, idealWidth: 540, maxWidth: .infinity, minHeight: 340, idealHeight: 420,
                          maxHeight: .infinity, alignment: .topLeading)
        } else {
            content.frame(width: 520, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: task.symbol).font(.system(size: 26)).foregroundColor(.accentColor).frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title).font(.headline)
                    Text(task.explanation).font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            if providers.isEmpty {
                noProvider
            } else {
                providerRow
                if task.needsPrompt { promptEditor }
            }

            HStack {
                Button { close(); openSettings() } label: { Label(tr("Réglages IA…"), systemImage: "gearshape") }
                Spacer()
                Button(tr("Annuler")) { close() }.keyboardShortcut(.cancelAction)
                Button(tr("Lancer")) { run() }
                    .keyboardShortcut(.return, modifiers: task.needsPrompt ? [.command] : [])
                    .disabled(!canRun)
                    .help(task.needsPrompt ? tr("⌘↩ pour lancer") : "")
            }
        }
    }

    private var noProvider: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(tr("Aucun fournisseur compatible n'est activé pour cette action."), systemImage: "exclamationmark.triangle")
                .foregroundColor(.orange)
            Text(task.compatibleHint).font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(tr("Configurer un fournisseur…")) { close(); openSettings() }
        }
    }

    private var providerRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(tr("Fournisseur"), selection: $selected.value) {
                ForEach(providers) { p in
                    Text(p.displayName(for: task)).tag(p.id)
                }
            }
            if let c = current {
                if let problem = c.problem {
                    HStack {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundColor(.orange)
                        Button(tr("Corriger…")) { close(); openSettings() }.controlSize(.small)
                    }.font(.caption)
                } else {
                    Label(c.locality == .lan ? tr("Serveur sur votre réseau local : rien n'est envoyé sur Internet.")
                          : c.isLocal ? tr("Traitement sur ce Mac : rien n'est envoyé sur Internet.")
                                    : trf("Service en ligne : %@ reçoit la demande%@.", c.name, task.sendsImage ? tr(" et l'image") : ""),
                          systemImage: c.isLocal ? "lock.shield" : "network")
                        .font(.caption).foregroundColor(c.isLocal ? .green : .orange)
                }
            }
        }
    }

    private var promptEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("Consigne")).font(.subheadline)
                Spacer()
                let recents = AIPromptHistory.recent
                if !recents.isEmpty {
                    Menu {
                        ForEach(recents, id: \.self) { r in Button(String(r.prefix(80))) { prompt.value = r } }
                        Divider()
                        Button(tr("Effacer l'historique")) { AIPromptHistory.clear() }
                    } label: { Label(tr("Récentes"), systemImage: "clock") }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $prompt.value)
                    .font(.body)
                    .frame(minHeight: 90, maxHeight: .infinity)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.35)))
                if prompt.value.isEmpty {
                    Text(task.placeholder).foregroundColor(.secondary.opacity(0.7))
                        .padding(.horizontal, 6).padding(.vertical, 1).allowsHitTesting(false)
                }
            }
            if !task.styles.isEmpty {
                // Wrapping row of style suggestions (adapts to the sheet width).
                FlowLayout(spacing: 6) {
                    ForEach(task.styles, id: \.self) { s in
                        Button(s) { appendStyle(s) }.controlSize(.small).buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func appendStyle(_ s: String) {
        let t = trimmed
        prompt.value = t.isEmpty ? s : (t.lowercased().contains(s.lowercased()) ? t : t + ", " + s.lowercased())
    }

    private func run() {
        guard canRun, let c = current else { return }
        if task.needsPrompt { AIPromptHistory.add(trimmed) }
        close()
        onRun(c, trimmed)
    }
}

/// Simple wrapping layout (macOS 13 `Layout`).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxW { y += rowH + spacing; x = 0; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { y += rowH + spacing; x = bounds.minX; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

/// Last prompts (local only, never sent anywhere).
enum AIPromptHistory {
    private static let key = "aiRecentPrompts"
    static var recent: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ p: String) {
        guard !p.isEmpty else { return }
        var r = recent.filter { $0 != p }
        r.insert(p, at: 0)
        UserDefaults.standard.set(Array(r.prefix(12)), forKey: key)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

extension AIProviderConfig {
    func displayName(for task: AITask) -> String {
        let m = (kind == .openAI && (task.capability == .imageGeneration || task.capability == .imageEdit)) ? imageModel : model
        var s = name
        if !m.isEmpty { s += " — " + m }
        s += isLocal ? "  · " + tr("local") : "  · " + tr("en ligne")
        if problem != nil { s += "  ⚠︎" }
        return s
    }
}

// MARK: - Result (text) sheet

struct AIResultView: View {
    let title: String
    let text: String
    let close: () -> Void

    private var altText: String? {
        guard let r = text.range(of: "Texte alternatif", options: .caseInsensitive) ?? text.range(of: "Alt text", options: .caseInsensitive) else { return nil }
        let line = text[r.upperBound...].split(separator: "\n").first.map(String.init) ?? ""
        let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: " :：«»\"")).trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: "text.viewfinder").font(.headline)
            ScrollView {
                Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Button(tr("Copier tout")) { copy(text) }
                if let alt = altText { Button(tr("Copier le texte alternatif")) { copy(alt) } }
                Spacer()
                Button(tr("Fermer")) { close() }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(minWidth: 420, idealWidth: 560, maxWidth: .infinity, minHeight: 260, idealHeight: 380, maxHeight: .infinity)
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
    }
}

// MARK: - Preferences tab

/// Providers, endpoints, models, API keys (Keychain), default per task, connection test, local detection.
struct AIPrefs: View {
    @ObservedObject private var store = AIProviderStore.shared
    @StateObject private var selection = VState("apple")
    @StateObject private var key = VState("")
    @StateObject private var keySaved = VState(false)
    /// Provider the key field currently belongs to (set together with the key in `select`).
    @StateObject private var keyOwner = VState("")
    @StateObject private var status = VState("")
    @StateObject private var models = VState<[String]>([])
    @StateObject private var busy = VState(false)
    @StateObject private var detectStatus = VState("")
    @StateObject private var confirmDelete = VState(false)

    private var index: Int? { store.providers.firstIndex { $0.id == selection.value } }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(minWidth: 190, idealWidth: 220, maxWidth: 260)
            Divider()
            Group {
                if let i = index { detail(i) } else {
                    Text(tr("Choisissez un fournisseur")).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { select(selection.value) }
        .alert(tr("Supprimer ce fournisseur ?"), isPresented: $confirmDelete.value) {
            Button(tr("Supprimer"), role: .destructive) {
                let id = selection.value
                select("apple")
                store.remove(id: id)
            }
            Button(tr("Annuler"), role: .cancel) {}
        } message: { Text(tr("Sa configuration et sa clé d'API seront supprimées du Trousseau.")) }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { selection.value }, set: { if let v = $0 { select(v) } })) {
                Section(tr("Sur ce Mac")) {
                    ForEach(store.providers.filter(\.isLocal)) { row($0) }
                }
                Section(tr("En ligne")) {
                    ForEach(store.providers.filter { !$0.isLocal }) { row($0) }
                }
            }
            .listStyle(.sidebar)
            Divider()
            HStack(spacing: 4) {
                Menu {
                    Button(tr("Serveur compatible OpenAI (vLLM, LocalAI, Jan…)")) { add(.openAICompatible) }
                    Button(tr("Ollama sur une autre machine")) { add(.ollama) }
                    Button(tr("Compte OpenAI supplémentaire")) { add(.openAI) }
                    Button(tr("Compte Anthropic supplémentaire")) { add(.anthropic) }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).fixedSize().help(tr("Ajouter un fournisseur"))
                Button { confirmDelete.value = true } label: { Image(systemName: "minus") }
                    .buttonStyle(.borderless)
                    .disabled(!(store.provider(id: selection.value)?.isCustom ?? false))
                    .help(tr("Supprimer le fournisseur personnalisé"))
                Spacer()
                Button { detect() } label: { Label(tr("Détecter"), systemImage: "dot.radiowaves.left.and.right") }
                    .buttonStyle(.borderless).disabled(busy.value)
                    .help(tr("Rechercher Ollama, LM Studio, llama.cpp… en cours d'exécution sur ce Mac"))
            }
            .padding(6)
            if !detectStatus.value.isEmpty {
                Text(detectStatus.value).font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding([.horizontal, .bottom], 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ p: AIProviderConfig) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dotColor(p)).frame(width: 8, height: 8)
            Text(p.name).lineLimit(1)
            Spacer(minLength: 0)
            if store.preferred.values.contains(p.id) { Image(systemName: "star.fill").font(.caption2).foregroundColor(.yellow) }
        }
        .tag(p.id)
        .help(!p.enabled ? tr("Désactivé") : (p.problem ?? tr("Prêt")))
    }

    private func dotColor(_ p: AIProviderConfig) -> Color {
        guard p.enabled else { return .secondary.opacity(0.4) }
        return p.problem == nil ? .green : .orange
    }

    // MARK: Detail

    @ViewBuilder private func detail(_ i: Int) -> some View {
        let p = store.providers[i]
        Form {
            Section {
                HStack {
                    if p.isCustom {
                        TextField(tr("Nom"), text: $store.providers[i].name).font(.headline)
                    } else {
                        Text(p.name).font(.headline)
                    }
                    Spacer()
                    Text(p.isLocal ? tr("Local") : tr("En ligne"))
                        .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill((p.isLocal ? Color.green : Color.orange).opacity(0.2)))
                }
                Toggle(tr("Activé"), isOn: $store.providers[i].enabled)
                if p.enabled, let problem = p.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundColor(.orange).font(.caption)
                }
            } footer: { Text(p.kind.title + " · " + capsText(p)).font(.caption).foregroundColor(.secondary) }

            if p.kind == .appleIntelligence {
                Section {
                    Text(AppleIntelligenceClient.textAvailability ?? tr("Apple Intelligence est disponible sur ce Mac."))
                    Text(tr("Texte et dessin vectoriel : modèle sur l'appareil. Images : Image Playground. Description d'image : Vision + modèle local. Rien n'est envoyé sur Internet."))
                        .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Section(tr("Connexion")) {
                    TextField(tr("Adresse du serveur"), text: $store.providers[i].baseURL)
                    if p.needsAPIKey || p.kind == .openAICompatible || p.kind == .ollama {
                        HStack {
                            SecureField(p.needsAPIKey ? tr("Clé d'API") : tr("Clé d'API (facultative)"), text: $key.value)
                                .onChange(of: key.value) { v in
                                    guard !keyOwner.value.isEmpty, (Keychain.get(keyOwner.value) ?? "") != v else { return }
                                    Keychain.set(v, for: keyOwner.value); keySaved.value = !v.isEmpty; store.objectWillChange.send()
                                }
                            if keySaved.value {
                                Image(systemName: "checkmark.seal.fill").foregroundColor(.green).help(tr("Enregistrée dans le Trousseau"))
                            }
                        }
                        Text(tr("La clé est enregistrée dans le Trousseau macOS, jamais dans les préférences ni dans les documents."))
                            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if p.kind == .openAICompatible || p.isCustom {
                        Toggle(tr("Image en chaîne simple (format Mistral)"), isOn: $store.providers[i].imageURLAsString)
                    }
                    if p.isCustom {
                        Toggle(tr("Clé d'API obligatoire"), isOn: $store.providers[i].needsAPIKey)
                    }
                }
                Section(tr("Modèles")) {
                    HStack {
                        TextField(tr("Modèle"), text: $store.providers[i].model)
                        Menu {
                            if models.value.isEmpty { Text(tr("Cliquez sur « Tester » pour charger la liste")) }
                            ForEach(models.value, id: \.self) { m in Button(m) { store.providers[i].model = m } }
                        } label: { Image(systemName: "list.bullet") }
                        .menuStyle(.borderlessButton).fixedSize().help(tr("Modèles proposés par le serveur"))
                    }
                    if p.kind == .openAI { TextField(tr("Modèle d'image"), text: $store.providers[i].imageModel) }
                }
            }

            Section(tr("Test")) {
                HStack(alignment: .firstTextBaseline) {
                    Button(tr("Tester la connexion")) { test(p) }.disabled(busy.value)
                    if busy.value { ProgressView().controlSize(.small) }
                    Text(status.value).font(.caption).lineLimit(4).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(tr("Fournisseur par défaut pour…")) {
                ForEach(AITask.allCases.filter { p.capabilities.contains($0.capability) }, id: \.self) { t in
                    Toggle(t.title, isOn: Binding(get: { store.preferred[t.rawValue] == p.id },
                                                  set: { on in store.preferred[t.rawValue] = on ? p.id : nil }))
                }
            }

            if !p.isLocal {
                Section(tr("Confidentialité")) {
                    let consent = UserDefaults.standard.bool(forKey: "aiConsent.\(p.id)")
                    Text(consent ? tr("Envoi d'images autorisé sans confirmation.") : tr("Une confirmation est demandée avant chaque envoi d'image."))
                        .font(.caption)
                    if consent {
                        Button(tr("Redemander avant chaque envoi")) {
                            UserDefaults.standard.removeObject(forKey: "aiConsent.\(p.id)"); store.objectWillChange.send()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Actions

    private func select(_ id: String) {
        selection.value = id
        keyOwner.value = id
        key.value = Keychain.get(id) ?? ""
        keySaved.value = !key.value.isEmpty
        status.value = ""
        models.value = []
    }

    private func add(_ kind: AIProviderKind) {
        let p = store.addCustom(kind: kind)
        select(p.id)
    }

    private func capsText(_ p: AIProviderConfig) -> String {
        var c: [String] = []
        if p.capabilities.contains(.text) { c.append(tr("texte / dessin vectoriel")) }
        if p.capabilities.contains(.vision) { c.append(tr("lecture d'image (selon le modèle)")) }
        if p.capabilities.contains(.imageGeneration) { c.append(tr("génération d'images")) }
        if p.capabilities.contains(.imageEdit) { c.append(tr("remplissage génératif")) }
        return c.joined(separator: ", ")
    }

    private func test(_ p: AIProviderConfig) {
        busy.value = true; status.value = tr("Connexion…")
        Task { @MainActor in
            defer { busy.value = false }
            do {
                let current = store.provider(id: p.id) ?? p
                let client = try AIClientFactory.make(current)
                if current.kind != .appleIntelligence {
                    models.value = (try? await client.listModels()) ?? []
                    if current.model.isEmpty, let first = models.value.first, let i = index { store.providers[i].model = first }
                }
                let started = Date()
                let reply = try await client.complete(system: "Answer with one short word.", prompt: "Say OK.", image: nil)
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                status.value = "✓ " + String(reply.prefix(40)) + " · \(ms) ms" + (models.value.isEmpty ? "" : " · \(models.value.count) " + tr("modèles"))
            } catch {
                status.value = "✗ " + error.localizedDescription
            }
        }
    }

    private func detect() {
        busy.value = true; detectStatus.value = tr("Recherche…")
        Task { @MainActor in
            defer { busy.value = false }
            let found = await store.detectLocalServers()
            detectStatus.value = found.isEmpty
                ? tr("Aucun serveur local trouvé. Lancez Ollama, LM Studio ou llama.cpp puis réessayez.")
                : found.map { "✓ \($0.name) (\($0.models.count) " + tr("modèles") + ")" }.joined(separator: "\n")
            if let first = found.first, let p = store.providers.first(where: { $0.name == first.name }) {
                select(p.id); models.value = first.models
            }
        }
    }
}
