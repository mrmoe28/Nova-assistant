import Foundation
import AVFoundation

@Observable
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechService()
    
    private let synthesizer = AVSpeechSynthesizer()
    
    var isSpeaking: Bool = false
    var audioEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(audioEnabled, forKey: "audioEnabled")
        }
    }
    var selectedVoiceIdentifier: String = "" {
        didSet {
            UserDefaults.standard.set(selectedVoiceIdentifier, forKey: "selectedVoiceIdentifier")
        }
    }
    var speechRate: Float = 0.5 {
        didSet {
            UserDefaults.standard.set(speechRate, forKey: "speechRate")
        }
    }
    
    private override init() {
        super.init()
        synthesizer.delegate = self
        
        // Load saved preferences
        audioEnabled = UserDefaults.standard.bool(forKey: "audioEnabled")
        speechRate = UserDefaults.standard.float(forKey: "speechRate")
        if speechRate == 0 { speechRate = 0.5 }
        
        if let savedVoice = UserDefaults.standard.string(forKey: "selectedVoiceIdentifier"), !savedVoice.isEmpty {
            selectedVoiceIdentifier = savedVoice
        } else {
            // Default to a nice Siri voice
            selectedVoiceIdentifier = getDefaultVoice()?.identifier ?? ""
        }
        
        // Configure audio session for playback
        configureAudioSession()
    }
    
    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers])
        } catch {
            print("Audio session error: \(error)")
        }
    }
    
    /// Get all available voices, grouped by language
    func getAvailableVoices() -> [String: [AVSpeechSynthesisVoice]] {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        var grouped: [String: [AVSpeechSynthesisVoice]] = [:]
        
        for voice in voices {
            let language = voice.language
            if grouped[language] == nil {
                grouped[language] = []
            }
            grouped[language]?.append(voice)
        }
        
        return grouped
    }
    
    /// Get English voices only
    func getEnglishVoices() -> [AVSpeechSynthesisVoice] {
        return AVSpeechSynthesisVoice.speechVoices().filter { voice in
            voice.language.starts(with: "en")
        }.sorted { v1, v2 in
            // Premium voices first
            if v1.quality != v2.quality {
                return v1.quality.rawValue > v2.quality.rawValue
            }
            return v1.name < v2.name
        }
    }
    
    /// Get default voice (prefer premium Siri voice)
    func getDefaultVoice() -> AVSpeechSynthesisVoice? {
        let englishVoices = getEnglishVoices()
        
        // Try to find premium Samantha or other premium voice
        if let premium = englishVoices.first(where: { $0.quality == .premium }) {
            return premium
        }
        
        // Try enhanced quality
        if let enhanced = englishVoices.first(where: { $0.quality == .enhanced }) {
            return enhanced
        }
        
        // Fallback to any English voice
        return englishVoices.first
    }
    
    /// Get currently selected voice
    var selectedVoice: AVSpeechSynthesisVoice? {
        if selectedVoiceIdentifier.isEmpty {
            return getDefaultVoice()
        }
        return AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier)
    }
    
    enum SpeechPriority {
        case normal
        case high // For alarms and important reminders
    }
    
    /// Speak text
    func speak(_ text: String, priority: SpeechPriority = .normal) {
        // High priority always speaks, normal respects audioEnabled
        guard priority == .high || audioEnabled else { return }
        guard !text.isEmpty else { return }
        
        // Stop any current speech
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        
        // Clean text for speech
        let cleanedText = cleanTextForSpeech(text)
        
        let utterance = AVSpeechUtterance(string: cleanedText)
        utterance.voice = selectedVoice
        utterance.rate = priority == .high ? 0.5 : speechRate // Slower for important messages
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        
        // Add slight pause between sentences
        utterance.postUtteranceDelay = 0.1
        
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Audio session activation error: \(error)")
        }
        
        synthesizer.speak(utterance)
    }
    
    /// Speak an alert/reminder (always speaks regardless of audioEnabled)
    func speakAlert(_ text: String) {
        speak(text, priority: .high)
    }
    
    /// Stop speaking
    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }
    
    /// Clean text for better speech output
    private func cleanTextForSpeech(_ text: String) -> String {
        var cleaned = text
        
        // Remove markdown formatting
        cleaned = cleaned.replacingOccurrences(of: "**", with: "")
        cleaned = cleaned.replacingOccurrences(of: "__", with: "")
        cleaned = cleaned.replacingOccurrences(of: "*", with: "")
        cleaned = cleaned.replacingOccurrences(of: "_", with: "")
        cleaned = cleaned.replacingOccurrences(of: "`", with: "")
        cleaned = cleaned.replacingOccurrences(of: "#", with: "")
        
        // Remove URLs
        cleaned = cleaned.replacingOccurrences(
            of: "https?://[^\\s]+",
            with: "link",
            options: .regularExpression
        )
        
        // Remove bullet points
        cleaned = cleaned.replacingOccurrences(of: "• ", with: "")
        cleaned = cleaned.replacingOccurrences(of: "- ", with: "")
        
        // Clean up extra whitespace
        cleaned = cleaned.replacingOccurrences(
            of: "\\s+",
            with: " ",
            options: .regularExpression
        )
        
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    // MARK: - AVSpeechSynthesizerDelegate
    
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = true
        }
    }
    
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }
    
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }
}

