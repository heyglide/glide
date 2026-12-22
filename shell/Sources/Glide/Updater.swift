import AppKit
import Sparkle
import SwiftUI

/// In-app updates. Sparkle checks the feed, verifies the EdDSA signature, swaps the app and relaunches it;
/// this class only draws what Sparkle asks for, in Glide's own window.
@MainActor @Observable
final class Updater: NSObject {
    static let shared = Updater()

    enum Phase: Equatable {
        case checking
        case upToDate
        case found(version: String, size: Int64, notes: String, link: URL?)
        case downloading(received: Int64, total: Int64)
        case preparing(Double)
        case ready
        case installing
        case failed(String)
        /// First launch of a new version.
        case updated(notes: String)
    }

    private(set) var phase = Phase.checking
    @ObservationIgnored private var sparkle: SPUUpdater?
    @ObservationIgnored private var window: NSWindow?
    /// What Sparkle is waiting for. Each must be answered exactly once.
    @ObservationIgnored private var answer: ((SPUUserUpdateChoice) -> Void)?
    @ObservationIgnored private var cancel: (() -> Void)?
    @ObservationIgnored private var acknowledge: (() -> Void)?

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let releases = URL(string: "https://github.com/heyglide/glide/releases")!

    var checksAutomatically: Bool {
        get { access(keyPath: \.checksAutomatically); return sparkle?.automaticallyChecksForUpdates ?? false }
        set { withMutation(keyPath: \.checksAutomatically) { sparkle?.automaticallyChecksForUpdates = newValue } }
    }
    private(set) var isAvailable = false

    func start() {
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do {
            try updater.start()
            sparkle = updater
            isAvailable = true
        } catch {
            NSLog("Updates are off: %@", error.localizedDescription) // for example, no SUPublicEDKey yet
        }
        welcomeAfterUpdate()
    }

    /// Also brings back an update that is already on screen.
    @objc func check() {
        guard let sparkle else {
            show(.failed("This build can’t update itself. Download the latest version from GitHub."))
            return
        }
        sparkle.checkForUpdates()
    }

    // MARK: Buttons

    func install() { reply(.install) }
    func skip() { reply(.skip); close() }
    func close() { window?.close() }

    private func reply(_ choice: SPUUserUpdateChoice) {
        let a = answer
        answer = nil
        a?(choice)
    }

    // MARK: Window

    private func show(_ new: Phase, activate: Bool = true) {
        phase = new
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Glide Update"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            let host = NSHostingView(rootView: UpdateView())
            host.sizingOptions = []
            w.contentView = host
            window = w
        }
        guard let window else { return }
        // Past the download there is nothing left to cancel.
        window.standardWindowButton(.closeButton)?.isEnabled = switch new { case .preparing, .installing: false; default: true }
        let size = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 440, height: new.height)).size
        if window.isVisible {
            // Grow from the middle, so the icon doesn't jump.
            let f = window.frame
            window.setFrame(NSRect(x: f.minX, y: f.midY - size.height / 2, width: size.width, height: size.height), display: true,
                            animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        } else {
            window.setContentSize(NSSize(width: 440, height: new.height))
            window.center()
        }
        if activate {
            // The bar floats above every window and would cover this one.
            if !AppModel.shared.isRunning { PanelController.shared.hide() }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else if !window.isVisible {
            window.orderFrontRegardless() // a background check never takes the keyboard
        }
    }

    // MARK: After an update

    private func welcomeAfterUpdate() {
        let d = UserDefaults.standard, last = d.string(forKey: "lastVersion")
        d.set(Self.version, forKey: "lastVersion")
        let notes = d.string(forKey: "updateNotes") ?? ""
        d.removeObject(forKey: "updateNotes")
        if let last, last != Self.version, AppModel.shared.settings.onboarded { show(.updated(notes: notes)) }
    }
}

extension Updater.Phase {
    var notes: String {
        switch self { case .found(_, _, let n, _), .updated(let n): n; default: "" }
    }
    fileprivate var height: CGFloat { notes.isEmpty ? 330 : 560 }
}

extension Updater: NSWindowDelegate {
    /// Closing means "later", or stops what is still in progress.
    func windowWillClose(_: Notification) {
        reply(.dismiss)
        let c = cancel, a = acknowledge
        cancel = nil
        acknowledge = nil
        c?()
        a?()
    }
}

extension Updater: SPUUpdaterDelegate {
    /// A background check waits for the next interval instead of interrupting a task.
    nonisolated func updater(_: SPUUpdater, mayPerform check: SPUUpdateCheck) throws {
        if check == .updatesInBackground, MainActor.assumeIsolated({ AppModel.shared.isRunning }) {
            throw NSError(domain: "app.glide.updates", code: 1, userInfo: [NSLocalizedDescriptionKey: "Glide is working on a task."])
        }
    }
}

extension Updater: SPUUserDriver {
    /// Not called: Info.plist sets SUEnableAutomaticChecks.
    func show(_: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancel = cancellation
        show(.checking)
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancel = nil
        answer = reply
        let notes = item.itemDescriptionFormat == "markdown" ? item.itemDescription ?? "" : ""
        UserDefaults.standard.set(notes, forKey: "updateNotes") // shown again after the relaunch
        show(.found(version: item.displayVersionString, size: Int64(item.contentLength), notes: notes,
                    link: item.isInformationOnlyUpdate ? item.infoURL ?? Self.releases : nil), activate: state.userInitiated)
    }

    // Release notes are embedded in the feed, so there is nothing to download.
    func showUpdateReleaseNotes(with _: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        cancel = nil
        acknowledge = acknowledgement
        let reason = ((error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber).flatMap { SPUNoUpdateFoundReason(rawValue: $0.int32Value) }
        switch reason {
        case .onLatestVersion, .onNewerThanLatestVersion: show(.upToDate)
        default: show(.failed(error.localizedDescription)) // for example, the update needs a newer macOS
        }
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        cancel = nil
        acknowledge = acknowledgement
        show(.failed((error as NSError).localizedRecoverySuggestion ?? error.localizedDescription))
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancel = cancellation
        show(.downloading(received: 0, total: 0), activate: false)
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        if case .downloading(let r, _) = phase { phase = .downloading(received: r, total: Int64(length)) }
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        if case .downloading(let r, let t) = phase { phase = .downloading(received: r + Int64(length), total: t) }
    }

    func showDownloadDidStartExtractingUpdate() {
        cancel = nil
        show(.preparing(0), activate: false)
    }

    func showExtractionReceivedProgress(_ progress: Double) { phase = .preparing(progress) }

    /// One click installs: carry on without asking again, unless a task has started in the meantime.
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard AppModel.shared.isRunning else { return reply(.install) }
        answer = reply
        show(.ready, activate: false)
    }

    func showInstallingUpdate(withApplicationTerminated _: Bool, retryTerminatingApplication _: @escaping () -> Void) {
        show(.installing, activate: false)
    }

    func showUpdateInstalledAndRelaunched(_: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    func dismissUpdateInstallation() {
        answer = nil
        cancel = nil
        acknowledge = nil
        close()
    }

    func showUpdateInFocus() { show(phase) }
}

// MARK: - View

private struct UpdateView: View {
    private let updater = Updater.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            ProgressIcon(phase: updater.phase).padding(.top, 44).padding(.bottom, 18)
            VStack(spacing: 6) {
                Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(detail).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            if updater.phase.notes.isEmpty { Spacer(minLength: 16) } else { ReleaseNotes(text: updater.phase.notes).padding(.vertical, 18) }
            buttons.controlSize(.large)
        }
        .padding(.horizontal, 28).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    private var title: String {
        switch updater.phase {
        case .checking: "Checking for updates…"
        case .upToDate: "You’re up to date"
        case .found(let v, _, _, _): "Glide \(v) is here"
        case .downloading: "Downloading…"
        case .preparing: "Getting it ready…"
        case .ready: "Ready to install"
        case .installing: "Installing…"
        case .failed: "Couldn’t update"
        case .updated: "Welcome to Glide \(Updater.version)"
        }
    }

    private var detail: String {
        switch updater.phase {
        case .checking: "This takes a moment."
        case .upToDate: "Glide \(Updater.version) is the latest version."
        case .found(_, let size, _, _): "You have \(Updater.version)." + (size > 0 ? " The download is \(size.formatted(.byteCount(style: .file)))." : "")
        case .downloading(let r, let t): t > 0 ? "\(min(r, t).formatted(.byteCount(style: .file))) of \(t.formatted(.byteCount(style: .file)))" : "Starting the download."
        case .preparing: "Checking the signature and unpacking."
        case .ready: "Glide is working on a task. Restart when it’s done."
        case .installing: "Glide will reopen by itself."
        case .failed(let message): message
        case .updated: lostAccess ? "macOS needs you to allow Glide again after this update." : "The update is installed."
        }
    }

    private var lostAccess: Bool { !PermissionStatus.shared.canWork }

    @ViewBuilder private var buttons: some View {
        switch updater.phase {
        case .checking, .downloading: Button("Cancel") { updater.close() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
        case .preparing, .installing: EmptyView()
        case .upToDate: primary("OK") { updater.close() }
        case .found(_, _, _, let link):
            HStack {
                Button("Skip This Version") { updater.skip() }.buttonStyle(.plain).foregroundStyle(.secondary)
                Spacer()
                Button("Later") { updater.close() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                if let link { primary("Learn More") { openURL(link); updater.close() } } else { primary("Install Update") { updater.install() } }
            }
        case .ready:
            HStack {
                Button("Later") { updater.close() }.buttonStyle(.glass)
                primary("Restart Now") { updater.install() }
            }
        case .failed:
            HStack {
                Button("Open GitHub") { openURL(Updater.releases); updater.close() }.buttonStyle(.glass)
                primary("Close") { updater.close() }
            }
        case .updated:
            if lostAccess { primary("Allow Access") { updater.close(); SettingsController.shared.show(.permissions) } } else { primary("Done") { updater.close() } }
        }
    }

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
    }
}

/// The app icon inside a ring that spins while checking, then fills with the download.
private struct ProgressIcon: View {
    let phase: Updater.Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var progress: Double? {
        switch phase {
        case .downloading(let r, let t) where t > 0: min(1, Double(r) / Double(t))
        case .preparing(let p): p
        case .upToDate, .ready, .updated: 1
        default: nil
        }
    }
    private var spins: Bool {
        switch phase { case .checking, .installing: true; case .downloading(_, let t): t == 0; default: false }
    }
    private var badge: (String, Color)? {
        switch phase {
        case .upToDate, .ready, .updated: ("checkmark.circle.fill", .green)
        case .failed: ("exclamationmark.circle.fill", .orange)
        default: nil
        }
    }

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
            .padding(16)
            .background {
                Circle().stroke(.quaternary, lineWidth: 4)
                if spins {
                    TimelineView(.animation(paused: reduceMotion)) { t in
                        Circle().trim(from: 0, to: 0.25).stroke(.tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360))
                    }
                } else if let progress {
                    Circle().trim(from: 0, to: progress).stroke(badge == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.green), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.smooth(duration: 0.25), value: progress)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge.0).font(.system(size: 28)).symbolRenderingMode(.palette).foregroundStyle(.white, badge.1)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.bouncy(duration: 0.4), value: badge?.0)
            .accessibilityElement()
            .accessibilityLabel("Update progress")
            .accessibilityValue(progress.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")
    }
}

/// The CHANGELOG.md section for a version: `### ` headings and `- ` bullets with inline Markdown.
private struct ReleaseNotes: View {
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(text.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                    if line.hasPrefix("#") {
                        let name = line.drop { "# ".contains($0) }
                        Label(String(name), systemImage: symbol(String(name))).font(.headline).padding(.top, 6)
                    } else if line.hasPrefix("- ") {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(.tertiary); inline(line.dropFirst(2)) }
                    } else {
                        inline(line)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollEdgeEffectStyle(.soft, for: .all)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 16))
        .clipShape(.rect(cornerRadius: 16))
    }

    private func inline(_ s: Substring) -> some View {
        Text((try? AttributedString(markdown: String(s))) ?? AttributedString(String(s)))
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func symbol(_ heading: String) -> String {
        switch heading { case "Added": "sparkles"; case "Fixed": "wrench.and.screwdriver"; case "Security": "lock.shield"; default: "arrow.triangle.2.circlepath" }
    }
}
