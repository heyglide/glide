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
    private var transcript = ""
    /// Push-to-talk: listen until the key is released, not until a pause.
    private var holding = false

    func toggle() {
        if AppModel.shared.listening { finish(send: true) } else { Task { await start() } }
    }

    func start(holding: Bool = false) async {
        let model = AppModel.shared
        guard !model.listening else { return }
        self.holding = holding
        Speaker.shared.stop()
        guard await Permissions.requestMicrophone(), await Permissions.requestSpeech() else {
            model.feed.append(FeedItem(from: "error", text: "Glide needs Microphone and Speech Recognition access. Turn them on in Settings → Permissions."))
            return
        }
        let locale = model.settings.voiceLocale.isEmpty ? Locale.current : Locale(identifier: model.settings.voiceLocale)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            model.feed.append(FeedItem(from: "error", text: "Speech recognition isn’t available for \(locale.identifier)."))
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        transcript = ""
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in
            req.append(buf)
            guard let ch = buf.floatChannelData?[0] else { return }
            var sum: Float = 0
            for i in 0..<Int(buf.frameLength) { sum += ch[i] * ch[i] }
            let rms = sqrt(sum / Float(max(1, buf.frameLength)))
            DispatchQueue.main.async { AppModel.shared.voiceLevel = rms }
        }
        engine.prepare()
        do { try engine.start() } catch { model.feed.append(FeedItem(from: "error", text: "Microphone unavailable: \(error.localizedDescription)")); return }
        model.listening = true
        task = recognizer.recognitionTask(with: req) { result, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                        AppModel.shared.draft = self.transcript
                        self.armSilence()
                        if result.isFinal && !self.holding { self.finish(send: true) }
                    } else if error != nil, AppModel.shared.listening { self.finish(send: !self.transcript.isEmpty) }
                }
            }
        }
        armSilence(seconds: 6) // nothing said at all
    }

    /// Stop listening after a pause in speech.
    private func armSilence(seconds: Double = 1.3) {
        silence?.cancel()
        if holding { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.finish(send: true) } }
        silence = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    func finish(send: Bool) {
        guard AppModel.shared.listening else { return }
        holding = false
        silence?.cancel()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil; task = nil
        AppModel.shared.listening = false
        AppModel.shared.voiceLevel = 0
        let text = transcript.trimmingCharacters(in: .whitespaces)
        if send && !text.isEmpty { AppModel.shared.submit(text) }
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
        // Give the recognizer a moment to finalize the last word.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { MainActor.assumeIsolated { Voice.shared.finish(send: true) } }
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

enum Permissions {
    enum State { case granted, denied, unknown }

    static var screen: State { CGPreflightScreenCaptureAccess() ? .granted : .denied }
    static var accessibility: State { AXIsProcessTrusted() ? .granted : .denied }
    static var microphone: State {
        switch AVCaptureDevice.authorizationStatus(for: .audio) { case .authorized: .granted; case .notDetermined: .unknown; default: .denied }
    }
    static var speech: State {
        switch SFSpeechRecognizer.authorizationStatus() { case .authorized: .granted; case .notDetermined: .unknown; default: .denied }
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
