import SwiftUI
import AVFoundation

// MARK: - Server Preset Button
struct ServerPresetButton: View {
    let title: String
    let subtitle: String
    let url: String
    let isSelected: Bool
    let icon: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title2)
                Text(title)
                    .font(.caption.bold())
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isSelected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1))
            .foregroundColor(isSelected ? .accentColor : .primary)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }
}

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var showAddModel = false
    @Bindable var speechService = SpeechService.shared
    @State private var gmailService = GmailService.shared
    @State private var insightsService = InsightsService.shared
    @State private var proactiveService = ProactiveNotificationService.shared
    @State private var isSigningIn = false
    
    var body: some View {
        NavigationStack {
            Form {
                connectionSection
                serverSection
                modelSection
                guardianSection
                proactiveSection
                voiceSection
                voiceInputSection
                gmailSection
                apiKeySection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                Task {
                    await viewModel.checkConnection()
                }
            }
        }
    }
    
    private var connectionSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if viewModel.connectionStatus == .checking {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Circle()
                                .fill(statusColor)
                                .frame(width: 12, height: 12)
                        }
                        
                        Text(isConnected ? "Server Connected" : "Server Status")
                            .font(.headline)
                    }
                    
                    Text(viewModel.connectionStatus.displayText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                Spacer()
                
                Button("Refresh") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Task {
                        await viewModel.checkConnection()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.connectionStatus == .checking)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Connection Status")
        }
    }
    
    private var serverSection: some View {
        Section {
            // Quick server presets
            HStack(spacing: 12) {
                ServerPresetButton(
                    title: "Nova",
                    subtitle: "Fine-tuned",
                    url: "http://192.168.1.128:11435",
                    isSelected: viewModel.settings.serverURL.contains("11435"),
                    icon: "sparkles"
                ) {
                    viewModel.settings.serverURL = "http://192.168.1.128:11435"
                    Task { await viewModel.checkConnection() }
                }
                
                ServerPresetButton(
                    title: "Ollama",
                    subtitle: "Standard",
                    url: "http://192.168.1.128:11434",
                    isSelected: viewModel.settings.serverURL.contains("11434"),
                    icon: "server.rack"
                ) {
                    viewModel.settings.serverURL = "http://192.168.1.128:11434"
                    Task { await viewModel.checkConnection() }
                }
            }
            .padding(.vertical, 4)
            
            TextField("Server URL", text: $viewModel.settings.serverURL)
                .textContentType(.URL)
                .autocapitalization(.none)
                .keyboardType(.URL)
                .onChange(of: viewModel.settings.serverURL) { _, _ in
                    viewModel.connectionStatus = .unknown
                }
        } header: {
            Text("Server")
        } footer: {
            Text("Nova: Your fine-tuned model. Ollama: Other models like llama, mistral, etc.")
        }
    }
    
    private var modelSection: some View {
        Section {
            if viewModel.settings.availableModels.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundColor(.orange)
                    Text("No models found. Connect to server and tap Refresh.")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            } else {
                Picker("Model", selection: $viewModel.settings.selectedModelId) {
                    ForEach(viewModel.settings.availableModels) { model in
                        HStack {
                            Text(model.name)
                            if !model.description.isEmpty {
                                Text("(\(model.description))")
                                    .foregroundColor(.secondary)
                            }
                        }
                        .tag(model.id)
                    }
                }
                
                ForEach(viewModel.settings.availableModels) { model in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.name)
                                .font(.body)
                            Text(model.id)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        
                        Spacer()
                        
                        if !model.description.isEmpty {
                            Text(model.description)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        
                        if model.id == viewModel.settings.selectedModelId {
                            Image(systemName: "checkmark")
                                .foregroundColor(.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        viewModel.settings.selectedModelId = model.id
                    }
                }
            }
        } header: {
            Text("Model")
        } footer: {
            if !viewModel.settings.availableModels.isEmpty {
                Text("Models installed in Ollama. Tap to select.")
            }
        }
    }
    
    private var voiceSection: some View {
        Section {
            Toggle("Voice Responses", isOn: $speechService.audioEnabled)
            
            if speechService.audioEnabled {
                // Voice picker
                Picker("Voice", selection: $speechService.selectedVoiceIdentifier) {
                    ForEach(speechService.getEnglishVoices(), id: \.identifier) { voice in
                        HStack {
                            Text(voice.name)
                            if voice.quality == .premium {
                                Text("(Premium)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            } else if voice.quality == .enhanced {
                                Text("(Enhanced)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .tag(voice.identifier)
                    }
                }
                
                // Speech rate
                VStack(alignment: .leading) {
                    HStack {
                        Text("Speed")
                        Spacer()
                        Text(speedLabel)
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $speechService.speechRate, in: 0.3...0.7, step: 0.05)
                }
                
                // Test button
                Button {
                    speechService.speak("Hello! I'm Ava, your AI assistant. How can I help you today?")
                } label: {
                    HStack {
                        Image(systemName: "play.circle.fill")
                        Text("Test Voice")
                    }
                }
                .disabled(speechService.isSpeaking)
            }
        } header: {
            Text("Voice")
        } footer: {
            Text("Enable voice to have Ava speak responses. Premium voices sound more natural.")
        }
    }
    
    private var speedLabel: String {
        if speechService.speechRate < 0.4 {
            return "Slow"
        } else if speechService.speechRate > 0.6 {
            return "Fast"
        } else {
            return "Normal"
        }
    }
    
    private var voiceInputSection: some View {
        Section {
            // Microphone permission status
            HStack {
                Image(systemName: speechService.microphoneAuthorized ? "mic.fill" : "mic.slash.fill")
                    .foregroundColor(speechService.microphoneAuthorized ? .green : .red)
                VStack(alignment: .leading) {
                    Text("Microphone")
                        .font(.body)
                    Text(speechService.microphoneAuthorized ? "Authorized" : "Not Authorized")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if !speechService.microphoneAuthorized {
                    Button("Enable") {
                        openSettings()
                    }
                    .font(.caption)
                }
            }
            
            // Speech recognition permission status
            HStack {
                Image(systemName: speechService.speechRecognitionAuthorized ? "waveform" : "waveform.slash")
                    .foregroundColor(speechService.speechRecognitionAuthorized ? .green : .red)
                VStack(alignment: .leading) {
                    Text("Speech Recognition")
                        .font(.body)
                    Text(speechService.speechRecognitionAuthorized ? "Authorized" : "Not Authorized")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if !speechService.speechRecognitionAuthorized {
                    Button("Enable") {
                        openSettings()
                    }
                    .font(.caption)
                }
            }
            
            // Test voice input
            if speechService.canStartListening {
                Button {
                    testVoiceInput()
                } label: {
                    HStack {
                        Image(systemName: speechService.isListening ? "stop.circle.fill" : "mic.circle.fill")
                            .foregroundColor(speechService.isListening ? .red : .accentColor)
                        Text(speechService.isListening ? "Stop Listening" : "Test Voice Input")
                    }
                }
                
                if !speechService.transcribedText.isEmpty && !speechService.isListening {
                    HStack {
                        Text("Heard:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(speechService.transcribedText)
                            .font(.caption)
                            .foregroundColor(.primary)
                    }
                }
            }
        } header: {
            HStack {
                Image(systemName: "mic.fill")
                Text("Voice Input (Speech-to-Text)")
            }
        } footer: {
            Text("Tap the microphone button in the chat to speak your message instead of typing.")
        }
    }
    
    private func testVoiceInput() {
        if speechService.isListening {
            _ = speechService.stopListening()
        } else {
            try? speechService.startListening()
        }
    }
    
    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
    
    private var guardianSection: some View {
        Section {
            Toggle("Guardian Mode", isOn: $insightsService.guardianModeEnabled)
            
            if insightsService.guardianModeEnabled {
                let pendingCount = insightsService.getPendingInsights().count
                
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pending Observations")
                            .font(.subheadline)
                        Text("Ask 'what do you think?' to hear them")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Text("\(pendingCount)")
                        .font(.headline)
                        .foregroundColor(pendingCount > 0 ? .orange : .secondary)
                }
                
                if pendingCount > 0 {
                    Button("Clear All Observations") {
                        insightsService.acknowledgeAll()
                    }
                    .foregroundColor(.red)
                }
            }
        } header: {
            HStack {
                Image(systemName: "shield.fill")
                Text("Guardian Mode")
            }
        } footer: {
            Text("When enabled, Ava silently observes conversations for risks, red flags, and opportunities. Ask 'what do you think?' to get her honest feedback.")
        }
    }
    
    private var proactiveSection: some View {
        Section {
            Toggle("Proactive Notifications", isOn: $proactiveService.isEnabled)
            
            if proactiveService.isEnabled {
                // Meeting reminders
                HStack {
                    Text("Remind me before events")
                    Spacer()
                    Picker("", selection: $proactiveService.meetingReminderMinutes) {
                        Text("15 min").tag(15)
                        Text("30 min").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                    }
                    .pickerStyle(.menu)
                }
                
                // Travel alerts
                Toggle("Travel Time Alerts", isOn: $proactiveService.travelAlertEnabled)
                
                if proactiveService.travelAlertEnabled {
                    HStack {
                        Text("Buffer time")
                        Spacer()
                        Picker("", selection: $proactiveService.bufferMinutes) {
                            Text("5 min").tag(5)
                            Text("10 min").tag(10)
                            Text("15 min").tag(15)
                            Text("20 min").tag(20)
                        }
                        .pickerStyle(.menu)
                    }
                }
                
                // Status
                if let lastRefresh = proactiveService.lastRefresh {
                    HStack {
                        Text("Scheduled notifications")
                        Spacer()
                        Text("\(proactiveService.scheduledNotifications.count)")
                            .foregroundColor(.secondary)
                    }
                    
                    HStack {
                        Text("Last refresh")
                        Spacer()
                        Text(formatRefreshTime(lastRefresh))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                
                // Manual refresh
                Button {
                    Task {
                        await proactiveService.refreshEventNotifications()
                    }
                } label: {
                    HStack {
                        Image(systemName: "arrow.clockwise")
                        Text("Refresh Now")
                    }
                }
            }
        } header: {
            HStack {
                Image(systemName: "bell.badge.fill")
                Text("Proactive Notifications")
            }
        } footer: {
            Text("Get smart reminders about upcoming meetings and when to leave based on traffic and travel time.")
        }
    }
    
    private func formatRefreshTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
    
    private var gmailSection: some View {
        Section {
            if gmailService.isAuthenticated {
                HStack {
                    Image(systemName: "envelope.fill")
                        .foregroundColor(.blue)
                    VStack(alignment: .leading) {
                        Text("Connected")
                            .font(.headline)
                        Text(gmailService.userEmail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if gmailService.unreadCount > 0 {
                        Text("\(gmailService.unreadCount) unread")
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.red)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                }
                
                Button(role: .destructive) {
                    gmailService.signOut()
                } label: {
                    Text("Sign Out")
                }
            } else {
                Button {
                    isSigningIn = true
                    Task {
                        _ = await gmailService.signIn()
                        isSigningIn = false
                    }
                } label: {
                    HStack {
                        Image(systemName: "envelope.badge")
                        Text("Connect Gmail")
                        if isSigningIn {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isSigningIn)
            }
        } header: {
            Text("Gmail Integration")
        } footer: {
            Text("Connect Gmail to let Ava read and send emails for you.")
        }
    }
    
    private var apiKeySection: some View {
        Section {
            SecureField("API Key (optional)", text: $viewModel.settings.apiKey)
                .autocapitalization(.none)
        } header: {
            Text("Authentication")
        } footer: {
            Text("Usually not needed for local Ollama.")
        }
    }
    
    private var isConnected: Bool {
        if case .connected(_) = viewModel.connectionStatus {
            return true
        }
        return false
    }
    
    private var statusColor: Color {
        switch viewModel.connectionStatus {
        case .unknown:
            return .gray
        case .checking:
            return .yellow
        case .connected(_):
            return .green
        case .disconnected(_):
            return .red
        }
    }
}
