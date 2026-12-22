import AppKit
import AVFoundation
import Carbon.HIToolbox
import Speech
import SwiftUI

// MARK: - Global shortcut (Carbon hot key: works without any permission)

@MainActor
final class HotKey {
    static let shared = HotKey()
    var action: () -> Void = {}
    var release: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func register(_ s: Shortcut) {
        unregister()
        if handler == nil {
            var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                         EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                let released = event.map { GetEventKind($0) == UInt32(kEventHotKeyReleased) } ?? false
                DispatchQueue.main.async { MainActor.assumeIsolated { released ? HotKey.shared.release() : HotKey.shared.action() } }
                return noErr
            }, 2, &specs, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x474C4944), id: 1) // 'GLID'
        RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() { if let ref { UnregisterEventHotKey(ref) }; ref = nil }

    /// Carbon modifier mask from AppKit flags.
    static func carbon(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    static func display(_ e: NSEvent) -> String {
        let f = e.modifierFlags
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option) { s += "⌥" }
        if f.contains(.shift) { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        let names: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫",
                                    kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        return s + (names[Int(e.keyCode)] ?? (e.charactersIgnoringModifiers ?? "").uppercased())
    }
}

// MARK: - User takeover and Esc-twice (global event monitor)

@MainActor
final class InputWatch {
    static let shared = InputWatch()
    private var monitor: Any?
    private var lastEsc = Date.distantPast

    func start() {
        guard monitor == nil, AXIsProcessTrusted() else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]) { e in
            // Events Glide synthesizes carry our own process ID: those are not the user.
            if let cg = e.cgEvent, cg.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return }
            MainActor.assumeIsolated { InputWatch.shared.handle(e) }
        }
    }

    private func handle(_ e: NSEvent) {
        let esc = e.type == .keyDown && Int(e.keyCode) == kVK_Escape
        if esc { Speaker.shared.stop() }
        if esc && !AppModel.shared.annotations.isEmpty { withAnimation(.easeOut(duration: 0.2)) { AppModel.shared.annotations.removeAll() } }
        guard AppModel.shared.isRunning else { return }
        if esc {
            if Date().timeIntervalSince(lastEsc) < 1 { lastEsc = .distantPast; AppModel.shared.stop() } else { lastEsc = Date() }
            return
        }
        Core.shared.call("user_input")
    }
}

// MARK: - Voice (Apple speech recognition, on device when available)

@MainActor
final class Voice {
    static let shared = Voice()
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: DispatchWorkItem?
    private var grace: DispatchWorkItem?
    private var transcript = ""
    /// Push-to-talk: listen until the key is released, not until a pause.
    private var holding = false
    /// Set while permissions are being checked, so a release during that wait still stops.
    private var starting = false
    private var stopRequested = false
    /// Waiting for the recognizer's final result after the audio ended.
    private var finalizing = false
    /// Ignores callbacks from a recognition task that has already been delivered or cancelled.
    private var generation = 0

    func toggle() {
        if AppModel.shared.listening { finish(send: true) } else { Task { await start() } }
    }

    func start(holding: Bool = false) async {
        let model = AppModel.shared
        guard !model.listening, !starting, !finalizing else { return }
        starting = true; stopRequested = false
        defer { starting = false }
        self.holding = holding
        Speaker.shared.stop()

        guard await Permissions.requestMicrophone() else {
            return fail("Glide can’t use the microphone. Turn on Glide in System Settings → Privacy & Security → Microphone.")
        }
        guard await Permissions.requestSpeech() else {
            return fail("Glide can’t use speech recognition. Turn on Glide in System Settings → Privacy & Security → Speech Recognition.")
        }
        if stopRequested { return } // key released while we waited for permission

        let locale = model.settings.voiceLocale.isEmpty ? Locale.current : Locale(identifier: model.settings.voiceLocale)
        guard let recognizer = SFSpeechRecognizer(locale: locale) else {
            return fail("Speech recognition doesn’t support \(locale.identifier). Pick another language in Settings → General → Advanced.")
        }
        guard recognizer.isAvailable else {
            return fail("Speech recognition isn’t available right now. Check that Dictation is on in System Settings → Keyboard, and that you’re online if this language has no on-device model.")
        }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            return fail("No microphone found. Check the input device in System Settings → Sound.")
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        // On device when the model is installed; otherwise Apple's server, instead of failing silently.
        req.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request = req
        transcript = ""
        model.draft = ""

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.meter(req))
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return fail("Microphone unavailable: \(error.localizedDescription)")
        }
        model.listening = true
        generation += 1
        let gen = generation

        task = recognizer.recognitionTask(with: req) { result, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard gen == self.generation, AppModel.shared.listening || self.finalizing else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        AppModel.shared.draft = self.transcript
                        if result.isFinal { self.deliver() } else { self.armSilence() }
                    } else if let error {
                        // "No speech detected" ends a silent clip: not worth an error.
                        let quiet = (error as NSError).code == 1110
                        if self.transcript.isEmpty && !quiet { self.report("Speech recognition failed: \(error.localizedDescription)") }
                        self.deliver()
                    }
                }
            }
        }
        armSilence(seconds: 6) // nothing said at all
        if stopRequested { finish(send: true) }
    }

    /// Feeds the recognizer and the HUD waveform (RMS level). Runs on the audio thread, so it must
    /// not be MainActor-isolated: an isolated tap block traps there.
    nonisolated private static func meter(_ req: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buf, _ in
            req.append(buf)
            guard let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
            let rms = sqrt(sum / Float(buf.frameLength))
            DispatchQueue.main.async { AppModel.shared.voiceLevel = rms }
        }
    }

    /// Stop listening after a pause in speech (tap mode only).
    private func armSilence(seconds: Double = 1.3) {
        silence?.cancel()
        if holding { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.finish(send: true) } }
        silence = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// End the audio and let the recognizer finalize. The transcript is sent when the final
    /// result arrives, or after 300 ms with the latest partial result.
    func finish(send: Bool) {
        if starting { stopRequested = true; return }
        guard AppModel.shared.listening else { return }
        holding = false
        silence?.cancel()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio() // no cancel(): that would throw away the final result
        AppModel.shared.listening = false
        AppModel.shared.voiceLevel = 0
        guard send else { return reset() }
        finalizing = true
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.deliver() } }
        grace = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    /// Send the transcript once, then release the recognizer.
    private func deliver() {
        if AppModel.shared.listening && !finalizing {
            // Final result or error while still recording (tap mode): stop first.
            finish(send: true)
            return
        }
        guard finalizing else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        reset()
        if text.isEmpty { report("Didn’t catch that. Hold ⌃Space while you speak, then release.") }
        else { AppModel.shared.submit(text) }
    }

    private func reset() {
        generation += 1
        grace?.cancel(); grace = nil
        finalizing = false
        task?.cancel() // the result is already taken
        request = nil; task = nil
    }

    private func fail(_ message: String) {
        stopRequested = false
        report(message)
    }

    private func report(_ message: String) {
        let model = AppModel.shared
        if !PanelController.shared.isShown { PanelController.shared.show() }
        withAnimation(.smooth) { model.feed.append(FeedItem(from: "error", text: message)) }
    }
}

// MARK: - Push-to-talk on the global shortcut

/// Tap the shortcut to show or hide Glide. Hold it to talk; release to send.
@MainActor
final class PushToTalk {
    static let shared = PushToTalk()
    private var hold: DispatchWorkItem?
    private var talking = false
    private var wasShown = false

    func pressed() {
        guard hold == nil, !talking else { return }
        wasShown = PanelController.shared.isShown
        if !wasShown { PanelController.shared.show() }
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hold = nil
                self.talking = true
                Task { await Voice.shared.start(holding: true) }
            }
        }
        hold = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    func released() {
        if let h = hold { // a tap
            h.cancel(); hold = nil
            if wasShown { PanelController.shared.hide() }
            return
        }
        guard talking else { return }
        talking = false
        Voice.shared.finish(send: true) // the recognizer gets up to 300 ms to finalize
    }
}

// MARK: - Speech output (system voices, on device)

@MainActor
final class Speaker {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()

    /// Best installed voice for the language: Premium, then Enhanced, then default.
    private func voice() -> AVSpeechSynthesisVoice? {
        if let v = AVSpeechSynthesisVoice(identifier: AppModel.shared.settings.voice) { return v }
        let id = AppModel.shared.settings.voiceLocale
        let lang = id.isEmpty ? Locale.current.identifier(.bcp47) : id
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == lang }
        return voices.first { $0.quality == .premium } ?? voices.first { $0.quality == .enhanced } ?? AVSpeechSynthesisVoice(language: lang) ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    /// Non-blocking: queues the line and returns at once.
    func speak(_ text: String) {
        guard AppModel.shared.settings.speak else { return }
        say(text)
    }

    /// Speaks even when replies are muted, for trying a voice in Settings.
    func preview(_ text: String = "Hi, I'm Glide. I can see your screen and help you get things done.") { stop(); say(text) }

    /// Voices for the language Glide listens in, best quality first.
    static func voices() -> [AVSpeechSynthesisVoice] {
        let id = AppModel.shared.settings.voiceLocale
        let lang = (id.isEmpty ? Locale.current.identifier(.bcp47) : id).prefix(2)
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(lang) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
    }

    private func say(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let u = AVSpeechUtterance(string: text)
        u.voice = voice()
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        synth.speak(u)
    }

    func stop() { if synth.isSpeaking { synth.stopSpeaking(at: .immediate) } }
}

// MARK: - Permissions

/// Live permission states, shared by setup and Settings so they always agree.
@MainActor @Observable
final class PermissionStatus {
    static let shared = PermissionStatus()
    private(set) var screen = Permissions.screen
    private(set) var accessibility = Permissions.accessibility
    private(set) var microphone = Permissions.microphone
    private(set) var speech = Permissions.speech
    var canWork: Bool { screen == .granted && accessibility == .granted }

    func refresh() {
        screen = Permissions.screen
        accessibility = Permissions.accessibility
        microphone = Permissions.microphone
        speech = Permissions.speech
        InputWatch.shared.start() // needs Accessibility: starts as soon as it is on
    }

    /// Run from a view's `.task`: checks every second while that view is on screen.
    func watch() async {
        while !Task.isCancelled {
            refresh()
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

enum Permissions {
    enum State { case granted, denied, unknown }

    static var screen: State { CGPreflightScreenCaptureAccess() || seesOtherWindows ? .granted : .denied }

    /// CGPreflightScreenCaptureAccess can keep its launch-time answer until a restart. macOS hides other apps'
    /// window titles without the permission, so seeing one means it is on now.
    private static var seesOtherWindows: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.contains { w in
            w[kCGWindowLayer] as? Int == 0 && w[kCGWindowOwnerPID] as? pid_t != getpid() && !(w[kCGWindowName] as? String ?? "").isEmpty
        }
    }
    static var accessibility: State { AXIsProcessTrusted() ? .granted : .denied }
    static var microphone: State {
        switch AVCaptureDevice.authorizationStatus(for: .audio) { case .authorized: .granted; case .notDetermined: .unknown; default: .denied }
    }
    static var speech: State {
        switch SFSpeechRecognizer.authorizationStatus() { case .authorized: .granted; case .notDetermined: .unknown; default: .denied }
    }

    /// macOS applies a new Screen Recording grant only to a fresh process.
    @MainActor static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            if error == nil { DispatchQueue.main.async { NSApp.terminate(nil) } }
        }
    }

    static func requestScreen() { CGRequestScreenCaptureAccess() }
    static func requestAccessibility() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    static func requestMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
    static func requestSpeech() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
