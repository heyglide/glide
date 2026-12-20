import AppKit
import Combine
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
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, providers, instructions, memory, permissions, usage, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"; case .providers: "AI Providers"; case .instructions: "Custom Instructions"; case .memory: "Memory"
        case .permissions: "Permissions"; case .usage: "Usage"; case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"; case .providers: "sparkles"; case .instructions: "text.alignleft"; case .memory: "brain"
        case .permissions: "lock.shield"; case .usage: "chart.bar"; case .about: "info.circle"
        }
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
                    case .providers: ProvidersPane()
                    case .instructions: InstructionsPane()
                    case .memory: MemoryPane()
                    case .permissions: PermissionsPane()
                    case .usage: UsagePane()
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
    var body: some View {
        Form {
            Section {
                LabeledContent("Open Glide") { ShortcutRecorder() }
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
            } footer: { Text("Action speed is how quickly Glide clicks and types. It doesn’t change the AI model’s speed.") }

            Section("Safety") {
                Toggle("Review before sending, posting, buying or deleting", isOn: Binding(get: { model.settings.confirmSensitive }, set: { model.set(["confirm_sensitive": $0]) }))
                LabeledContent("Token limit per task") {
                    TextField("", value: Binding(get: { model.settings.sessionTokenLimit }, set: { model.set(["session_token_limit": max(0, $0)]) }), format: .number)
                        .multilineTextAlignment(.trailing).frame(width: 110)
                }
                LabeledContent("Max steps per task") {
                    TextField("", value: Binding(get: { model.settings.maxSteps }, set: { model.set(["max_steps": min(300, max(5, $0))]) }), format: .number)
                        .multilineTextAlignment(.trailing).frame(width: 70)
                }
            }

            Section("Voice") {
                LabeledContent("Speech recognition", value: "On this Mac")
                Toggle("Speak replies", isOn: Binding(get: { model.settings.speak }, set: { model.set(["speak": $0]) }))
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
                        .buttonStyle(.borderless).help("Play a sample")
                }
                Button("Get More Voices…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent")!) }
                    .buttonStyle(.link)
                LabeledContent("Push to talk") { Text("Hold \(model.settings.shortcut.display)").foregroundStyle(.secondary) }
                Picker("Language", selection: Binding(get: { model.settings.voiceLocale }, set: { model.set(["voice_locale": $0]) })) {
                    Text("System language").tag("")
                    Divider()
                    ForEach(["en-US", "en-GB", "es-ES", "fr-FR", "de-DE", "it-IT", "pt-BR", "ja-JP", "zh-CN", "ko-KR"], id: \.self) { id in
                        Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                    }
                }
            }

            Section("Controls") {
                LabeledContent("Stop a task") { KeyCaps(["esc", "esc"]) }
                LabeledContent("Switch voice and typing") { KeyCaps(["⌘", "D"]) }
                LabeledContent("Take over") { Text("Move the mouse or type").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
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

struct ProvidersPane: View {
    @Environment(AppModel.self) private var model
    @State private var selected: String?

    var body: some View {
        HStack(spacing: 0) {
            List(model.catalog, selection: $selected) { p in
                HStack(spacing: 10) {
                    ProviderLogo(id: p.id, size: 18).frame(width: 28, height: 28).background(.background.secondary, in: .rect(cornerRadius: 7))
                    Text(p.name)
                    Spacer()
                    if model.settings.provider == p.id {
                        Text("In use").font(.caption.weight(.semibold)).foregroundStyle(.tint)
                    } else if model.keys[p.id] != nil || !p.needsKey {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Key saved")
                    }
                }
                .padding(.vertical, 2)
                .tag(p.id)
            }
            .frame(width: 230)
            Divider()
            if let id = selected, let p = model.info(id) {
                ProviderDetail(p: p).id(id)
            } else {
                ContentUnavailableView("Choose a provider", systemImage: "sparkles")
            }
        }
        .onAppear { selected = selected ?? model.settings.provider }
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

    private var override: Override? { model.settings.providers[p.id] }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ProviderLogo(id: p.id, size: 30).frame(width: 48, height: 48).background(.background.secondary, in: .rect(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(.title3.weight(.semibold))
                        Text(p.hint).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.settings.provider == p.id {
                        Label("In use", systemImage: "checkmark").foregroundStyle(.tint)
                    } else {
                        Button("Use for Glide") { model.set(["provider": p.id]) }.buttonStyle(.glassProminent)
                    }
                }
            }
            Section {
                HStack {
                    SecureField("API key", text: $key, prompt: Text(model.keys[p.id].map { "Saved \($0)" } ?? (p.needsKey ? "Paste your key" : "Optional for local models")))
                        .onSubmit(saveKey)
                    Button("Save", action: saveKey).disabled(key.isEmpty)
                    if model.keys[p.id] != nil { Button("Remove", role: .destructive) { model.setKey(p.id, "") } }
                }
                Link(p.id == "custom" ? "Get Ollama" : "Get a \(p.name) key", destination: URL(string: p.keyUrl)!).font(.callout)
            } header: { Text("API Key") } footer: { Text("Stored in your Mac’s Keychain. Glide never shows it again.") }

            Section {
                HStack {
                    TextField("Model", text: $modelName, prompt: Text(p.model)).onSubmit { model.setOverride(p.id, ["model": modelName]) }
                    if !models.isEmpty {
                        Menu("Choose") { ForEach(models, id: \.self) { m in Button(m) { modelName = m; model.setOverride(p.id, ["model": m]) } } }
                            .fixedSize()
                    }
                    Button("Fetch Models") { Task { await fetch() } }.disabled(busy)
                }
                if p.id == "custom" {
                    TextField("Server URL", text: $baseUrl, prompt: Text(p.baseUrl)).onSubmit { model.setOverride(p.id, ["base_url": baseUrl]) }
                    HStack {
                        ForEach([("Ollama", "http://localhost:11434/v1"), ("LM Studio", "http://localhost:1234/v1"), ("vLLM", "http://localhost:8000/v1"), ("llama.cpp", "http://localhost:8080/v1")], id: \.0) { name, url in
                            Button(name) { baseUrl = url; model.setOverride(p.id, ["base_url": url, "format": "openai"]) }.buttonStyle(.glass).controlSize(.small)
                        }
                    }
                    Picker("API format", selection: Binding(get: { override?.format ?? "openai" }, set: { model.setOverride(p.id, ["format": $0]) })) {
                        Text("OpenAI-compatible").tag("openai"); Text("Anthropic").tag("anthropic")
                    }
                } else {
                    DisclosureGroup("Advanced") {
                        TextField("Base URL", text: $baseUrl, prompt: Text(p.baseUrl)).onSubmit { model.setOverride(p.id, ["base_url": baseUrl]) }
                    }
                }
            } header: { Text("Model") } footer: { Text("Pick a model that can see images.") }

            Section {
                Picker("Thinking", selection: Binding(get: { override?.thinking ?? "auto" }, set: { model.setOverride(p.id, ["thinking": $0]) })) {
                    Text("Auto").tag("auto")
                    Divider()
                    Text("Off").tag("off"); Text("Low").tag("low"); Text("Medium").tag("medium"); Text("High").tag("high"); Text("Max").tag("max")
                }
            } header: { Text("Reasoning") } footer: {
                Text("How long the model thinks before each step. More thinking handles harder tasks but is slower and uses more tokens. Auto keeps the model’s default. Some models can’t turn thinking fully off, so Off uses the lowest setting there.")
            }

            Section {
                HStack {
                    Button { Task { await test() } } label: { Text("Test Connection") }.disabled(busy)
                    if busy { ProgressView().controlSize(.small) }
                    if let r = result {
                        Label(r.text, systemImage: r.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(r.ok ? .green : .red).lineLimit(2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { modelName = override?.model ?? ""; baseUrl = override?.baseUrl ?? "" }
    }

    private func saveKey() { guard !key.isEmpty else { return }; model.setKey(p.id, key); key = "" }

    private func test() async {
        busy = true; result = nil
        if !modelName.isEmpty { model.setOverride(p.id, ["model": modelName]) }
        switch await Core.shared.callAsync("test", ["provider": p.id]) {
        case .success(let r): result = (true, "Connected. Reply: “\(String(describing: r).prefix(40))”")
        case .failure(let e): result = (false, e.message)
        }
        busy = false
    }

    private func fetch() async {
        busy = true
        switch await Core.shared.callAsync("models", ["provider": p.id]) {
        case .success(let r): models = r as? [String] ?? []; result = (true, "\(models.count) models available")
        case .failure(let e): result = (false, e.message)
        }
        busy = false
    }
}

// MARK: - Instructions, permissions, usage, about

struct InstructionsPane: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    var body: some View {
        Form {
            Section {
                TextEditor(text: $text).font(.body).frame(minHeight: 220).scrollContentBackground(.hidden)
                    .onChange(of: text) { model.set(["custom_instructions": text]) }
            } footer: { Text("Preferences Glide follows on every task. For example: “Use Apple Mail for email.”") }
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
    @State private var tick = 0
    let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()
    var body: some View {
        let _ = tick
        Group {
            PermissionRow(title: "Screen Recording", detail: "See the screen and find controls.", state: Permissions.screen, request: Permissions.requestScreen, pane: "Privacy_ScreenCapture")
            PermissionRow(title: "Accessibility", detail: "Click, type, and notice when you take over.", state: Permissions.accessibility, request: { Permissions.requestAccessibility(); InputWatch.shared.start() }, pane: "Privacy_Accessibility")
            PermissionRow(title: "Microphone", detail: "Optional. Only to speak to Glide.", state: Permissions.microphone, request: { Task { _ = await Permissions.requestMicrophone(); tick += 1 } }, pane: "Privacy_Microphone")
            PermissionRow(title: "Speech Recognition", detail: "Optional. Turns your voice into text on this Mac.", state: Permissions.speech, request: { Task { _ = await Permissions.requestSpeech(); tick += 1 } }, pane: "Privacy_SpeechRecognition")
        }
        .onReceive(timer) { _ in tick += 1; InputWatch.shared.start() }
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

struct UsagePane: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let u = model.settings.usage
        let tasks = u.values.reduce(0) { $0 + $1.sessions }, secs = u.values.reduce(0) { $0 + $1.seconds }
        let tokens = u.values.reduce(0) { $0 + $1.input + $1.output }
        Form {
            Section {
                LabeledContent("Tasks", value: tasks, format: .number)
                LabeledContent("Time", value: Duration.seconds(secs), format: .units(allowed: [.hours, .minutes], width: .abbreviated))
                LabeledContent("Tokens", value: tokens, format: .number)
            } footer: { Text("Counted on this Mac. Your provider bills you directly.") }
            if !u.isEmpty {
                Section("By provider") {
                    ForEach(u.keys.sorted(), id: \.self) { id in
                        LabeledContent {
                            Text("\(u[id]!.sessions) tasks · \((u[id]!.input + u[id]!.output).formatted()) tokens").foregroundStyle(.secondary)
                        } label: {
                            Label { Text(model.info(id)?.name ?? id) } icon: { ProviderLogo(id: id, size: 16) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct AboutPane: View {
    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                    Text("Glide").font(.title.weight(.semibold))
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2")").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            Section("Privacy") {
                LabeledContent("Screenshots") { Text("Sent only to the provider you choose, never saved").foregroundStyle(.secondary) }
                LabeledContent("API keys") { Text("In your Keychain").foregroundStyle(.secondary) }
                LabeledContent("Voice") { Text("Recognized on this Mac when supported").foregroundStyle(.secondary) }
                LabeledContent("Glide’s windows") { Text("Hidden from its own screenshots").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Memory

struct MemoryPane: View {
    @Environment(AppModel.self) private var model
    @State private var facts: [String] = []
    @State private var draft = ""

    var body: some View {
        Form {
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
                Text("Stored on this Mac in memory.json and added to every request (about 300 tokens at most). Glide never saves passwords, codes, keys or card numbers.")
            }
            Section {
                Button("Forget Everything", role: .destructive) { save([]) }.disabled(facts.isEmpty)
                Button("Clear Session") { model.clearSession() }
            } footer: { Text("Clear Session forgets earlier tasks in this session. It also resets after 15 minutes idle.") }
        }
        .formStyle(.grouped)
        .onAppear { facts = Core.shared.call("memory") as? [String] ?? [] }
    }

    private func add() {
        let f = draft.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return }
        save(facts + [f]); draft = ""
    }

    private func save(_ new: [String]) { facts = Core.shared.call("set_memory", ["facts": new]) as? [String] ?? new }
}
