import AppKit
import SwiftUI

/// Setup in three screens: connect an AI, allow two permissions, try it.
/// It opens on the first screen still to do, so the restart Screen Recording needs doesn't lose your place.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step: Step?
    private enum Step: Int, CaseIterable { case connect, permissions, ready }

    private var current: Step { step ?? firstToDo }
    private var firstToDo: Step { !model.isConnected(model.settings.provider) ? .connect : PermissionStatus.shared.canWork ? .ready : .permissions }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            Group {
                switch current {
                case .connect: connect
                case .permissions: PermissionStep { step = .ready }
                case .ready: ready
                }
            }
            .frame(maxWidth: 460)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            .id(current)
            Spacer(minLength: 20)
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(s == current ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary)).frame(width: s == current ? 18 : 6, height: 6)
                }
            }
            .accessibilityElement().accessibilityLabel("Step \(current.rawValue + 1) of \(Step.allCases.count)")
            .padding(.bottom, 20)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.4), value: current)
        .onAppear { step = firstToDo }
    }

    private var connect: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
            StepHeader("Welcome to Glide", "Ask for something, and Glide does it on your Mac. First, choose the AI it uses.")
            ConnectView { step = PermissionStatus.shared.canWork ? .ready : .permissions }
            Button("Skip for now") { step = PermissionStatus.shared.canWork ? .ready : .permissions }.buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var ready: some View {
        VStack(spacing: 20) {
            KeyCaps(caps).scaleEffect(1.6).padding(.bottom, 8)
            StepHeader("Open Glide from any app", "Press these keys and type what you want. Or hold them and say it.")
            if model.isConnected(model.settings.provider) {
                VStack(spacing: 10) {
                    Text("Try one now").font(.callout).foregroundStyle(.secondary)
                    ForEach(["What’s on my screen?", "Show me where to turn on Dark Mode", "Open Notes and start a shopping list"], id: \.self) { t in
                        Button { finish(t) } label: {
                            HStack { Text(t); Spacer(); Image(systemName: "arrow.up.circle.fill").foregroundStyle(.tint) }
                                .padding(.horizontal, 16).padding(.vertical, 11).contentShape(.rect(cornerRadius: 16))
                        }
                        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
                    }
                }
            }
            Button("Start Using Glide") { finish() }.buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }
    }

    /// "⌃⌥Space" as one cap per modifier, then the key.
    private var caps: [String] {
        let d = model.settings.shortcut.display, mods = d.prefix { "⌃⌥⇧⌘".contains($0) }
        return mods.map(String.init) + [String(d.dropFirst(mods.count))]
    }

    private func finish(_ task: String? = nil) {
        model.set(["onboarded": true])
        SettingsController.shared.close()
        PanelController.shared.show()
        if let task { model.submit(task) }
    }
}

private struct StepHeader: View {
    let title: String, text: String
    init(_ title: String, _ text: String) { self.title = title; self.text = text }
    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.largeTitle.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The two permissions Glide can't work without. Microphone and speech are asked for on first use of voice.
private struct PermissionStep: View {
    let next: () -> Void
    private let status = PermissionStatus.shared
    @State private var asked = false

    var body: some View {
        VStack(spacing: 20) {
            StepHeader("Allow two things", "Turn on Glide in System Settings for each. This page updates by itself.")
            VStack(spacing: 10) {
                row("hand.point.up.left.fill", "Accessibility", "To click and type for you", status.accessibility) {
                    Permissions.requestAccessibility()
                    asked = true
                }
                row("rectangle.dashed.badge.record", "Screen Recording", "To see what you see, only during a task", status.screen) {
                    Permissions.requestScreen()
                    if asked { Permissions.open("Privacy_ScreenCapture") } // macOS shows its own prompt only once
                    asked = true
                }
            }
            if asked, !status.canWork {
                VStack(spacing: 6) {
                    Text("Already on in System Settings but not here? Turn Glide off and on again there, then restart it.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    Button("Restart Glide") { Permissions.relaunch() }.buttonStyle(.link)
                }
                .font(.callout)
            }
            Button(status.canWork ? "Continue" : "Do this later", action: next).buttonStyle(.glass).controlSize(.large)
        }
        .task { await status.watch() }
        // Show both checkmarks for a moment, then move on.
        .task(id: status.canWork) { if status.canWork, (try? await Task.sleep(for: .seconds(0.8))) != nil { next() } }
    }

    private func row(_ symbol: String, _ title: String, _ detail: String, _ state: Permissions.State, _ request: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(detail).font(.callout).foregroundStyle(.secondary) }
            Spacer()
            if state == .granted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else { Button("Allow", action: request).buttonStyle(.glassProminent).accessibilityLabel("Allow \(title)") }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
    }
}
