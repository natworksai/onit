import AppKit
import SwiftUI

/// What the bar shows, and what its buttons do.
@MainActor
final class Session: ObservableObject {
    enum Phase: Equatable { case idle, typing, fetching, ready, listening, working, asking, paused, stopped, done, answer, failed }
    /// What would put a failure right, when it isn't simply trying again.
    enum Fix { case key, microphone }

    @Published private(set) var phase = Phase.idle
    @Published var draft = ""
    @Published private(set) var text = ""
    @Published private(set) var question: Core.Event?
    @Published private(set) var fix: Fix?
    @Published private(set) var level: Float = 0
    @Published private(set) var held = false
    /// Voice stays on between requests until the person turns it off.
    @Published private(set) var voiceOn = false
    /// Words being said while the bar shows something else.
    @Published private(set) var hearing = ""
    /// The pointer is over the bar.
    var hovering = false

    var openSettings: () -> Void = {}
    var openSetup: () -> Void = {}
    private var core: Core?
    private var request = ""
    private let watcher = Watcher()
    private let speaker = Speaker()
    /// Only a request that was spoken is answered aloud.
    private var spoken = false
    private var voice: Task<Void, Never>?
    private var listener: Listener?
    private var pressed: Date?
    /// Said during a task and not yet taken in by it.
    private var waiting: [String] = []
    /// Requests of the last ten minutes and how they ended, so that "it" and "that" mean something.
    private var before: [(asked: String, ended: String, at: Date)] = []
    private var retry: () -> Void = {}

    init() {
        watcher.onEscape = { [weak self] in self?.stop() }
        watcher.onMouse = { [weak self] in self?.pause() }
    }

    /// Tap the shortcut to type, hold it to talk. While voice is on, a tap turns it off, and holding
    /// takes in only what is said meanwhile, which helps in a noisy room.
    func shortcut(down: Bool) {
        if down {
            guard voiceOn || [.idle, .typing, .ready, .stopped, .done, .answer, .failed].contains(phase) else { return }
            let now = Date()
            pressed = now
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.pressed == now else { return }
                    self.pressed = nil
                    self.talk(held: true)
                }
            }
        } else if pressed != nil {
            pressed = nil
            if voiceOn { return voiceOff() }
            phase = phase == .typing ? .idle : .typing
        } else {
            held = false
            listener?.held = false
        }
    }

    func type() {
        stopVoice()
        phase = .typing
    }

    func close() {
        speaker.stop()
        stopVoice()
        phase = .idle
    }

    func talk(held: Bool = false) {
        speaker.stop()
        let last = voice
        stopVoice()
        self.held = held
        voice = Task {
            // Two microphones at once would get in each other's way.
            await last?.value
            guard !Task.isCancelled else { return }
            if !Microphone.allowed {
                let allowed = await Microphone.ask()
                guard !Task.isCancelled else { return }
                guard allowed else {
                    return fail("OnIt can\u{2019}t hear you", fix: .microphone)
                }
                // The shortcut was let go while macOS was asking, so this isn't the moment to listen.
                if held, !self.held, Speech.isDownloaded { return voiceReady() }
            }
            if Speech.isDownloaded { await listen() } else { await fetch() }
        }
    }

    /// Turns the microphone off and leaves a running task alone.
    func voiceOff() {
        speaker.stop()
        stopVoice()
        if [.listening, .fetching].contains(phase) { phase = .idle }
    }

    private func stopVoice() {
        voice?.cancel()
        voice = nil
        listener = nil
        voiceOn = false
        hearing = ""
        if [.listening, .fetching].contains(phase) { watcher.stop() }
    }

    private func fetch() async {
        text = "Getting voice ready"
        phase = .fetching
        do {
            try await Speech.shared.load { part in
                Task { @MainActor [weak self] in
                    guard let self, self.phase == .fetching else { return }
                    self.text = "Getting voice ready, \(Int(part * 100))%"
                }
            }
            guard !Task.isCancelled else { return }
            voiceReady()
        } catch {
            guard !Task.isCancelled else { return }
            NSLog("OnIt voice download: %@", error.localizedDescription)
            fail("Couldn\u{2019}t get voice ready") { [weak self] in self?.talk() }
        }
    }

    private func voiceReady() {
        text = "Voice is ready"
        phase = .ready
    }

    private func listen() async {
        let stays = UserDefaults.standard.object(forKey: "keepListening") as? Bool ?? true
        var microphone = Microphone()
        defer { microphone.stop() }
        var room: Float?
        var again = true
        do {
            do { try microphone.start() } catch {
                // Not every microphone and speaker can work with echo taken out.
                microphone.stop()
                microphone = Microphone(cancelsEcho: false)
                try microphone.start()
            }
            level = 0
            // Held during a task, it adds to that task.
            if ![.working, .asking, .paused].contains(phase) {
                text = ""
                phase = .listening
            }
            voiceOn = stays
            // Escape is taken from other apps only for a moment, not for as long as voice stays on.
            if !stays { watcher.start(mouse: false) }
            var ended = Date()
            while true {
                // Sound from while OnIt was held up, such as by a question from macOS, belongs to no request.
                if Date().timeIntervalSince(ended) > 1 { microphone.forget(.max) }
                let listener = Listener()
                (listener.held, listener.patient, listener.room) = (held, stays, room)
                listener.onText = { [weak self] words in
                    guard let self, !self.speaker.isEcho(words, sofar: true) else { return }
                    // Nobody should have to talk over a reply.
                    self.speaker.stop()
                    self.show(words: words)
                    // A task under way hears them out before it gives up or asks again.
                    if !words.isEmpty { self.core?.say("talking") }
                }
                listener.onLevel = { [weak self] in self?.level = $0 }
                self.listener = listener
                let wish: String
                do {
                    wish = try await listener.listen(to: microphone)
                    again = true
                } catch Listener.Problem.noSound where again && stays {
                    // Headphones that come or go change the microphone. A fresh, plain one follows the change.
                    again = false
                    microphone.stop()
                    microphone = Microphone(cancelsEcho: false)
                    try microphone.start()
                    ended = Date()
                    continue
                }
                guard !Task.isCancelled else { return }
                microphone.forget(listener.taken)
                ended = Date()
                room = listener.room
                if held { held = false }
                if stays {
                    show(words: "")
                    if !wish.isEmpty, !speaker.isEcho(wish) { take(wish, listener.said) }
                    core?.say("silent")
                    // Those words may have turned voice off.
                    guard !Task.isCancelled else { return }
                    continue
                }
                stopVoice()
                if wish.isEmpty {
                    fail("I didn\u{2019}t hear anything") { [weak self] in self?.talk() }
                } else {
                    start(wish, asking: wish, spoken: true)
                }
                return
            }
        } catch {
            guard !Task.isCancelled else { return }
            stopVoice()
            // A task that is under way goes on without voice.
            guard ![.working, .asking, .paused].contains(phase) else { return }
            NSLog("OnIt listening: %@", error.localizedDescription)
            fail("No sound from your microphone") { [weak self] in self?.talk() }
        }
    }

    private func show(words: String) {
        // New words take the place of how the last request ended.
        if !words.isEmpty, voiceOn, [.idle, .stopped, .done, .answer, .failed].contains(phase) { phase = .listening }
        if phase == .listening { text = words } else { hearing = words }
    }

    /// Does what was said while voice stays on: a new request, or a word about the task under way.
    private func take(_ wish: String, _ said: Said) {
        let busy = [.working, .asking, .paused].contains(phase)
        switch said {
        case .nothing: break
        case .voiceOff: voiceOff()
        case .stop: if busy { stop() }
        case .carryOn where phase == .paused || (halted && !busy): resume()
        case .no where phase == .asking: answer(false)
        // Saying yes to sending, deleting or paying takes a click, because anyone near the Mac can be heard.
        case _ where busy:
            let words = wish.split(whereSeparator: \.isNewline).joined(separator: " ")
            waiting.append(words)
            core?.say("say " + words)
            if phase == .paused { resume() }
        case .no: break
        case .request, .carryOn: start(wish, asking: wish, spoken: true)
        }
    }

    private func fail(_ text: String, fix: Fix? = nil, retry: @escaping () -> Void = {}) {
        (self.text, self.fix, self.retry) = (text, fix, retry)
        phase = .failed
    }

    func tryAgain() { retry() }

    func submit() {
        let wish = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wish.isEmpty else { return }
        draft = ""
        start(wish, asking: wish)
    }

    /// Goes on after a pause, or starts a stopped request again without repeating what was already done.
    func resume() {
        if phase == .paused {
            core?.say("resume")
            phase = .working
            watcher.start()
        } else {
            start(request, asking: request + "\n\n(This was stopped partway. Look at what is already done and do only the rest.)")
        }
    }

    func answer(_ yes: Bool) {
        speaker.stop()
        core?.say(yes ? "yes" : "no")
        question = nil
        phase = .working
        watcher.start()
    }

    func stop() {
        speaker.stop()
        if [.listening, .fetching].contains(phase) { return close() }
        guard [.working, .asking, .paused].contains(phase) else { return }
        core?.stop()
        end(.stopped, "Stopped")
    }

    private func pause() {
        guard phase == .working, UserDefaults.standard.object(forKey: "pauseOnMouse") as? Bool ?? true else { return }
        core?.say("pause")
        watcher.mouse(false)
        phase = .paused
    }

    private func start(_ request: String, asking words: String, spoken: Bool = false) {
        self.request = request
        self.spoken = spoken || voiceOn
        speaker.stop()
        let provider = Provider(rawValue: UserDefaults.standard.string(forKey: "provider") ?? "") ?? .openai
        fix = nil
        halted = false
        retry = { [weak self] in self?.resume() }
        waiting = []
        before.removeAll { Date().timeIntervalSince($0.at) > 600 }
        text = "On it"
        phase = .working
        do {
            // The handler belongs to one run, so a late line from a stopped run can't touch the next.
            let run = UUID()
            self.run = run
            core = try Core(request: words, provider: provider, key: Keychain.key(for: provider),
                            before: before.map { [$0.asked, $0.ended] }, listening: voiceOn) { [weak self] event in
                MainActor.assumeIsolated {
                    if self?.run == run { self?.hear(event) }
                }
            }
        } catch {
            return end(.failed, "Something went wrong")
        }
        watcher.start()
    }
    private var run = UUID()
    /// The last request was stopped partway, so "carry on" means that one.
    private var halted = false

    private func hear(_ event: Core.Event?) {
        guard let event else {
            return end(.failed, "Something went wrong")
        }
        switch event.name {
        case "working":
            text = event.text
            // The program is about to press Escape itself, which must not read as the person's.
            if event.detail.lowercased().contains("pressing esc") { watcher.ignoreEscape(for: 0.4) }
        case "asking":
            watcher.mouse(false)
            question = event
            if spoken { speaker.say(event.text) }
            phase = .asking
        case "heard":
            waiting.removeFirst(min(event.count, waiting.count))
            // New words take a question back.
            if phase == .asking {
                question = nil
                phase = .working
                watcher.start()
            }
        // The model can tell a misheard "stop listening" too.
        case "quiet": voiceOff()
        case "ignored":
            end(voiceOn ? .listening : .idle, "")
        case "done":
            // A few words fit beside the tick. Anything longer is something to read.
            end(event.answer || event.text.count > 40 ? .answer : .done, event.text)
        case "failed":
            fix = event.text.contains(" key") ? .key : nil
            end(.failed, event.text)
        case "stopped":
            end(.stopped, "Stopped")
        default: break
        }
    }

    private func end(_ phase: Phase, _ text: String) {
        if [.done, .answer, .failed, .stopped].contains(phase) {
            let ended = phase == .stopped ? "stopped partway" : phase == .failed ? "failed: \(text)" : text
            before = before.suffix(4) + [(request, ended, Date())]
            if spoken, phase != .stopped { speaker.say(text) }
        }
        run = UUID()
        watcher.stop()
        core = nil
        question = nil
        halted = phase == .stopped
        self.text = Session.line(text)
        self.phase = phase
        // Something said just as the task ended is the next request. Without a working key it would only fail again.
        let next = waiting.joined(separator: " ")
        waiting = []
        if !next.isEmpty, phase != .stopped, fix == nil { return start(next, asking: next) }
        switch phase {
        case .done: fade(after: 3)
        case .stopped: fade(after: 6)
        case .answer: fade(after: 3 + Double(text.count) / 14)
        default: break
        }
    }

    /// A single sentence reads better in the bar without its full stop.
    private static func line(_ text: String) -> String {
        text.hasSuffix(".") && !text.dropLast().contains(where: { ".!?".contains($0) }) ? String(text.dropLast()) : text
    }

    /// Clears how a request ended after a moment, or once the pointer has left the bar.
    private func fade(after seconds: Double) {
        let ended = run
        Task { [weak self] in
            repeat { try? await Task.sleep(for: .seconds(seconds)) } while self?.hovering == true
            guard let self, self.run == ended, [.done, .answer, .stopped].contains(self.phase) else { return }
            self.text = ""
            self.phase = self.voiceOn ? .listening : .idle
        }
    }

    /// Puts an example in the bar, for pictures of it.
    func example(_ phase: Phase, _ text: String = "", hearing: String = "", level: Float = 0, fix: Fix? = nil, question: Core.Event? = nil) {
        (self.phase, self.text, self.hearing, self.level) = (phase, text, hearing, level)
        (self.fix, self.question) = (fix, question)
    }
}
