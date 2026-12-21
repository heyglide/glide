import AppKit
import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step = 0
    @State private var pick = "openrouter"
    @State private var key = ""
    @State private var status: (ok: Bool, text: String)?
    @State private var busy = false
    private let steps = 5

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Group {
                switch step {
                case 0: welcome
                case 1: permissions
                case 2: shortcut
                case 3: provider
                default: done
                }
            }
            .frame(maxWidth: 560)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            .id(step)
            Spacer(minLength: 24)
            HStack(spacing: 6) {
                ForEach(0..<steps, id: \.self) { i in
                    Capsule().fill(i == step ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary)).frame(width: i == step ? 18 : 6, height: 6)
                }
            }
            .padding(.bottom, 24)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.4), value: step)
    }

    private func header(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.largeTitle.weight(.semibold))
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func nav(back: Bool = true, next: String = "Continue", action: (() -> Void)? = nil) -> some View {
        HStack(spacing: 10) {
            if back { Button("Back") { step -= 1 }.buttonStyle(.glass).controlSize(.large) }
            Button(next) { (action ?? { step += 1 })() }.buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }
        .padding(.top, 24)
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
            header("Meet Glide", "Tell your Mac what to do. Glide sees the screen, then clicks, types and navigates for you. Or it shows you how.")
            nav(back: false, next: "Get Started")
        }
    }

    private var permissions: some View {
        VStack(spacing: 18) {
            header("Let Glide see and act", "macOS asks you to allow these. You can change them later in System Settings.")
            Form { Section { PermissionList() } }.formStyle(.grouped).scrollDisabled(true).frame(height: 290)
            nav()
        }
    }

    private var shortcut: some View {
        VStack(spacing: 18) {
            header("Open Glide from anywhere", "Press your shortcut in any app. Glide appears at the top of the screen.")
            ShortcutRecorder().controlSize(.extraLarge)
            Text("Click to change it.").font(.callout).foregroundStyle(.secondary)
            nav()
        }
    }

    private var provider: some View {
        VStack(spacing: 16) {
            header("Connect your AI", "Glide runs on your own AI account. No account? Choose Custom to run a free local model with Ollama.")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(model.catalog) { p in
                    Button { pick = p.id; status = nil } label: {
                        VStack(spacing: 6) {
                            ProviderLogo(id: p.id, size: 22)
                            Text(p.name.replacingOccurrences(of: "Google ", with: "")).font(.caption).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                    }
                    .buttonStyle(.glass)
                    .tint(pick == p.id ? .accentColor : nil)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(pick == p.id ? Color.accentColor : .clear, lineWidth: 1.5))
                }
            }
            HStack {
                SecureField("API key", text: $key, prompt: Text(model.info(pick)?.needsKey == false ? "Optional for local models" : "Paste your \(model.info(pick)?.name ?? "") key"))
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                if let p = model.info(pick) { Link(!p.needsKey ? "Get Ollama" : "Get a key", destination: URL(string: p.keyUrl)!) }
            }
            if let s = status { Label(s.text, systemImage: s.ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(s.ok ? .green : .red).font(.callout) }
            HStack(spacing: 10) {
                Button("Back") { step -= 1 }.buttonStyle(.glass).controlSize(.large)
                Button("Skip") { step += 1 }.buttonStyle(.glass).controlSize(.large)
                Button { Task { await connect() } } label: { if busy { ProgressView().controlSize(.small) } else { Text("Connect") } }
                    .buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(busy)
            }
            .padding(.top, 8)
        }
    }

    private var done: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(.green).symbolEffect(.bounce, value: step)
            header("You’re all set", "Press \(model.settings.shortcut.display) from any app, then type or speak.")
            nav(next: "Start Using Glide") {
                model.set(["onboarded": true])
                SettingsController.shared.close()
                PanelController.shared.show()
            }
        }
    }

    private func connect() async {
        busy = true
        if !key.isEmpty { model.setKey(pick, key) }
        model.set(["provider": pick])
        switch await Core.shared.callAsync("test", ["provider": pick]) {
        case .success: status = (true, "Connected"); try? await Task.sleep(for: .milliseconds(600)); step += 1
        case .failure(let e): status = (false, e.message)
        }
        busy = false
    }
}
