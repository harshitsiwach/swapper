import AVFoundation
import Speech
import SwiftUI

// The audio tap runs off the main actor. Serialize the last buffer with endAudio
// and discard callbacks that arrive after the microphone has been stopped.
private final class SpeechInput: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    init(_ request: SFSpeechAudioBufferRecognitionRequest) { self.request = request }

    func append(_ pcm: AVAudioPCMBuffer) {
        lock.withLock { request?.append(pcm) }
    }

    func end() {
        lock.withLock {
            request?.endAudio()
            request = nil
        }
    }
}

@MainActor
private final class LocalSpeech: ObservableObject {
    enum Phase { case idle, authorizing, listening, finishing }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var transcript = ""
    @Published private(set) var error: String?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audio = AVAudioEngine()
    private var inputStream: SpeechInput?
    private var task: SFSpeechRecognitionTask?
    private var timeout: Task<Void, Never>?
    private var sessionActive = false
    private var installed = false
    private var current: UUID?

    var supported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return recognizer?.supportsOnDeviceRecognition == true
        #endif
    }

    func start() async {
        guard supported, let recognizer, phase == .idle else { return }
        let id = UUID()
        current = id
        phase = .authorizing
        transcript = ""
        error = nil
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard id == current else { return }
        guard permission == .authorized, await AVAudioApplication.requestRecordPermission() else {
            if id == current { cancel("Enable speech and microphone access in Settings, or type instead.") }
            return
        }
        guard id == current else { return }
        guard UIApplication.shared.applicationState == .active, recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else {
            cancel("Local speech isn't ready. Try again or use the keyboard.")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            sessionActive = true
            let input = audio.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                cancel("No microphone available. You can still type.")
                return
            }
            let buffer = SFSpeechAudioBufferRecognitionRequest()
            buffer.requiresOnDeviceRecognition = true
            buffer.shouldReportPartialResults = true
            buffer.contextualStrings = ["USDC", "USDT", "BTC", "SOL", "ETH", "Base", "Solana", "Arbitrum"]
            let stream = SpeechInput(buffer)
            inputStream = stream
            task = recognizer.recognitionTask(with: buffer) { [weak self] result, failure in
                let words = result?.bestTranscription.formattedString
                let final = result?.isFinal == true
                Task { @MainActor in
                    guard let self, self.current == id else { return }
                    if let words { self.transcript = words }
                    if final && !self.transcript.isEmpty { self.reset() }
                    else if final || failure != nil { self.cancel("Couldn't transcribe locally. Try again or type instead.") }
                }
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable pcm, _ in stream.append(pcm) }
            installed = true
            audio.prepare()
            try audio.start()
            phase = .listening
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(25)) } catch { return }
                guard self?.current == id else { return }
                self?.cancel("Listening timed out. Try a shorter request.")
            }
        } catch {
            cancel("Couldn't start the microphone. You can still type.")
        }
    }

    func finish() {
        guard phase == .listening else { return }
        phase = .finishing
        stopAudio()
    }

    func cancel(_ message: String? = nil) {
        reset()
        transcript = ""
        error = message
    }

    private func stopAudio() {
        if installed {
            audio.stop()
            audio.inputNode.removeTap(onBus: 0)
            installed = false
        }
        inputStream?.end()
        inputStream = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
    }

    private func reset() {
        current = nil
        timeout?.cancel()
        timeout = nil
        stopAudio()
        task?.cancel()
        task = nil
        phase = .idle
    }
}

struct SwappyVoice: View {
    let replacing: Bool
    let use: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduced
    @StateObject private var speech = LocalSpeech()
    @State private var pulse = false

    private var title: String {
        switch speech.phase {
        case .idle: speech.transcript.isEmpty ? "Voice input" : "Check my notes"
        case .authorizing: "Checking access"
        case .listening: "Listening..."
        case .finishing: "Finishing..."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                HStack(spacing: 14) {
                    Image(speech.phase == .idle ? "SwappyHello" : "SwappyThink")
                        .resizable().scaledToFit().frame(width: 94).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.display(26)).accessibilityAddTraits(.isHeader)
                        Text("English · On device").font(.subheadline.bold()).foregroundStyle(Palette.muted)
                    }
                }
                if speech.supported {
                    if speech.phase == .listening {
                        HStack(spacing: 7) {
                            ForEach(0..<11) { i in
                                Capsule().frame(width: 6, height: pulse == i.isMultiple(of: 2) ? 29 : 9)
                            }
                        }.frame(maxWidth: .infinity, minHeight: 32).accessibilityHidden(true)
                            .onAppear {
                                guard !reduced else { return }
                                withAnimation(.easeInOut(duration: 0.6).repeatForever()) { pulse = true }
                            }.onDisappear { pulse = false }
                    }
                    Text("Say a question or swap. Check the amount, token symbols and networks before submitting. Never dictate wallet secrets.")
                    if !speech.transcript.isEmpty {
                        Text(speech.transcript).privacySensitive().padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .brutalCard(fill: Palette.surface, shadow: 3)
                    }
                    if let error = speech.error { Text(error).foregroundStyle(Palette.danger) }
                    if speech.phase == .idle {
                        if !speech.transcript.isEmpty {
                            ActionButton(title: replacing ? "Replace request" : "Use transcript") {
                                use(speech.transcript)
                                dismiss()
                            }
                        }
                        ActionButton(title: speech.transcript.isEmpty ? "Start listening" : "Record again", symbol: "mic.fill") {
                            Task { await speech.start() }
                        }
                    } else if speech.phase == .listening {
                        ActionButton(title: "Stop listening", symbol: "stop.fill", action: speech.finish)
                    }
                } else {
                    Text("On-device speech isn't available here. Use the keyboard instead. No cloud transcription is used.")
                }
                Button(speech.supported ? "Cancel" : "Back to typing") { speech.cancel(); dismiss() }
                    .font(.display(17)).frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("voice-close")
            }.padding(22).padding(.top, 8)
        }
        .presentationBackground(Palette.cream).presentationDetents([.height(speech.supported ? 490 : 275), .large])
        .presentationDragIndicator(.visible).foregroundStyle(Palette.ink).tint(Palette.ink)
        .onChange(of: scene) { _, phase in
            if phase == .background || (phase == .inactive && speech.phase != .authorizing) {
                speech.cancel("Listening stopped when you left the app.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { event in
            if speech.phase == .listening,
               event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                speech.cancel("Listening was interrupted. Start again when you're ready.")
            }
        }
        .onDisappear { speech.cancel() }
    }
}
