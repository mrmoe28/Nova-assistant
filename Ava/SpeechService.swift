import Foundation
import AVFoundation
import Speech

@Observable
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate, SFSpeechRecognizerDelegate {
    static let shared = SpeechService()
    
    // Text-to-Speech
    private let synthesizer = AVSpeechSynthesizer()
    
    // Speech-to-Text
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    
    // State
    var isSpeaking: Bool = false
    var isListening: Bool = false
    var transcribedText: String = ""
    var speechRecognitionAuthorized: Bool = false
    var microphoneAuthorized: Bool = false
    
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
        speechRecognizer?.delegate = self
        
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
        
        // Check authorization status
        checkSpeechRecognitionAuthorization()
        checkMicrophoneAuthorization()
    }
    
    // MARK: - Audio Session Configuration
    
    private func configureAudioSessionForPlayback() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Audio session playback error: \(error)")
        }
    }
    
    private func configureAudioSessionForRecording() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            print("Audio session recording error: \(error)")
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
    
    // MARK: - Speech Recognition (Speech-to-Text)
    
    /// Check and request speech recognition authorization
    func checkSpeechRecognitionAuthorization() {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                self?.speechRecognitionAuthorized = (status == .authorized)
            }
        }
    }
    
    /// Check and request microphone authorization
    func checkMicrophoneAuthorization() {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                microphoneAuthorized = true
            case .denied:
                microphoneAuthorized = false
            case .undetermined:
                Task {
                    let granted = await AVAudioApplication.requestRecordPermission()
                    await MainActor.run {
                        self.microphoneAuthorized = granted
                    }
                }
            @unknown default:
                microphoneAuthorized = false
            }
        } else {
            switch AVAudioSession.sharedInstance().recordPermission {
            case .granted:
                microphoneAuthorized = true
            case .denied:
                microphoneAuthorized = false
            case .undetermined:
                AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
                    Task { @MainActor in
                        self?.microphoneAuthorized = granted
                    }
                }
            @unknown default:
                microphoneAuthorized = false
            }
        }
    }
    
    /// Request all speech permissions
    func requestSpeechPermissions() async -> Bool {
        // Request speech recognition
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        
        // Request microphone (iOS 17+ uses new API)
        let micStatus: Bool
        if #available(iOS 17.0, *) {
            micStatus = await AVAudioApplication.requestRecordPermission()
        } else {
            micStatus = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
        
        await MainActor.run {
            self.speechRecognitionAuthorized = speechStatus
            self.microphoneAuthorized = micStatus
        }
        
        return speechStatus && micStatus
    }
    
    /// Check if speech recognition is available
    var canStartListening: Bool {
        return speechRecognitionAuthorized && microphoneAuthorized && (speechRecognizer?.isAvailable ?? false)
    }
    
    /// Start listening for speech input
    func startListening() throws {
        // Stop any current recognition task
        if recognitionTask != nil {
            recognitionTask?.cancel()
            recognitionTask = nil
        }
        
        // Stop speaking if currently speaking
        if isSpeaking {
            stop()
        }
        
        // Configure audio session for recording
        configureAudioSessionForRecording()
        
        // Create recognition request
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        
        guard let recognitionRequest = recognitionRequest else {
            throw SpeechError.recognitionRequestFailed
        }
        
        recognitionRequest.shouldReportPartialResults = true
        recognitionRequest.addsPunctuation = true
        
        // Get audio input node
        let inputNode = audioEngine.inputNode
        
        // Create recognition task
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            
            var isFinal = false
            
            if let result = result {
                Task { @MainActor in
                    self.transcribedText = result.bestTranscription.formattedString
                }
                isFinal = result.isFinal
            }
            
            if error != nil || isFinal {
                Task { @MainActor in
                    self.stopListeningInternal()
                }
            }
        }
        
        // Configure audio tap
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }
        
        // Start audio engine
        audioEngine.prepare()
        try audioEngine.start()
        
        isListening = true
        transcribedText = ""
    }
    
    /// Stop listening and return the transcribed text
    func stopListening() -> String {
        let finalText = transcribedText
        stopListeningInternal()
        return finalText
    }
    
    /// Internal method to stop listening
    private func stopListeningInternal() {
        // Stop audio engine
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        
        // End recognition request
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        
        // Cancel recognition task
        recognitionTask?.cancel()
        recognitionTask = nil
        
        isListening = false
        
        // Reset audio session for playback
        configureAudioSessionForPlayback()
    }
    
    /// Toggle listening state
    func toggleListening() throws -> Bool {
        if isListening {
            _ = stopListening()
            return false
        } else {
            try startListening()
            return true
        }
    }
    
    // MARK: - SFSpeechRecognizerDelegate
    
    nonisolated func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {
        Task { @MainActor in
            if !available {
                self.stopListeningInternal()
            }
        }
    }
}

// MARK: - Speech Errors

enum SpeechError: LocalizedError {
    case recognitionRequestFailed
    case audioEngineStartFailed
    case notAuthorized
    case recognizerUnavailable
    
    var errorDescription: String? {
        switch self {
        case .recognitionRequestFailed:
            return "Failed to create speech recognition request"
        case .audioEngineStartFailed:
            return "Failed to start audio engine"
        case .notAuthorized:
            return "Speech recognition or microphone not authorized"
        case .recognizerUnavailable:
            return "Speech recognizer is not available"
        }
    }
}

