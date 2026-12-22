import AppKit
import SwiftUI

// MARK: - Connecting an account

extension AppModel {
    func isConnected(_ id: String) -> Bool { keys[id] != nil || (settings.provider == id && info(id)?.needsKey == false) }

    /// Connects a provider, checks that it answers, then makes it the one Glide uses.
    /// ChatGPT signs in through the browser; so does OpenRouter when no key is given.
    func connect(_ id: String, key typed: String = "") async throws {
        var key = typed
        if id == "chatgpt" {
            if settings.agentHostId.isEmpty { set(["agent_host_id": "urn:uuid:\(UUID().uuidString.lowercased())"]) }
            let session = try await SignIn.chatGPT(hostID: settings.agentHostId, clientID: settings.chatgptClientId)
            set(["chatgpt_client_id": session.clientID])
            try setKeyOrThrow(id, session.json)
            // Plans differ in the models they include: keep the current choice only if this account has it.
            let models = (try? await Core.shared.callAsync("models", ["provider": id]).get()) as? [String] ?? []
            if let first = models.first, !models.contains(settings.providers[id]?.model ?? info(id)?.model ?? "") { setOverride(id, ["model": first]) }
        } else if id == "openrouter", key.isEmpty {
            key = try await SignIn.openRouter()
        }
        NSApp.activate() // back from the browser
        let args = key.isEmpty ? ["provider": id] : ["provider": id, "key": key]
        if case .failure(let e) = await Core.shared.callAsync("test", args) { throw SignIn.Failure(e.message) }
        try Task.checkCancellation()
        if !key.isEmpty { try setKeyOrThrow(id, key) }
        set(["provider": id])
    }

    private func setKeyOrThrow(_ id: String, _ key: String) throws {
        setKey(id, key)
        if keys[id] == nil { throw SignIn.Failure("Glide couldn’t save to your Keychain. Unlock it and try again.") }
    }

    /// Which provider a pasted key belongs to, from its prefix.
    static func provider(forKey key: String) -> String? {
        // Longer prefixes first: "sk-" alone is OpenAI.
        [("sk-ant-", "anthropic"), ("sk-or-", "openrouter"), ("AIza", "gemini"), ("nvapi-", "nvidia"), ("gsk_", "groq"), ("xai-", "xai"), ("sk-", "openai")]
            .first { key.hasPrefix($0.0) }?.1
    }
}

/// Runs one connection at a time and holds its state for the view.
@MainActor @Observable
final class Connector {
    var busy: String?
    var error: String?
    private var task: Task<Void, Never>?

    func start(_ id: String, key: String = "", done: @escaping (String) -> Void) {
        task?.cancel()
        busy = id; error = nil
        task = Task {
            do {
                try await AppModel.shared.connect(id, key: key)
                guard !Task.isCancelled else { return }
                busy = nil
                done(id)
            } catch {
                guard !Task.isCancelled else { return }
                busy = nil
                self.error = error.localizedDescription
            }
        }
    }

    func cancel() { task?.cancel(); task = nil; busy = nil; error = nil }
}

/// Pick an account and connect it. Used by setup and by Settings → AI.
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var connector = Connector()
    @State private var keyFor: String?
    @State private var showPlanNote = false
    var done: () -> Void

    private let popular: [(id: String, title: String, detail: String)] = [
        ("chatgpt", "Continue with ChatGPT", "Use the ChatGPT plan you already have"),
        ("anthropic", "Connect Claude", "With an API key from Anthropic"),
        ("gemini", "Connect Gemini", "Has a free tier"),
        ("openrouter", "Continue with OpenRouter", "One account for Claude, GPT and hundreds more"),
    ]

    var body: some View {
        Group {
            if showPlanNote { planNote }
            else if let id = connector.busy, id == "chatgpt" || (id == "openrouter" && keyFor == nil) { browserWait(id) }
            else if let id = keyFor, let p = model.info(id) { KeyEntry(p: p, connector: connector, back: { connector.cancel(); keyFor = nil }, done: finished).id(id) }
            else { choices }
        }
        .transition(.asymmetric(insertion: .opacity, removal: .identity)) // no overlapping screens
        .animation(.smooth(duration: 0.25), value: keyFor)
        .animation(.smooth(duration: 0.25), value: connector.busy)
        .onDisappear { connector.cancel() }
    }

    private var choices: some View {
        VStack(spacing: 10) {
            ForEach(popular, id: \.id) { c in
                Button { choose(c.id) } label: {
                    HStack(spacing: 14) {
                        ProviderLogo(id: c.id, size: 24).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).font(.headline)
                            Text(c.detail).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.callout.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .contentShape(.rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
            }
            if let e = connector.error { ErrorText(e) }
            Menu("More options") {
                ForEach(model.catalog.filter { p in p.id != "custom" && !popular.contains { $0.id == p.id } }) { p in Button(p.name) { choose(p.id) } }
            }
            .menuStyle(.button).buttonStyle(.plain).foregroundStyle(.secondary).fixedSize().padding(.top, 4)
        }
    }

    private func browserWait(_ id: String) -> some View {
        VStack(spacing: 14) {
            ProviderLogo(id: id, size: 40)
            Text("Finish signing in in your browser").font(.headline)
            ProgressView().controlSize(.small)
            Button("Cancel") { connector.cancel() }.buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    /// OpenAI asks apps to show this once, after the first sign-in that uses the plan.
    private var planNote: some View {
        VStack(spacing: 12) {
            ProviderLogo(id: "chatgpt", size: 40)
            Text("You’re using your ChatGPT plan").font(.title3.weight(.semibold))
            Text("Glide’s requests count toward your plan’s usage. You can review or limit that in ChatGPT settings.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("Got It") { showPlanNote = false; done() }.buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            Link("Manage usage", destination: chatGPTUsage).font(.callout)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private func choose(_ id: String) {
        if id == "chatgpt" || id == "openrouter" { connector.start(id, done: finished) } else { connector.error = nil; keyFor = id }
    }

    private func finished(_ id: String) {
        keyFor = nil
        if id == "chatgpt", !UserDefaults.standard.bool(forKey: "chatgptPlanNoteShown") {
            UserDefaults.standard.set(true, forKey: "chatgptPlanNoteShown")
            showPlanNote = true
        } else { done() }
    }
}

let chatGPTUsage = URL(string: "https://chatgpt.com/settings/usage")!

struct ErrorText: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
            .lineLimit(4).fixedSize(horizontal: false, vertical: true)
    }
}

/// Two steps: get a key, paste it. A pasted key is recognized and connects by itself.
private struct KeyEntry: View {
    let p: ProviderInfo
    let connector: Connector
    let back: () -> Void
    let done: (String) -> Void
    @State private var key = ""

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) { ProviderLogo(id: p.id, size: 26); Text("Connect \(p.name)").font(.title3.weight(.semibold)) }
            VStack(alignment: .leading, spacing: 14) {
                step(1, p.needsKey ? "Create a key and copy it" : p.hint) {
                    Button(p.needsKey ? "Open \(URL(string: p.keyUrl)?.host() ?? "site")" : "Get Ollama") { NSWorkspace.shared.open(URL(string: p.keyUrl)!) }.buttonStyle(.glass)
                }
                if p.needsKey {
                    step(2, "Come back and paste it") {
                        Button("Paste Key") { if let s = NSPasteboard.general.string(forType: .string) { key = s } }.buttonStyle(.glassProminent)
                    }
                    SecureField("API key", text: $key, prompt: Text("Or type it here")).textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(connect)
                }
            }
            .padding(16)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
            if p.id == "anthropic" {
                Text("Anthropic bills API use separately. A Claude Pro or Max plan can’t be used in other apps.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if let e = connector.error { ErrorText(e) }
            HStack(spacing: 10) {
                Button("Back", action: back).buttonStyle(.glass)
                Button(action: connect) { if connector.busy != nil { ProgressView().controlSize(.small) } else { Text("Connect") } }
                    .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(connector.busy != nil || (p.needsKey && trimmed.isEmpty))
            }
            .controlSize(.large)
        }
        .onChange(of: key) { old, new in
            // A whole key arriving at once is a paste: connect without another click.
            if new.count - old.count > 15, AppModel.provider(forKey: trimmed) != nil { connect() }
        }
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func connect() {
        guard connector.busy == nil, !p.needsKey || !trimmed.isEmpty else { return }
        connector.start(AppModel.provider(forKey: trimmed) ?? p.id, key: trimmed, done: done)
    }

    private func step(_ n: Int, _ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.callout.weight(.bold).monospacedDigit()).frame(width: 24, height: 24).background(.quaternary, in: .circle)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action()
        }
    }
}
