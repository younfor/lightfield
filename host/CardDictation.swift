import AppKit
import AVFoundation
import Speech

// Only a manual start can prompt for permissions. No audio leaves this Mac.
final class CardDictation {
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var pending: DispatchWorkItem?
    private var generation = 0
    private var draft = ""
    private var lastSound: TimeInterval = 0
    #if CARD_CHAT_CHECKS
    var testAuthorized = true
    #endif
    private(set) var active = false
    var onText: (String) -> Void = { _ in }
    var onPartial: (String) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }

    var onReady: () -> Void = {}

    var authorized: Bool {
        #if CARD_CHAT_CHECKS
        return testAuthorized
        #else
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              session["kCGSSessionOnConsoleKey"] as? Bool != false else { return false }
        return SFSpeechRecognizer.authorizationStatus() == .authorized &&
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        #endif
    }

    func start(automatic: Bool = false) {
        guard !active else { return }
        guard !automatic || authorized else { return }
        active = true
        #if CARD_CHAT_CHECKS
        if testAuthorized { onReady() } else { fail("未授权麦克风") }
        #else
        if automatic { listen(); return }
        let token = generation
        onPartial("正在准备本机听写…")
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                guard status == .authorized else { return self.fail("未授权语音识别，可继续打字") }
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                    DispatchQueue.main.async {
                        guard let self, self.generation == token else { return }
                        guard granted else { return self.fail("未授权麦克风，可继续打字") }
                        self.listen()
                    }
                }
            }
        }
        #endif
    }

    private func listen() {
        guard active else { return }
        #if CARD_CHAT_CHECKS
        return
        #else
        let token = generation
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            return fail("本机中文听写不可用，可继续打字")
        }
        self.recognizer = recognizer
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return fail("没有可用麦克风") }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            // A recognition result may stall mid-sentence while speech continues.
            // Pass only an activity timestamp to the UI, never raw audio.
            guard let channel = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            var energy: Float = 0
            for i in stride(from: 0, to: count, by: 8) { energy += channel[i] * channel[i] }
            if energy > Float(count) / 8 * 0.000225 {
                let now = ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.async { [weak self] in
                    if self?.generation == token { self?.lastSound = now }
                }
            }
        }
        tapInstalled = true
        do { try engine.start() } catch { return fail("麦克风无法启动，可继续打字") }
        onReady()
        onPartial("")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                if let result {
                    self.receive(result.bestTranscription.formattedString, final: result.isFinal)
                }
                if error != nil && self.generation == token {
                    self.fail("听写已停止，点麦克风重试")
                }
            }
        }
        #endif
    }

    // Keep a single pending utterance. Closing or replacing the card invalidates
    // permission callbacks, late transcriptions, and the pending send together.
    func receive(_ text: String, final: Bool) {
        guard active else { return }
        pending?.cancel()
        draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
        onPartial(draft)
        let token = generation
        let send = DispatchWorkItem { [weak self] in
            guard let self, self.active, self.generation == token else { return }
            if !final, ProcessInfo.processInfo.systemUptime - self.lastSound < 0.9 {
                self.receive(self.draft, final: false)
                return
            }
            let value = self.draft
            self.reset()
            if !value.isEmpty { self.onText(value) }
            if self.active { self.listen() }
        }
        pending = send
        DispatchQueue.main.asyncAfter(deadline: .now() + (final ? 0.18 : 1.2), execute: send)
    }

    private func reset() {
        generation += 1
        pending?.cancel()
        pending = nil
        draft = ""
        lastSound = 0
        if tapInstalled {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        task?.cancel()
        task = nil
        recognizer = nil
    }

    func stop() {
        active = false
        reset()
    }

    private func fail(_ message: String) {
        stop()
        onError(message)
    }
}
