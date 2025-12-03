import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ChatView: View {
    @State private var viewModel = ChatViewModel()
    
    var body: some View {
        ChatContentView(viewModel: viewModel)
    }
}

struct ChatContentView: View {
    @Bindable var viewModel: ChatViewModel

    var body: some View {
        NavigationStack {
                    ZStack {
                // Main chat view
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            if viewModel.messages.isEmpty {
                                emptyStateView
                            } else {
                                LazyVStack(alignment: .leading, spacing: 12) {
                                    ForEach(viewModel.messages) { message in
                                        messageBubble(message)
                                            .id(message.id)
                                    }
                                    
                                    if viewModel.isSearching {
                                        searchingIndicator
                                    }
                                }
                                .padding()
                            }
                        }
                        .onChange(of: viewModel.messages.count) { _, _ in
                            scrollToBottom(proxy: proxy)
                        }
                        .onChange(of: viewModel.messages.last?.content) { _, _ in
                            scrollToBottom(proxy: proxy)
                        }
                    }

                    Divider()

                    inputArea
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                        .background(Color(.systemBackground))
                }
                
                // Sidebar overlay
                if viewModel.showSidebar {
                    sidebarOverlay
                }
            }
            .navigationTitle("Ava")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        // Hamburger menu
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                viewModel.showSidebar.toggle()
                            }
                        } label: {
                            Image(systemName: "line.3.horizontal")
                        }
                        
                        // Audio toggle
                        Button {
                            viewModel.speechService.audioEnabled.toggle()
                        } label: {
                            Image(systemName: viewModel.speechService.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                .foregroundColor(viewModel.speechService.audioEnabled ? .accentColor : .secondary)
                        }
                    }
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if viewModel.speechService.isSpeaking {
                            Button {
                                viewModel.stopSpeaking()
                            } label: {
                                Image(systemName: "stop.circle.fill")
                                    .foregroundColor(.red)
                            }
                        }
                        
                        // New chat button
                        Button {
                            viewModel.newChat()
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        
                        Button {
                            viewModel.showSettings = true
                        } label: {
                            Image(systemName: "gear")
                        }
                    }
                }
            }
            .sheet(isPresented: $viewModel.showSettings) {
                SettingsView()
            }
            .fileImporter(
                isPresented: $viewModel.showDocumentPicker,
                allowedContentTypes: [.pdf, .plainText, .rtf, .text],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        Task {
                            await viewModel.loadDocument(from: url)
                        }
                    }
                case .failure(let error):
                    print("Document picker error: \(error)")
                }
            }
        }
    }
    
    // MARK: - Sidebar
    
    private var sidebarOverlay: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                // Sidebar content
                VStack(alignment: .leading, spacing: 0) {
                    // Header
                    HStack {
                        Text("Chat History")
                            .font(.headline)
                        Spacer()
                        Button {
                            withAnimation {
                                viewModel.showSidebar = false
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground))
                    
                    // New chat button
                    Button {
                        viewModel.newChat()
                    } label: {
                        HStack {
                            Image(systemName: "plus.circle.fill")
                            Text("New Chat")
                            Spacer()
                        }
                        .padding()
                        .background(Color.accentColor.opacity(0.1))
                    }
                    
                    Divider()
                    
                    // Chat list
                    if viewModel.chatHistoryService.savedChats.isEmpty {
                        VStack {
                            Spacer()
                            Text("No chat history")
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(viewModel.chatHistoryService.savedChats) { chat in
                                    chatHistoryRow(chat)
                                }
                            }
                        }
                    }
                    
                    Divider()
                    
                    // Clear history button
                    if !viewModel.chatHistoryService.savedChats.isEmpty {
                        Button(role: .destructive) {
                            viewModel.chatHistoryService.clearAllHistory()
                        } label: {
                            HStack {
                                Image(systemName: "trash")
                                Text("Clear History")
                            }
                            .padding()
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(width: min(geometry.size.width * 0.8, 300))
                .background(Color(.systemBackground))
                
                // Tap outside to close
                Color.black.opacity(0.3)
                    .onTapGesture {
                        withAnimation {
                            viewModel.showSidebar = false
                        }
                    }
            }
        }
        .transition(.move(edge: .leading))
    }
    
    private func chatHistoryRow(_ chat: SavedChat) -> some View {
        Button {
            viewModel.loadChat(chat)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(chat.title)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .foregroundColor(.primary)
                    
                    Text(chat.preview)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                    
                    Text(formatDate(chat.updatedAt))
                        .font(.caption2)
                        .foregroundColor(.gray)
                }
                
                Spacer()
                
                if chat.id == viewModel.currentChatId {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 8, height: 8)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(chat.id == viewModel.currentChatId ? Color.accentColor.opacity(0.1) : Color.clear)
        }
        .contextMenu {
            Button(role: .destructive) {
                viewModel.deleteChat(chat)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
    
    private func scrollToBottom(proxy: ScrollViewProxy) {
        if let lastId = viewModel.messages.last?.id {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(lastId, anchor: .bottom)
            }
        }
    }
    
    private var emptyStateView: some View {
        VStack(spacing: 24) {
            Spacer()
            
            // Ava Logo
            ZStack {
                // Outer glow
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.cyan.opacity(0.3), Color.clear],
                            center: .center,
                            startRadius: 40,
                            endRadius: 80
                        )
                    )
                    .frame(width: 160, height: 160)
                
                // Main circle with gradient
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.cyan, Color.blue, Color.purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 100, height: 100)
                    .shadow(color: .cyan.opacity(0.5), radius: 20, x: 0, y: 10)
                
                // Inner design - stylized "A"
                Text("A")
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, .white.opacity(0.8)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
            
            // Name and tagline
            VStack(spacing: 8) {
                Text("Ava")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.primary, Color.primary.opacity(0.7)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                
                Text("Your AI Assistant")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            
            // Quick action hints
            VStack(spacing: 12) {
                suggestionChip("What's on my calendar today?")
                suggestionChip("Search the web for...")
                suggestionChip("Send a message to...")
            }
            .padding(.top, 20)
            
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
    
    private func suggestionChip(_ text: String) -> some View {
        Button {
            viewModel.inputText = text
        } label: {
            Text(text)
                .font(.subheadline)
                .foregroundColor(.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    Capsule()
                        .fill(Color(.secondarySystemBackground))
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.gray.opacity(0.2), lineWidth: 1)
                        )
                )
        }
    }
    
    private var searchingIndicator: some View {
        HStack {
            ProgressView()
                .scaleEffect(0.8)
            Text("Searching the web...")
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.vertical, 8)
    }
    
    private var inputArea: some View {
        VStack(spacing: 8) {
            // Voice input indicator
            if viewModel.isListening {
                voiceInputIndicator
            }
            
            // Voice input error
            if let error = viewModel.voiceInputError {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
                    .padding(.horizontal)
            }
            
            // Attachment previews
            if viewModel.selectedImageData != nil || viewModel.selectedDocument != nil || viewModel.isProcessingFile {
                attachmentPreview
            }
            
            // Input bar
            HStack(spacing: 8) {
                // Menu for attachments
                Menu {
                    Button {
                        // PhotosPicker is handled separately
                    } label: {
                        Label("Photo Library", systemImage: "photo")
                    }
                    
                    Button {
                        viewModel.showDocumentPicker = true
                    } label: {
                        Label("Document", systemImage: "doc")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundColor(.accentColor)
                }
                .overlay {
                    PhotosPicker(selection: $viewModel.selectedPhotoItem, matching: .images) {
                        Color.clear
                    }
                    .onChange(of: viewModel.selectedPhotoItem) { _, _ in
                        Task {
                            await viewModel.loadImage()
                        }
                    }
                }
                
                TextField("Message or 'search: query'", text: $viewModel.inputText, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        viewModel.send()
                    }
                
                // Microphone button
                Button {
                    viewModel.toggleVoiceInput()
                } label: {
                    Image(systemName: viewModel.isListening ? "mic.fill" : "mic")
                        .font(.title3)
                        .foregroundColor(viewModel.isListening ? .red : .accentColor)
                        .symbolEffect(.pulse, isActive: viewModel.isListening)
                }
                .disabled(viewModel.isSending)

                if viewModel.isSending {
                    ProgressView()
                } else {
                    Button {
                        if viewModel.isListening {
                            viewModel.stopVoiceInputAndSend()
                        } else {
                            viewModel.send()
                        }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.title3)
                    }
                    .disabled(!canSend && !viewModel.isListening)
                }
            }
        }
    }
    
    private var voiceInputIndicator: some View {
        HStack(spacing: 12) {
            // Animated waveform
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.red)
                        .frame(width: 3, height: CGFloat.random(in: 8...20))
                        .animation(
                            .easeInOut(duration: 0.3)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.1),
                            value: viewModel.isListening
                        )
                }
            }
            .frame(height: 24)
            
            VStack(alignment: .leading, spacing: 2) {
                Text("Listening...")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.red)
                
                if !viewModel.speechService.transcribedText.isEmpty {
                    Text(viewModel.speechService.transcribedText)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
            
            Spacer()
            
            Button {
                viewModel.stopVoiceInput()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.1))
        .cornerRadius(12)
        .padding(.horizontal)
    }
    
    private var canSend: Bool {
        !viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        viewModel.selectedImageData != nil ||
        viewModel.selectedDocument != nil
    }
    
    private var attachmentPreview: some View {
        HStack {
            if viewModel.isProcessingFile {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Processing...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else if let imageData = viewModel.selectedImageData,
                      let uiImage = UIImage(data: imageData) {
                imagePreview(uiImage: uiImage)
            } else if let doc = viewModel.selectedDocument {
                documentPreview(doc: doc)
            }
            
            Spacer()
        }
    }
    
    private func imagePreview(uiImage: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    Button {
                        viewModel.removeSelectedImage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white)
                            .background(Circle().fill(Color.black.opacity(0.6)))
                    }
                    .offset(x: 8, y: -8),
                    alignment: .topTrailing
                )
            
            if viewModel.selectedImageOCRText != nil {
                Label("Text detected", systemImage: "doc.text.viewfinder")
                    .font(.caption2)
                    .foregroundColor(.green)
            }
        }
    }
    
    private func documentPreview(doc: DocumentContent) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.fill")
                .font(.title2)
                .foregroundColor(.blue)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.filename)
                    .font(.caption)
                    .fontWeight(.medium)
                    .lineLimit(1)
                
                if let pages = doc.pageCount {
                    Text("\(pages) pages")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            
            Button {
                viewModel.removeSelectedDocument()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.secondary)
            }
        }
        .padding(8)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(8)
    }

    @ViewBuilder
    private func messageBubble(_ message: Message) -> some View {
        HStack {
            if message.role == .assistant {
                VStack(alignment: .leading, spacing: 8) {
                    // Search results
                    if let results = message.attachment?.searchResults, !results.isEmpty {
                        searchResultsView(results)
                    }
                    
                    // Message content
                    if !message.content.isEmpty {
                        bubble(text: message.content, isUser: false)
                    }
                }
                Spacer(minLength: 40)
            } else if message.role == .user {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 8) {
                    // Image attachment
                    if let image = message.uiImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 200, maxHeight: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    
                    // Document attachment
                    if message.hasDocument, let filename = message.attachment?.filename {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.fill")
                                .foregroundColor(.white)
                            Text(filename)
                                .font(.caption)
                                .foregroundColor(.white)
                                .lineLimit(1)
                        }
                        .padding(8)
                        .background(Color.blue)
                        .cornerRadius(8)
                    }
                    
                    // Message text
                    if !message.content.isEmpty {
                        bubble(text: message.content, isUser: true)
                    }
                }
            } else {
                Text(message.content)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
    
    private func searchResultsView(_ results: [SearchResultData]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Web Results", systemImage: "globe")
                .font(.caption)
                .foregroundColor(.secondary)
            
            ForEach(results.prefix(5), id: \.url) { result in
                Link(destination: URL(string: result.url) ?? URL(string: "https://google.com")!) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.title)
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                    .foregroundColor(.blue)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                
                                if let price = result.price {
                                    Text(price)
                                        .font(.headline)
                                        .foregroundColor(.green)
                                }
                                
                                if !result.snippet.isEmpty {
                                    Text(result.snippet)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                
                                HStack(spacing: 4) {
                                    Image(systemName: "link")
                                        .font(.caption2)
                                    Text(result.source)
                                        .font(.caption2)
                                }
                                .foregroundColor(.gray)
                            }
                            
                            Spacer()
                            
                            Image(systemName: "arrow.up.right.square")
                                .foregroundColor(.blue)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.tertiarySystemBackground))
                    .cornerRadius(10)
                }
            }
        }
        .padding(10)
        .background(Color.gray.opacity(0.1))
        .cornerRadius(12)
    }

    private func bubble(text: String, isUser: Bool) -> some View {
        // Clean action tags and any ACTION mentions from displayed text
        var cleanText = text
        // Remove [ACTION:...] tags
        cleanText = cleanText.replacingOccurrences(
            of: #"\[ACTION:[^\]]*\]"#,
            with: "",
            options: .regularExpression
        )
        // Remove any "ACTION:" mentions
        cleanText = cleanText.replacingOccurrences(
            of: #"ACTION:[A-Z_]+:[^\s\.\,\!]*"#,
            with: "",
            options: .regularExpression
        )
        // Remove "ACTION:CREATE_REMINDER" style text
        cleanText = cleanText.replacingOccurrences(
            of: #"ACTION:[A-Z_]+"#,
            with: "",
            options: .regularExpression
        )
        // Clean up extra whitespace and newlines
        cleanText = cleanText.replacingOccurrences(
            of: #"\s{2,}"#,
            with: " ",
            options: .regularExpression
        )
        cleanText = cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        
        return Text(makeAttributedString(from: cleanText))
            .padding(10)
            .background(isUser ? Color.blue.opacity(0.2) : Color.gray.opacity(0.2))
            .foregroundColor(.primary)
            .cornerRadius(12)
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            .textSelection(.enabled)
    }
    
    // Convert URLs in text to tappable links
    private func makeAttributedString(from text: String) -> AttributedString {
        var attributedString = AttributedString(text)
        
        // URL pattern
        let urlPattern = #"https?://[^\s<>\"\']+"#
        
        guard let regex = try? NSRegularExpression(pattern: urlPattern, options: []) else {
            return attributedString
        }
        
        let range = NSRange(text.startIndex..., in: text)
        let matches = regex.matches(in: text, options: [], range: range)
        
        for match in matches.reversed() {
            guard let matchRange = Range(match.range, in: text) else { continue }
            let urlString = String(text[matchRange])
            
            guard let url = URL(string: urlString) else { continue }
            
            // Find the range in AttributedString
            if let attrRange = attributedString.range(of: urlString) {
                attributedString[attrRange].link = url
                attributedString[attrRange].foregroundColor = .blue
                attributedString[attrRange].underlineStyle = .single
            }
        }
        
        return attributedString
    }
}
