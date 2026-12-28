import AVFoundation
import NaturalLanguage

/// Says short replies aloud, in a voice that runs on the Mac.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    /// The Mac's own voice, for languages Kokoro doesn't have here and Macs it can't run on.
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var making: Task<Void, Never>?
    private var said = ""
    private var ended = Date.distantPast

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static var isOn: Bool { UserDefaults.standard.object(forKey: "speakReplies") as? Bool ?? true }
    private var isTalking: Bool { making != nil || player?.isPlaying == true || synthesizer.isSpeaking }

    func say(_ text: String, voice: VoiceName = .chosen, always: Bool = false) {
        stop()
        let short = Speaker.short(text)
        guard always || Speaker.isOn, !short.isEmpty else { return }
        said = Speaker.plain(short)
        let language = Speaker.language(of: short)
        guard language == "en", Kokoro.works else {
            let utterance = AVSpeechUtterance(string: short)
            utterance.voice = Speaker.voice(language)
            synthesizer.speak(utterance)
            return
        }
        let asked = Date()
        making = Task { [weak self] in
            let wav = try? await Kokoro.shared.wav(short, voice: voice)
            guard let self, !Task.isCancelled else { return }
            self.making = nil
            // While the voice is still being fetched a reply is only shown. Saying it a minute later would confuse.
            guard let wav, always || Date().timeIntervalSince(asked) < 5, let player = try? AVAudioPlayer(data: wav) else { return }
            player.delegate = self
            self.player = player
            player.play()
            Times.log(["speaking": ["ready_ms": Int(Date().timeIntervalSince(asked) * 1000)]])
        }
    }

    func stop() {
        guard isTalking else { return }
        making?.cancel()
        making = nil
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
        ended = Date()
    }

    /// Whether these words are the reply itself, heard back through the microphone. `sofar`: more words may follow.
    func isEcho(_ heard: String, sofar: Bool = false) -> Bool {
        guard isTalking || Date().timeIntervalSince(ended) < 2.5 else { return false }
        return Speaker.isEcho(Speaker.plain(heard), of: said, sofar: sofar)
    }

    nonisolated static func isEcho(_ heard: String, of said: String, sofar: Bool = false) -> Bool {
        guard !heard.isEmpty else { return false }
        if heard == said { return true }
        // Missing a real "stop" is worse than obeying one of its own.
        if [.stop, .voiceOff, .no, .carryOn].contains(Said(heard)) { return false }
        let (words, own) = (heard.split(separator: " "), Set(said.split(separator: " ")))
        // People answer a question with a few of its own words: "send it".
        if words.count <= 3, !sofar { return false }
        if " \(said) ".contains(" \(heard) ") { return true }
        // Speech heard back can differ in a word or two.
        return words.count >= 4 && Double(words.filter(own.contains).count) >= 0.8 * Double(words.count)
    }

    nonisolated static func plain(_ text: String) -> String {
        text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.split(separator: " ").map { String($0) }.joined(separator: " ")
    }

    /// The first sentences, up to about ten seconds of talking. The bar shows the rest.
    private static func short(_ text: String) -> String {
        guard text.count > 180 else { return text }
        let start = String(text.prefix(180))
        if let stop = start.lastIndex(where: { ".!?".contains($0) }) { return String(start[...stop]) }
        return start.lastIndex(of: " ").map { String(start[..<$0]) } ?? start
    }

    private static func language(of text: String) -> String {
        // A few words can look like any language, so only a sure guess counts.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let guess = recognizer.languageHypotheses(withMaximum: 1).first
        return guess.map { $0.value > 0.85 ? $0.key.rawValue : "en" } ?? "en"
    }

    private static func voice(_ language: String) -> AVSpeechSynthesisVoice? {
        let own = AVSpeechSynthesisVoice.currentLanguageCode()
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) }
        // The better voices are ones the person has downloaded in System Settings.
        let better = voices.filter { $0.quality != .default }
        return better.first { $0.language == own } ?? better.first
            ?? AVSpeechSynthesisVoice(language: own.hasPrefix(language) ? own : language == "en" ? "en-US" : voices.first?.language ?? "en-US")
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.ended = Date() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully: Bool) {
        Task { @MainActor in self.ended = Date() }
    }
}
