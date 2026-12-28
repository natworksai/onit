import AVFoundation
import FluidAudio

/// The voices OnIt can speak with. They are Kokoro's, made on this Mac, so talking costs nothing and works offline.
enum VoiceName: String, CaseIterable, Identifiable {
    case heart = "af_heart", bella = "af_bella", emma = "bf_emma", michael = "am_michael", puck = "am_puck"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .heart: "Heart"
        case .bella: "Bella"
        case .emma: "Emma"
        case .michael: "Michael"
        case .puck: "Puck"
        }
    }
    static var chosen: VoiceName { VoiceName(rawValue: UserDefaults.standard.string(forKey: "voice") ?? "") ?? .bella }
}

/// Kokoro, turning text into speech. It is fetched once, about 150 MB.
actor Kokoro {
    static let shared = Kokoro()
    private var loading: Task<KokoroAneManager, Error>?

    /// Its fast form needs macOS 15. On macOS 26.4 and 26.5 a fault in macOS itself can make it crash the app.
    static var works: Bool {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return system.majorVersion >= 15 && !(system.majorVersion == 26 && (4...5).contains(system.minorVersion))
    }

    @discardableResult
    func load() async throws -> KokoroAneManager {
        guard #available(macOS 15, *) else { throw CancellationError() }
        let task = loading ?? Task<KokoroAneManager, Error>(executorPreference: DeepThreads.shared) {
            // Without the parts for the graphics chip it is a third of the size and still far quicker than talking.
            let manager = KokoroAneManager(defaultVoice: VoiceName.chosen.rawValue, computeUnits: .aneTailCpu, version: .v3, foldedGenerator: false)
            try await manager.initialize(prewarm: .stages)
            return manager
        }
        loading = task
        do { return try await task.value } catch {
            // The next reply tries again.
            loading = nil
            throw error
        }
    }

    /// A finished sound file. Another voice is fetched the first time it speaks.
    func wav(_ text: String, voice: VoiceName) async throws -> Data {
        let manager = try await load()
        guard #available(macOS 15, *) else { throw CancellationError() }
        return try await withTaskExecutorPreference(DeepThreads.shared) { try await manager.synthesize(text: text, voice: voice.rawValue) }
    }
}

/// Threads with room for Kokoro. Apple's library for running it on the processor needs more than the 544 KB
/// of stack that Swift's own threads have, and crashes the app without it.
@available(macOS 15, *)
final class DeepThreads: TaskExecutor, @unchecked Sendable {
    static let shared = DeepThreads()
    private let waiting = NSCondition()
    private var jobs: [UnownedJob] = []

    private init() {
        for number in 1...4 {
            let thread = Thread { [unowned self] in
                while true {
                    let job = self.next()
                    autoreleasepool { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
                }
            }
            thread.name = "OnIt voice \(number)"
            thread.stackSize = 8 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        waiting.withLock { jobs.append(job) }
        waiting.signal()
    }

    private func next() -> UnownedJob {
        waiting.withLock {
            while jobs.isEmpty { waiting.wait() }
            return jobs.removeFirst()
        }
    }
}
