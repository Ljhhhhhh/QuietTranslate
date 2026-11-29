import AVFoundation
import NaturalLanguage
import Combine

@MainActor
final class SpeechPlayer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Target { case source, translation }
    @Published private(set) var target: Target?
    @Published private(set) var error: String?
    private static weak var active: SpeechPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    var voicePreference: () -> String? = { nil }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static func language(for text: String, fallback: String = "en-US") -> String {
        NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? fallback
    }

    private static func normalizedLanguage(_ language: String) -> String {
        switch language {
        case "en": "en-US"
        case "zh", "zh-Hans": "zh-CN"
        case "zh-Hant": "zh-TW"
        default: language
        }
    }

    static func bestVoice(for language: String, prefersRegion: Bool = false) -> AVSpeechSynthesisVoice? {
        let normalized = normalizedLanguage(language)
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            matches($0.language, normalized, region: false)
        }
        return voices.sorted {
            let firstExact = matches($0.language, normalized, region: true)
            let secondExact = matches($1.language, normalized, region: true)
            if prefersRegion, firstExact != secondExact { return firstExact }
            if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
            if firstExact != secondExact { return firstExact }
            return $0.identifier < $1.identifier
        }.first ?? AVSpeechSynthesisVoice(language: normalized)
    }

    private static func matches(_ voiceLanguage: String, _ language: String, region: Bool) -> Bool {
        if region { return voiceLanguage.caseInsensitiveCompare(language) == .orderedSame }
        return voiceLanguage.split(separator: "-").first == language.split(separator: "-").first
    }

    func toggle(text: String, target: Target, language: String? = nil) {
        let wasPlaying = self.target == target
        stop()
        guard !wasPlaying else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Self.active?.stop()
        let resolved = Self.normalizedLanguage(language ?? Self.language(for: text))
        let preferred = voicePreference().flatMap(AVSpeechSynthesisVoice.init(identifier:))
        let matchingPreference = preferred.flatMap {
            Self.matches($0.language, resolved, region: language == "en-US") ? $0 : nil
        }
        guard let voice = matchingPreference ?? Self.bestVoice(for: resolved, prefersRegion: language == "en-US") else {
            error = "没有可用的朗读语音（\(resolved)）。请在系统设置的辅助功能中下载对应语言的语音。"
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        self.utterance = utterance
        self.target = target
        Self.active = self
        synthesizer.speak(utterance)
    }

    func stop() {
        utterance = nil
        target = nil
        error = nil
        synthesizer.stopSpeaking(at: .immediate)
        if Self.active === self { Self.active = nil }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            // 旧朗读的迟到回调不能清除新朗读的状态。
            if self.utterance === utterance { self.stop() }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if self.utterance === utterance { self.stop() }
        }
    }
}
