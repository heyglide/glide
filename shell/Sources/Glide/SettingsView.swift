import AppKit
import SwiftUI

@MainActor
final class SettingsController {
    static let shared = SettingsController()
    private var window: NSWindow?

    func show(_ pane: SettingsPane? = nil) {
        if let pane { AppModel.shared.settingsPane = pane }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 580),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Glide Settings"
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 720, height: 480)
            let host = NSHostingView(rootView: SettingsRoot().environment(AppModel.shared))
            host.sizingOptions = []
            w.contentView = host
            w.setContentSize(NSSize(width: 820, height: 580))
            w.center()
            window = w
        }
        window?.title = AppModel.shared.settings.onboarded ? AppModel.shared.settingsPane.title : "Set Up Glide"
        // The bar floats above every window and would cover this one.
        if !AppModel.shared.isRunning { PanelController.shared.hide() }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, ai, personal, permissions, about
    var id: String { rawValue }
    var title: String {
        switch self { case .general: "General"; case .ai: "AI"; case .personal: "Personalize"; case .permissions: "Permissions"; case .about: "About" }
    }
    var symbol: String {
        switch self { case .general: "gearshape"; case .ai: "sparkles"; case .personal: "person"; case .permissions: "lock.shield"; case .about: "info.circle" }
    }
}

struct SettingsRoot: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        if !model.settings.onboarded {
            OnboardingView()
        } else {
            NavigationSplitView {
                List(SettingsPane.allCases, selection: $model.settingsPane) { p in
                    Label(p.title, systemImage: p.symbol).tag(p)
                }
                .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
            } detail: {
                Group {
                    switch model.settingsPane {
                    case .general: GeneralPane()
                    case .ai: ProvidersPane()
                    case .personal: PersonalPane()
                    case .permissions: PermissionsPane()
                    case .about: AboutPane()
                    }
                }
                .navigationTitle(model.settingsPane.title)
            }
        }
    }
}

// MARK: - General

struct GeneralPane: View {
    @Environment(AppModel.self) private var model
    @State private var advanced = false
    var body: some View {
        Form {
            Section {
                LabeledContent("Open Glide") { ShortcutRecorder() }
                LabeledContent("Talk to Glide") { Text("Hold \(model.settings.shortcut.display)").foregroundStyle(.secondary) }
                LabeledContent("Stop a task") { KeyCaps(["esc", "esc"]) }
            } footer: { Text("Move the mouse or type at any time to take over.") }

            Section {
                Toggle("Ask before sending, posting, buying or deleting", isOn: Binding(get: { model.settings.confirmSensitive }, set: { model.set(["confirm_sensitive": $0]) }))
                Toggle("Speak replies", isOn: Binding(get: { model.settings.speak }, set: { model.set(["speak": $0]) }))
                if model.settings.speak { voice }
            }

            Section {
                DisclosureGroup("Advanced", isExpanded: $advanced) {
                    Picker("Action speed", selection: Binding(get: { model.settings.actionSpeed }, set: { model.set(["action_speed": $0]) })) {
                        Text("Deliberate").tag("deliberate"); Text("Balanced").tag("balanced"); Text("Fast").tag("fast")
                    }
                    .pickerStyle(.segmented)
                    LabeledContent("Mouse speed") {
                        HStack {
                            Slider(value: Binding(get: { model.settings.mouseSpeed }, set: { model.set(["mouse_speed": $0]) }), in: 0.25...3, step: 0.25).frame(width: 180)
                            Text(String(format: "%.2g×", model.settings.mouseSpeed)).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        }
                    }
                    LabeledContent("Max steps per task") {
                        TextField("", value: Binding(get: { model.settings.maxSteps }, set: { model.set(["max_steps": min(300, max(5, $0))]) }), format: .number)
                            .multilineTextAlignment(.trailing).frame(width: 70)
                    }
                    LabeledContent {
                        TextField("", value: Binding(get: { model.settings.sessionTokenLimit }, set: { model.set(["session_token_limit": max(0, $0)]) }), format: .number)
                            .multilineTextAlignment(.trailing).frame(width: 110)
                    } label: { Text("Token limit per task"); Text("0 means no limit") }
                    Picker("Speech language", selection: Binding(get: { model.settings.voiceLocale }, set: { model.set(["voice_locale": $0]) })) {
                        Text("System language").tag("")
                        Divider()
                        ForEach(["en-US", "en-GB", "es-ES", "fr-FR", "de-DE", "it-IT", "pt-BR", "ja-JP", "zh-CN", "ko-KR"], id: \.self) { id in
                            Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var voice: some View {
        HStack {
            Picker("Voice", selection: Binding(get: { model.settings.voice }, set: { model.set(["voice": $0]); Speaker.shared.preview() })) {
                Text("Automatic (best installed)").tag("")
                Divider()
                ForEach(Speaker.voices(), id: \.identifier) { v in
                    let q = v.quality == .premium ? " · Premium" : v.quality == .enhanced ? " · Enhanced" : ""
                    let region = Locale.current.localizedString(forRegionCode: String(v.language.suffix(2))) ?? v.language
                    Text("\(v.name) (\(region))\(q)").tag(v.identifier)
                }
            }
            Button { Speaker.shared.preview() } label: { Image(systemName: "play.circle") }
                .buttonStyle(.borderless).help("Play a sample").accessibilityLabel("Play a sample")
            Button("Get More…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent")!) }
                .buttonStyle(.link)
        }
    }
}

struct KeyCaps: View {
    let keys: [String]
    init(_ k: [String]) { keys = k }
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                Text(k).font(.system(size: 12, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: .rect(cornerRadius: 5))
            }
        }
    }
}

struct ShortcutRecorder: View {
    @Environment(AppModel.self) private var model
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button { recording ? stop() : start() } label: {
            Text(recording ? "Type shortcut…" : model.settings.shortcut.display).frame(minWidth: 96)
        }
        .buttonStyle(.glass)
        .tint(recording ? .accentColor : nil)
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        HotKey.shared.unregister()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil } // Esc cancels
            let mods = HotKey.carbon(e.modifierFlags)
            guard mods != 0 else { NSSound.beep(); return nil }
            model.set(["shortcut": ["key_code": Int(e.keyCode), "modifiers": Int(mods), "display": HotKey.display(e)]])
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        HotKey.shared.register(model.settings.shortcut)
    }
}

// MARK: - Providers

struct ProviderLogo: View {
    let id: String
    var size: CGFloat = 22
    var body: some View {
        Group {
            if let url = Bundle.main.url(forResource: id, withExtension: "svg", subdirectory: "providers"), let img = NSImage(contentsOf: url) {
                let colored = ["gemini", "nvidia", "mistral", "together"].contains(id)
                if colored { Image(nsImage: img).resizable() }
                else { Image(nsImage: { img.isTemplate = true; return img }()).resizable().foregroundStyle(.primary) }
            } else {
                Image(systemName: "server.rack").resizable()
            }
        }
        .aspectRatio(contentMode: .fit)
        .frame(width: size, height: size)
    }
}

/// The accounts you've connected, with one in use. Everything else is behind "Add an AI".
struct ProvidersPane: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false

    var body: some View {
        let connected = model.catalog.filter { model.isConnected($0.id) }
        NavigationStack {
            Form {
                if connected.isEmpty {
                    Section { ConnectView {}.padding(.vertical, 8) } header: { Text("Choose the AI Glide uses") }
                } else {
                    Section {
                        ForEach(connected) { p in
                            NavigationLink(value: p.id) {
                                HStack(spacing: 12) {
                                    ProviderLogo(id: p.id, size: 20).frame(width: 28)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(p.name)
                                        Text(model.settings.providers[p.id]?.model.flatMap { $0.isEmpty ? nil : $0 } ?? p.model).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.settings.provider == p.id { Text("In use").foregroundStyle(.tint).font(.callout.weight(.medium)) }
                                    else { Button("Use") { model.set(["provider": p.id]) }.buttonStyle(.glass).accessibilityLabel("Use \(p.name)") }
                                }
                            }
                        }
                    }
                    Section {
                        Button { adding = true } label: { Label("Add an AI", systemImage: "plus") }
                        if !model.isConnected("custom") { NavigationLink("Use your own server", value: "custom") }
                    }
                }
                UsageSection()
            }
            .formStyle(.grouped)
            .navigationDestination(for: String.self) { id in if let p = model.info(id) { ProviderDetail(p: p).navigationTitle(p.name) } }
            .sheet(isPresented: $adding) {
                VStack(spacing: 16) {
                    Text("Add an AI").font(.title2.weight(.semibold))
                    ConnectView { adding = false }
                    Button("Cancel") { adding = false }.keyboardShortcut(.cancelAction)
                }
                .padding(24).frame(width: 460)
            }
        }
    }
}

struct ProviderDetail: View {
    @Environment(AppModel.self) private var model
    let p: ProviderInfo
    @State private var key = ""
    @State private var modelName = ""
    @State private var baseUrl = ""
    @State private var models: [String] = []
    @State private var result: (ok: Bool, text: String)?
    @State private var busy = false
    @State private var advanced = false
    @State private var notRevoked = false
    @Environment(\.dismiss) private var dismiss

    private var override: Override? { model.settings.providers[p.id] }

    var body: some View {
        Form {
            Section {
                if p.id == "chatgpt" {
                    LabeledContent("Account", value: model.keys[p.id] ?? "Not signed in")
                    HStack {
                        Link("Manage usage", destination: chatGPTUsage)
                        Spacer()
                        if model.keys[p.id] != nil { Button("Sign Out") { Task { await signOut() } }.disabled(busy) }
                    }
                } else {
                    HStack {
                        SecureField("API key", text: $key, prompt: Text(model.keys[p.id].map { "Saved \($0)" } ?? (p.needsKey ? "Paste your key" : "Optional for local models")))
                            .onSubmit(saveKey)
                        if !key.isEmpty { Button("Save", action: saveKey) }
                        else if model.keys[p.id] != nil { Button("Remove", role: .destructive) { model.setKey(p.id, "") } }
                    }
                }
                if p.id == "custom" {
                    TextField("Server URL", text: $baseUrl, prompt: Text(p.baseUrl)).onSubmit { model.setOverride(p.id, ["base_url": baseUrl]) }
                    HStack {
                        ForEach([("Ollama", "http://localhost:11434/v1"), ("LM Studio", "http://localhost:1234/v1"), ("vLLM", "http://localhost:8000/v1"), ("llama.cpp", "http://localhost:8080/v1")], id: \.0) { name, url in
                            Button(name) { baseUrl = url; model.setOverride(p.id, ["base_url": url, "format": "openai"]) }.buttonStyle(.glass).controlSize(.small)
                        }
                    }
                }
                HStack {
                    TextField("Model", text: $modelName, prompt: Text(p.model)).onSubmit { model.setOverride(p.id, ["model": modelName]) }
                    if !models.isEmpty {
                        Menu("Choose") { ForEach(models, id: \.self) { m in Button(m) { modelName = m; model.setOverride(p.id, ["model": m]) } } }.fixedSize()
                    }
                }
            } footer: { Text("Pick a model that can see images.") }

            Section {
                HStack {
                    if model.settings.provider == p.id { Label("Glide is using this", systemImage: "checkmark").foregroundStyle(.tint) }
                    else { Button("Use for Glide") { save(); model.set(["provider": p.id]) }.buttonStyle(.glassProminent).disabled(p.needsKey && model.keys[p.id] == nil) }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button("Test") { Task { await test() } }.disabled(busy)
                }
                if let r = result {
                    Label(r.text, systemImage: r.ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(r.ok ? .green : .red).lineLimit(4)
                }
            }

            Section {
                DisclosureGroup("Advanced", isExpanded: $advanced) {
                    Picker(selection: Binding(get: { override?.thinking ?? "auto" }, set: { model.setOverride(p.id, ["thinking": $0]) })) {
                        Text("Auto").tag("auto")
                        Divider()
                        Text("Off").tag("off"); Text("Low").tag("low"); Text("Medium").tag("medium"); Text("High").tag("high"); Text("Max").tag("max")
                    } label: { Text("Thinking"); Text("More is better at hard tasks, but slower. Auto is tuned for speed.") }
                    if p.id == "custom" {
                        Picker("API format", selection: Binding(get: { override?.format ?? "openai" }, set: { model.setOverride(p.id, ["format": $0]) })) {
                            Text("OpenAI-compatible").tag("openai"); Text("Anthropic").tag("anthropic")
                        }
                    } else if p.id != "chatgpt" { // a ChatGPT sign-in may only go to OpenAI
                        TextField("Base URL", text: $baseUrl, prompt: Text(p.baseUrl)).onSubmit { model.setOverride(p.id, ["base_url": baseUrl]) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            modelName = override?.model ?? ""; baseUrl = override?.baseUrl ?? ""
            if model.isConnected(p.id) { models = (try? await Core.shared.callAsync("models", ["provider": p.id]).get()) as? [String] ?? [] }
        }
        .alert("Signed out on this Mac", isPresented: $notRevoked) { Button("OK") { dismiss() } } message: {
            Text("Glide couldn’t confirm the sign-out with OpenAI. To be sure, disconnect Glide in ChatGPT settings.")
        }
    }

    private func saveKey() { guard !key.isEmpty else { return }; model.setKey(p.id, key); key = "" }

    /// Fields save on Return; this catches text typed and left there.
    private func save() {
        saveKey()
        if !modelName.isEmpty { model.setOverride(p.id, ["model": modelName]) }
        if !baseUrl.isEmpty { model.setOverride(p.id, ["base_url": baseUrl]) }
    }

    private func signOut() async {
        busy = true
        let r = (try? await Core.shared.callAsync("chatgpt_sign_out").get()) as? [String: Any]
        model.load()
        busy = false
        if r?["revoked"] as? Bool == true { dismiss() } else { notRevoked = true }
    }

    private func test() async {
        busy = true; result = nil
        save()
        switch await Core.shared.callAsync("test", ["provider": p.id]) {
        case .success: result = (true, "Connected")
        case .failure(let e): result = (false, e.message)
        }
        busy = false
    }
}

// MARK: - Instructions, permissions, usage, about

struct PersonalPane: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    var body: some View {
        Form {
            Section {
                TextEditor(text: $text).font(.body).frame(minHeight: 90).scrollContentBackground(.hidden)
                    .onChange(of: text) { model.set(["custom_instructions": text]) }
                    .accessibilityLabel("Instructions")
            } header: { Text("Instructions") } footer: { Text("Glide follows these on every task. For example: “Use Apple Mail for email.”") }
            MemorySections()
        }
        .formStyle(.grouped)
        .onAppear { text = model.settings.customInstructions }
    }
}

struct PermissionRow: View {
    let title: String, detail: String, state: Permissions.State
    let request: () -> Void, pane: String
    var body: some View {
        LabeledContent {
            if state == .granted {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                HStack { Button("Allow", action: request).buttonStyle(.glassProminent); Button("Open Settings") { Permissions.open(pane) }.buttonStyle(.glass) }
            }
        } label: {
            Text(title); Text(detail)
        }
    }
}

struct PermissionList: View {
    private let status = PermissionStatus.shared
    var body: some View {
        Group {
            PermissionRow(title: "Screen Recording", detail: "See the screen and find controls.", state: status.screen, request: Permissions.requestScreen, pane: "Privacy_ScreenCapture")
            PermissionRow(title: "Accessibility", detail: "Click, type, and notice when you take over.", state: status.accessibility, request: Permissions.requestAccessibility, pane: "Privacy_Accessibility")
            PermissionRow(title: "Microphone", detail: "Optional. Only to speak to Glide.", state: status.microphone, request: { Task { _ = await Permissions.requestMicrophone(); status.refresh() } }, pane: "Privacy_Microphone")
            PermissionRow(title: "Speech Recognition", detail: "Optional. Turns your voice into text on this Mac.", state: status.speech, request: { Task { _ = await Permissions.requestSpeech(); status.refresh() } }, pane: "Privacy_SpeechRecognition")
        }
        .task { await status.watch() }
    }
}

struct PermissionsPane: View {
    var body: some View {
        Form {
            Section { PermissionList() } footer: {
                Text("Glide sees your screen only while working on a task, and hears you only while listening. If Glide isn’t listed in System Settings, add it with the + button.")
            }
        }
        .formStyle(.grouped)
    }
}

struct UsageSection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let u = model.settings.usage
        if !u.isEmpty {
            Section {
                ForEach(u.keys.sorted(), id: \.self) { id in
                    LabeledContent {
                        Text("\(u[id]!.sessions) tasks · \((u[id]!.input + u[id]!.output).formatted()) tokens").foregroundStyle(.secondary)
                    } label: {
                        Label { Text(model.info(id)?.name ?? id) } icon: { ProviderLogo(id: id, size: 16) }
                    }
                }
            } header: { Text("Usage on this Mac") }
        }
    }
}

struct AboutPane: View {
    @Bindable private var updater = Updater.shared
    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                    Text("Glide").font(.title.weight(.semibold))
                    Text("Version \(Updater.version)").foregroundStyle(.secondary)
                    Button("Check for Updates…") { updater.check() }.buttonStyle(.glass)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                if updater.isAvailable { Toggle("Check for updates automatically", isOn: $updater.checksAutomatically) }
            }
            Section("Privacy") {
                LabeledContent("Screenshots") { Text("Sent only to the provider you choose, never saved").foregroundStyle(.secondary) }
                LabeledContent("Keys and sign-ins") { Text("In your Keychain").foregroundStyle(.secondary) }
                LabeledContent("Voice") { Text("Recognized on this Mac when supported").foregroundStyle(.secondary) }
                LabeledContent("Glide’s windows") { Text("Hidden from its own screenshots").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Memory

struct MemorySections: View {
    @Environment(AppModel.self) private var model
    @State private var facts: [String] = []
    @State private var draft = ""

    var body: some View {
        Group {
            Section {
                if facts.isEmpty {
                    Text("Nothing saved yet. Say “remember that I prefer Brave” and Glide keeps it here.").foregroundStyle(.secondary)
                }
                ForEach(Array(facts.enumerated()), id: \.offset) { i, f in
                    HStack {
                        Text(f).textSelection(.enabled)
                        Spacer()
                        Button(role: .destructive) { save(facts.enumerated().filter { $0.offset != i }.map(\.element)) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Forget this")
                    }
                }
                HStack {
                    TextField("Add a fact", text: $draft, prompt: Text("e.g. My editor is Cursor")).onSubmit(add)
                    Button("Add", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("What Glide remembers") } footer: {
                Text("Kept on this Mac and sent to your AI with each task. Glide never saves passwords, codes, keys or card numbers.")
            }
            Section {
                Button("Forget Everything", role: .destructive) { save([]) }.disabled(facts.isEmpty)
                Button("Clear Session") { model.clearSession() }
            } footer: { Text("Clear Session forgets earlier tasks in this session. It also resets after 15 minutes idle.") }
        }
        .onAppear { facts = Core.shared.call("memory") as? [String] ?? [] }
    }

    private func add() {
        let f = draft.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return }
        save(facts + [f]); draft = ""
    }

    private func save(_ new: [String]) { facts = Core.shared.call("set_memory", ["facts": new]) as? [String] ?? new }
}
