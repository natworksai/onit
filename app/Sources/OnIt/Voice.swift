import AVFoundation
import FluidAudio

/// Parakeet, turning speech into text on this Mac. It is fetched once, then works offline.
actor Speech {
    static let shared = Speech()
    static let size = "about 630 MB"
    private static let version = AsrModelVersion.ultra
    private var loading: Task<AsrManager, Error>?

    nonisolated static var isDownloaded: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: version), version: version)
    }

    @discardableResult
    func load(progress: (@Sendable (Double) -> Void)? = nil) async throws -> AsrManager {
        let task = loading ?? Task<AsrManager, Error> {
            let models = try await AsrModels.downloadAndLoad(version: Speech.version) { progress?($0.fractionCompleted) }
            let manager = AsrManager()
            try await manager.loadModels(models)
            // The first run is slow, so it is spent on silence rather than on the person's first words.
            var state = TdtDecoderState.make()
            _ = try? await manager.transcribe([Float](repeating: 0, count: 16_000), decoderState: &state)
            return manager
        }
        loading = task
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            // The next try starts over instead of repeating this failure.
            loading = nil
            throw error
        }
    }

    /// `samples` are 16 kHz mono.
    func text(_ samples: [Float]) async throws -> String {
        // Loading is shared, so one listener giving up must not cancel it for the next.
        let manager = try await Task { try await self.load() }.value
        var samples = samples
        if samples.count < 16_000 { samples += [Float](repeating: 0, count: 16_000 - samples.count) }
        var state = TdtDecoderState.make()
        return try await manager.transcribe(samples, decoderState: &state).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Something that keeps growing while a person talks.
protocol Sound: AnyObject {
    /// Everything not yet dealt with, 16 kHz mono.
    func samples() -> [Float]
    /// Drops the first `count` samples.
    func forget(_ count: Int)
}

final class Microphone: Sound {
    enum Problem: Error { case noDevice }

    /// Takes what this Mac itself plays, such as a video, out of what the microphone hears.
    let cancelsEcho: Bool
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var heard: [Float] = []

    init(cancelsEcho: Bool = true) { self.cancelsEcho = cancelsEcho }

    static var allowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    /// macOS asks the person only once; after a no, only System Settings can change it.
    static func ask() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func start() throws {
        let input = engine.inputNode
        if cancelsEcho {
            try input.setVoiceProcessingEnabled(true)
            // Made for calls, it would otherwise turn the video down a lot for as long as voice stays on.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0,
              let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: from, to: to) else { throw Problem.noDevice }
        // With echo taken out, a Mac's microphone can come as many channels. The first is the finished one.
        if from.channelCount > 1 { converter.channelMap = [0] }
        Times.log(["microphone": ["cancels_echo": cancelsEcho, "channels": Int(from.channelCount), "rate": Int(from.sampleRate)]])
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] buffer, _ in
            let room = AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / from.sampleRate) + 64
            guard let self, let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: room) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : buffer
            }
            guard let channel = out.floatChannelData else { return }
            self.lock.withLock { self.heard += UnsafeBufferPointer(start: channel[0], count: Int(out.frameLength)) }
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    func samples() -> [Float] { lock.withLock { heard } }
    func forget(_ count: Int) { lock.withLock { heard.removeFirst(min(count, heard.count)) } }
}

/// Tells talking from the sound of the room, 50 ms at a time.
struct Loudness {
    static let window = 800
    private(set) var level: Float = 0
    /// Where the last talking ended, in samples. Nil until someone talks.
    private(set) var lastTalk: Int?
    /// How loud it is here when nobody talks.
    private(set) var room: Float?
    private var read = 0

    init(room: Float? = nil) { self.room = room }

    mutating func hear(_ samples: [Float]) {
        while read + Loudness.window <= samples.count {
            let part = samples[read..<read + Loudness.window]
            level = (part.reduce(0) { $0 + $1 * $1 } / Float(Loudness.window)).squareRoot()
            read += Loudness.window
            // The room's level drops at once to any quieter moment and creeps up slowly through talking.
            let before = room ?? level
            room = min(level, before * 1.01, 0.02)
            if level > max(0.006, room! * 3) { lastTalk = read }
        }
    }
}

/// Follows a sound until the person stops talking, showing the words as they come.
@MainActor
final class Listener {
    enum Problem: Error { case noSound }

    var onText: (String) -> Void = { _ in }
    var onLevel: (Float) -> Void = { _ in }
    /// While the shortcut is held, silence doesn't end it; letting go does.
    var held = false
    /// Waits for someone to talk, however long that takes.
    var patient = false
    /// Carried over from one request to the next, so the first word isn't taken for the sound of the room.
    var room: Float?
    /// How many samples this request has used up.
    private(set) var taken = 0
    private(set) var text = ""
    /// One of the readings along the way was "stop listening". Later ones can turn it into other words.
    private var heardOff = false
    var said: Said {
        heardOff && text.split(separator: " ").count <= 4 ? .voiceOff : Said(text)
    }
    private var covered = 0
    private var busy = false
    private var failure: Error?
    private var changed = Date()
    private var began = Date()
    private var firstWords: TimeInterval?

    /// The words, or nothing if nobody spoke.
    func listen(to sound: Sound) async throws -> String {
        began = Date()
        let startedHeld = held
        var loudness = Loudness(room: room)
        var (grown, count) = (Date(), 0)
        defer { room = loudness.room }
        while true {
            try await Task.sleep(for: .milliseconds(50))
            if let failure { throw failure }
            let samples = sound.samples()
            let waited = Date().timeIntervalSince(began)
            if samples.count > count { (grown, count) = (Date(), samples.count) }
            // Nothing new arrives when a microphone is unplugged, and even silence is something.
            if Date().timeIntervalSince(grown) > 3 { throw Problem.noSound }
            loudness.hear(samples)
            onLevel(loudness.level)

            guard let lastTalk = loudness.lastTalk else {
                if patient, !startedHeld {
                    // Old silence is dropped. The last half second stays, as a word may have begun in it.
                    guard samples.count > 80_000 else { continue }
                    taken = samples.count - 8_000
                    return ""
                }
                if startedHeld ? !held : waited > 8 { return "" }
                continue
            }
            let quiet = Double(samples.count - lastTalk) / 16_000
            // Unchanged words end it too, because a noisy room is never quiet.
            let settled = !text.isEmpty && Date().timeIntervalSince(changed) > 2.5
            if waited > 60 || (startedHeld ? !held : quiet > 0.9 || settled) {
                // The last reading is good enough if it already took in everything that was said.
                while busy { try await Task.sleep(for: .milliseconds(10)) }
                if let failure { throw failure }
                if covered < lastTalk + 1_600 { try await read(samples) }
                taken = max(covered, samples.count)
                if !text.isEmpty || startedHeld || waited > 8 {
                    let whole = Date().timeIntervalSince(began)
                    Times.log(["voice": ["talk_ended_ms": Int(Double(lastTalk) / 16), "first_words_ms": Int((firstWords ?? whole) * 1000),
                                         "text_ready_ms": Int(whole * 1000)]])
                    return text
                }
                // That was a cough or a door, so keep listening.
            } else if !busy, samples.count - covered > 5_600 {
                busy = true
                Task {
                    do { try await read(samples) } catch { failure = error }
                    busy = false
                }
            }
        }
    }

    private func read(_ samples: [Float]) async throws {
        let new = try await Speech.shared.text(samples)
        covered = samples.count
        if firstWords == nil, !new.isEmpty { firstWords = Date().timeIntervalSince(began) }
        if new != text {
            text = new
            if Said(new) == .voiceOff { heardOff = true }
            changed = Date()
            onText(new)
        }
    }
}

/// What a few words mean by themselves while voice stays on. They need no model, so they work at once.
enum Said: Equatable {
    case nothing, voiceOff, stop, carryOn, no, request

    init(_ words: String) {
        let plain = words.lowercased().filter { $0.isLetter || $0 == " " }.trimmingCharacters(in: .whitespaces)
        switch plain {
        // Also what speech recognition makes of a cough or a chair.
        case "", "um", "uh", "hm", "hmm", "mm", "mmhmm", "ah", "oh", "yeah", "okay", "ok", "thanks", "thank you", "bye": self = .nothing
        case "stop listening", "stop listening please", "please stop listening", "stop listening now", "voice off", "turn voice off",
             "turn the voice off", "turn off the voice", "turn off voice", "turn off the microphone", "turn off the mic", "go to sleep": self = .voiceOff
        case "stop", "stop it", "stop that", "stop stop", "cancel", "cancel that", "onit stop", "wait stop": self = .stop
        case "continue", "carry on", "go on", "resume", "keep going": self = .carryOn
        case "no", "dont", "do not", "no dont", "dont do it", "dont do that", "nope": self = .no
        default: self = .request
        }
    }
}

/// Keeps how long things took on this Mac, beside onit-core's own times, to find what is slow. Never any words.
enum Times {
    static func log(_ times: [String: Any]) {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OnIt")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard var line = try? JSONSerialization.data(withJSONObject: times) else { return }
        line.append(10)
        let file = folder.appendingPathComponent("times.log")
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: file)
        }
    }
}

/// Plays a recording at normal speed, silently, to test everything but the microphone: `OnIt --hear file.wav`.
final class Recording: Sound {
    private let all: [Float]
    private let began = Date()
    private var forgotten = 0
    var length: Double { Double(all.count) / 16_000 }

    init(_ url: URL) throws { all = try AudioConverter().resampleAudioFile(url) }

    func samples() -> [Float] {
        let now = Int(Date().timeIntervalSince(began) * 16_000)
        return Array((all.prefix(now) + [Float](repeating: 0, count: max(0, now - all.count))).dropFirst(forgotten))
    }

    func forget(_ count: Int) { forgotten += count }

    @MainActor static func test(_ path: String) async {
        do {
            let start = Date()
            try await Speech.shared.load()
            print(String(format: "ready after %.1f s", Date().timeIntervalSince(start)))
            let sound = try Recording(URL(fileURLWithPath: path))
            var room: Float?
            // Goes on until the recording has been over for a while, as voice does when it stays on.
            while Date().timeIntervalSince(sound.began) < sound.length + 3 {
                let listener = Listener()
                (listener.patient, listener.room) = (true, room)
                listener.onText = { print(String(format: "%.2f s  %@", Date().timeIntervalSince(sound.began), $0)) }
                let text = try await listener.listen(to: sound)
                sound.forget(listener.taken)
                room = listener.room
                guard !text.isEmpty else { continue }
                print(String(format: "%.2f s  final, %.2f s after the recording ended, taken as %@: %@",
                             Date().timeIntervalSince(sound.began), Date().timeIntervalSince(sound.began) - sound.length,
                             "\(listener.said)", text))
            }
        } catch { print("failed: \(error)") }
    }
}
