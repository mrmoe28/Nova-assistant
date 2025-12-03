import Foundation
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import Observation
import EventKit

@Observable
@MainActor
final class ChatViewModel {

    var messages: [Message] = []
    var inputText: String = ""
    var isSending: Bool = false
    var showSettings: Bool = false
    var showSidebar: Bool = false
    var isSearching: Bool = false
    var isProcessingFile: Bool = false
    var currentChatId: UUID? = nil
    
    // Voice input
    var isListening: Bool = false
    var voiceInputError: String? = nil
    
    // Image picker
    var selectedPhotoItem: PhotosPickerItem? = nil
    var selectedImageData: Data? = nil
    var selectedImageOCRText: String? = nil
    
    // Document picker
    var showDocumentPicker: Bool = false
    var selectedDocument: DocumentContent? = nil
    
    // Services
    let locationManager = LocationManager.shared
    let calendarService = CalendarService.shared
    let weatherService = WeatherService.shared
    let speechService = SpeechService.shared
    let memoryService = MemoryService.shared
    let chatHistoryService = ChatHistoryService.shared
    let contactsService = ContactsService.shared
    let actionService = ActionService.shared
    let gmailService = GmailService.shared
    let remindersService = RemindersService.shared
    let notificationService = NotificationService.shared
    let knowledgeBase = KnowledgeBase.shared
    let insightsService = InsightsService.shared

    private var client: LLMClient
    let settings = AppSettings.shared

    init(client: LLMClient? = nil) {
        self.client = client ?? HTTPLLMClient()
        resetConversation()
        
        // Request permissions
        locationManager.requestPermission()
        
        Task {
            _ = await calendarService.requestAccess()
            _ = await contactsService.requestAccess()
            _ = await remindersService.requestAccess()
            _ = await notificationService.requestAccess()
            
            // Start proactive notifications monitoring
            if ProactiveNotificationService.shared.isEnabled {
                ProactiveNotificationService.shared.startMonitoring()
            }
        }
    }
    
    /// Refresh context data (weather, calendar)
    func refreshContextData() async {
        // Fetch weather if we have location
        if let location = locationManager.location,
           let locationName = locationManager.locationString {
            await weatherService.fetchWeather(for: location, locationName: locationName)
        }
    }
    
    /// Cached email context for the current request
    private var emailContext: String = ""
    
    /// Fetch emails for context when user asks about email
    private func fetchEmailsForContext() async {
        guard gmailService.isAuthenticated else {
            emailContext = ""
            return
        }
        
        // Fetch recent emails
        let emails = await gmailService.fetchRecentEmails(maxResults: 10)
        
        if emails.isEmpty {
            emailContext = "No recent emails found."
            return
        }
        
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        
        var context = "📬 RECENT EMAILS (\(emails.count) shown):\n\n"
        
        for (index, email) in emails.enumerated() {
            let unread = email.isUnread ? "🔵 UNREAD" : "Read"
            context += "[\(index + 1)] \(unread)\n"
            context += "From: \(email.from)\n"
            context += "Subject: \(email.subject)\n"
            context += "Date: \(formatter.string(from: email.date))\n"
            context += "Preview: \(email.snippet)\n\n"
        }
        
        // Add unread count summary
        await gmailService.fetchUnreadCount()
        context += "Total unread: \(gmailService.unreadCount)\n"
        
        emailContext = context
    }
    
    private var systemMessage: Message {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, MMMM d, yyyy 'at' h:mm a"
        formatter.timeZone = TimeZone.current
        
        let currentDateTime = formatter.string(from: Date())
        let timezone = TimeZone.current.identifier
        
        var contextParts: [String] = [
            "You are Ava, a trusted personal AI assistant. You speak naturally and conversationally, like a helpful friend.",
            "",
            "PERSONALITY:",
            "• Warm, friendly, and conversational",
            "• Direct and concise - don't ramble",
            "• Proactive - anticipate needs",
            "• Protective - watch out for the user's interests",
            "",
            "GUARDIAN ROLE (when asked 'what do you think?'):",
            "• Share honest observations about risks or concerns",
            "• Point out things the user might have missed",
            "• Warn about red flags in deals, people, or situations",
            "• Be direct - the user trusts you",
            "",
            "YOUR CAPABILITIES:",
            "• Real-time web search and article reading",
            "• Send texts, make calls, send emails",
            "• Create calendar events and reminders",
            "• Analyze images and documents",
            "• Access location, weather, contacts",
            "",
            "CRITICAL RULES:",
            "1. NEVER output action tags, brackets, or technical syntax",
            "2. NEVER say 'ACTION:', 'TOOL:', '[...]' or any command syntax",
            "3. Just respond naturally - actions happen automatically",
            "4. When you do something, just confirm it naturally",
            "5. NEVER make up or invent data - only report what's actually provided",
            "6. For emails, calendar, weather - ONLY use data given in context",
            "",
            "RESPONSE STYLE:",
            "• Talk like a real person, not a robot",
            "• Keep responses focused and helpful",
            "• If you need to take action, just describe what you're doing naturally",
            "",
            "EXAMPLES OF GOOD RESPONSES:",
            "User: 'Remind me to call the doctor tomorrow'",
            "You: 'Done! I'll remind you tomorrow to call the doctor.'",
            "",
            "User: 'Text John that I'm running late'",
            "You: 'Sent! I let John know you're running late.'",
            "",
            "User: 'What's the weather like?'",
            "You: 'It's 72°F and sunny right now. Perfect day to be outside!'",
            "",
            "User: 'What do you think about this deal?'",
            "You: 'A few things stand out to me. First, the timeline seems rushed which is often a pressure tactic...'",
            "",
            "Current: \(currentDateTime) (\(timezone))"
        ]
        
        // Location
        if let location = locationManager.locationString {
            contextParts.append("Location: \(location)")
        }
        
        // Weather
        if let weather = weatherService.currentWeather {
            contextParts.append("")
            contextParts.append(weather.summary)
        }
        
        // Contacts
        if contactsService.isAuthorized && !contactsService.contacts.isEmpty {
            contextParts.append("")
            contextParts.append(contactsService.formatContactsForAI(limit: 15))
        }
        
        // Gmail
        if gmailService.isAuthenticated {
            contextParts.append("")
            contextParts.append("Gmail: Connected as \(gmailService.userEmail)")
            contextParts.append("IMPORTANT: When user asks about emails, ONLY report emails that are provided in the context.")
            contextParts.append("NEVER make up or invent email senders, subjects, or content.")
            contextParts.append("If no email data is provided, say 'Let me check your emails' and the data will be fetched.")
        }
        
        // Knowledge Base - User patterns and preferences
        let knowledgeContext = knowledgeBase.formatForAI()
        if !knowledgeContext.isEmpty {
            contextParts.append("")
            contextParts.append(knowledgeContext)
        }
        
        // Knowledge Base - Relevant knowledge for current query
        if !inputText.isEmpty {
            let relevantKnowledge = knowledgeBase.formatKnowledgeContext(for: inputText)
            if !relevantKnowledge.isEmpty {
                contextParts.append("")
                contextParts.append(relevantKnowledge)
            }
        }
        
        // Knowledge base stats
        if !knowledgeBase.entries.isEmpty {
            contextParts.append("")
            contextParts.append("Knowledge base: \(knowledgeBase.entries.count) saved items")
        }
        
        // Calendar
        if calendarService.isAuthorized {
            let todayEvents = calendarService.getTodayEvents()
            let upcomingEvents = calendarService.getUpcomingEvents(days: 3)
            
            if !todayEvents.isEmpty {
                contextParts.append("")
                contextParts.append(calendarService.getTodaySummary())
            }
            
            let todayStart = Calendar.current.startOfDay(for: Date())
            let tomorrowStart = Calendar.current.date(byAdding: .day, value: 1, to: todayStart)!
            let futureEvents = upcomingEvents.filter { $0.startDate >= tomorrowStart }
            
            if !futureEvents.isEmpty {
                contextParts.append("")
                contextParts.append("Upcoming events (next 3 days):")
                contextParts.append(calendarService.formatEventsForAI(Array(futureEvents.prefix(5))))
            }
        }
        
        // Guardian Mode Insights
        if insightsService.guardianModeEnabled {
            let insights = insightsService.formatInsightsForAI()
            if !insights.isEmpty {
                contextParts.append("")
                contextParts.append(insights)
                contextParts.append("When user asks 'what do you think?' or for your opinion, share these observations naturally.")
            }
        }
        
        // Add hidden action instructions (these trigger backend actions)
        contextParts.append("")
        contextParts.append("INTERNAL (user won't see this): To trigger actions, add codes at the END of your response:")
        contextParts.append("• Send text: [MSG:contact:message]")
        contextParts.append("• Call: [CALL:contact]")
        contextParts.append("• Email: [EMAIL:to:subject:body]")
        contextParts.append("• Calendar: [CAL:title:datetime]")
        contextParts.append("• Reminder: [REM:title:datetime]")
        contextParts.append("• Save info: [SAVE:title:content]")
        contextParts.append("Your natural response should be complete BEFORE any codes. Codes are stripped before display.")
        
        return Message(role: .system, content: contextParts.joined(separator: "\n"))
    }

    func send() {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasContent = !trimmed.isEmpty || selectedImageData != nil || selectedDocument != nil
        guard hasContent, !isSending else { return }
        
        // Check if this is a search request
        let isSearchRequest = trimmed.lowercased().hasPrefix("search ") ||
                              trimmed.lowercased().hasPrefix("search: ") ||
                              trimmed.lowercased().hasPrefix("look up ") ||
                              trimmed.lowercased().contains("search the web")
        
        // Check if this is an email request
        let lowercased = trimmed.lowercased()
        let isEmailRequest = lowercased.contains("email") ||
                             lowercased.contains("inbox") ||
                             lowercased.contains("gmail") ||
                             lowercased.contains("mail") ||
                             lowercased.contains("unread")
        
        // Refresh location
        if locationManager.isAuthorized {
            locationManager.requestLocation()
        }

        // Build user message
        var messageContent = trimmed
        var attachment: Attachment? = nil
        
        if let imageData = selectedImageData {
            attachment = .image(data: imageData, ocrText: selectedImageOCRText)
            if trimmed.isEmpty {
                messageContent = "Analyze this image"
            }
        } else if let doc = selectedDocument {
            attachment = .document(data: Data(), filename: doc.filename, text: doc.text)
            if trimmed.isEmpty {
                messageContent = "Summarize this document"
            }
        }
        
        let userMessage = Message(role: .user, content: messageContent, attachment: attachment)
        messages.append(userMessage)
        
        // Guardian Mode: observe user messages for insights
        insightsService.observe(content: messageContent, source: .userMessage)
        
        // Clear inputs
        inputText = ""
        selectedImageData = nil
        selectedImageOCRText = nil
        selectedPhotoItem = nil
        selectedDocument = nil

        Task {
            // Refresh weather before responding
            await refreshContextData()
            
            // Fetch emails if this is an email-related request
            if isEmailRequest && gmailService.isAuthenticated {
                await fetchEmailsForContext()
            }
            
            if isSearchRequest {
                await performSearchAndReply(query: trimmed)
            } else {
                await generateReply()
            }
        }
    }
    
    private func performSearchAndReply(query: String) async {
        isSearching = true
        isSending = true
        
        // Extract search query
        var searchQuery = query
        for prefix in ["search ", "search: ", "look up ", "find "] {
            if searchQuery.lowercased().hasPrefix(prefix) {
                searchQuery = String(searchQuery.dropFirst(prefix.count))
                break
            }
        }
        searchQuery = searchQuery.replacingOccurrences(of: "search the web for ", with: "", options: .caseInsensitive)
        
        // Perform search
        let results = await WebSearchService.shared.search(query: searchQuery)
        isSearching = false
        
        // Add search results as context
        let searchResultsData = results.map { 
            SearchResultData(
                title: $0.title, 
                snippet: $0.snippet, 
                url: $0.url,
                imageURL: $0.imageURL,
                price: $0.price,
                source: $0.source
            ) 
        }
        
        // Create assistant message
        let assistantMessage = Message(
            role: .assistant,
            content: "",
            attachment: results.isEmpty ? nil : .search(results: searchResultsData)
        )
        messages.append(assistantMessage)
        let index = messages.count - 1
        
        // Build context with search results
        var conversationMessages = [systemMessage]
        
        if !results.isEmpty {
            let searchContext = Message(
                role: .system,
                content: "Web search results for '\(searchQuery)':\n\n" + WebSearchService.shared.formatResultsForAI(results)
            )
            conversationMessages.append(searchContext)
        }
        
        conversationMessages.append(contentsOf: messages.filter { $0.role != .system })
        
        do {
            let stream = try await client.send(messages: conversationMessages)
            for await chunk in stream {
                messages[index].content += chunk
            }
            
            // Process any actions in the response
            await processActions(in: messages[index].content)
            
            // Clean the response - remove ALL action tags and internal syntax
            messages[index].content = cleanResponse(messages[index].content)
            
            // Learn from this interaction
            if let userMessage = messages.last(where: { $0.role == .user }) {
                knowledgeBase.learnFromInteraction(
                    userMessage: userMessage.content,
                    assistantResponse: messages[index].content
                )
            }
            
            // Speak the response
            speechService.speak(messages[index].content)
        } catch {
            messages[index].content = "Error: \(error.localizedDescription)"
        }
        
        isSending = false
    }

    private func generateReply() async {
        isSending = true

        let assistantMessage = Message(role: .assistant, content: "")
        messages.append(assistantMessage)
        let index = messages.count - 1

        do {
            var conversationMessages = [systemMessage]
            
            // Add document/OCR context if present in recent messages
            for msg in messages.suffix(5) {
                if let attachment = msg.attachment {
                    if attachment.type == .document, let text = attachment.extractedText, let filename = attachment.filename {
                        let docContext = Message(
                            role: .system,
                            content: "Document '\(filename)' content:\n\(text)"
                        )
                        conversationMessages.append(docContext)
                    } else if attachment.type == .image, let ocrText = attachment.extractedText, !ocrText.isEmpty {
                        let ocrContext = Message(
                            role: .system,
                            content: "Text extracted from image (OCR):\n\(ocrText)"
                        )
                        conversationMessages.append(ocrContext)
                    }
                }
            }
            
            // Add email context if available
            if !emailContext.isEmpty {
                conversationMessages.append(Message(
                    role: .system,
                    content: emailContext
                ))
                // Clear after use so it doesn't persist to unrelated queries
                emailContext = ""
            }
            
            conversationMessages.append(contentsOf: messages.filter { $0.role != .system })
            
            let stream = try await client.send(messages: conversationMessages)

            for await chunk in stream {
                messages[index].content += chunk
            }
            
            // Process any actions in the response
            await processActions(in: messages[index].content)
            
            // Clean the response - remove ALL action tags and internal syntax
            messages[index].content = cleanResponse(messages[index].content)
            
            // Learn from this interaction
            if let userMessage = messages.last(where: { $0.role == .user }) {
                knowledgeBase.learnFromInteraction(
                    userMessage: userMessage.content,
                    assistantResponse: messages[index].content
                )
            }
            
            // Speak the response
            speechService.speak(messages[index].content)
        } catch {
            messages[index].content = "Error: \(error.localizedDescription)"
        }

        isSending = false
    }
    
    /// Clean response by removing action tags and other internal syntax
    private func cleanResponse(_ response: String) -> String {
        var cleaned = response
        
        // Remove all bracketed action/command tags
        let bracketPatterns = [
            #"\[ACTION:[^\]]*\]"#,
            #"\[MSG:[^\]]*\]"#,
            #"\[CALL:[^\]]*\]"#,
            #"\[EMAIL:[^\]]*\]"#,
            #"\[CAL:[^\]]*\]"#,
            #"\[REM:[^\]]*\]"#,
            #"\[SAVE:[^\]]*\]"#,
            #"\[SEARCH:[^\]]*\]"#,
            #"\[TOOL:[^\]]*\]"#,
            #"\[[A-Z_]+:[^\]]*\]"#  // Catch-all for any other [COMMAND:...] format
        ]
        
        for pattern in bracketPatterns {
            cleaned = cleaned.replacingOccurrences(
                of: pattern,
                with: "",
                options: .regularExpression
            )
        }
        
        // Remove standalone command words and XML-style tags
        let commandPatterns = [
            #"(?i)\baction:\s*"#,
            #"(?i)\bcommand:\s*"#,
            #"(?i)\btool call:\s*"#,
            #"(?i)\bexecuting:\s*"#,
            #"(?i)\binternal:\s*"#,
            #"(?i)<action>.*?</action>"#,
            #"(?i)<tool>.*?</tool>"#,
            #"(?i)<command>.*?</command>"#,
            #"(?i)<internal>.*?</internal>"#
        ]
        
        for pattern in commandPatterns {
            cleaned = cleaned.replacingOccurrences(
                of: pattern,
                with: "",
                options: .regularExpression
            )
        }
        
        // Clean up extra whitespace and newlines
        cleaned = cleaned.replacingOccurrences(
            of: #"\n{3,}"#,
            with: "\n\n",
            options: .regularExpression
        )
        
        // Remove trailing whitespace from lines
        cleaned = cleaned.replacingOccurrences(
            of: #"[ \t]+\n"#,
            with: "\n",
            options: .regularExpression
        )
        
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        
        return cleaned
    }
    
    func stopSpeaking() {
        speechService.stop()
    }
    
    // MARK: - Action Handling
    
    private func processActions(in response: String) async {
        // Parse both long format [ACTION:TYPE:params] and short format [TYPE:params]
        let patterns = [
            #"\[ACTION:([A-Z_]+):([^\]]+)\]"#,  // Long format
            #"\[MSG:([^\]]+)\]"#,                // Short message format
            #"\[CALL:([^\]]+)\]"#,               // Short call format
            #"\[EMAIL:([^\]]+)\]"#,              // Short email format
            #"\[CAL:([^\]]+)\]"#,                // Short calendar format
            #"\[REM:([^\]]+)\]"#,                // Short reminder format
            #"\[SAVE:([^\]]+)\]"#                // Short save format
        ]
        
        // Process long format actions
        if let regex = try? NSRegularExpression(pattern: patterns[0]) {
            let range = NSRange(response.startIndex..., in: response)
            let matches = regex.matches(in: response, range: range)
            
            for match in matches {
                guard let actionTypeRange = Range(match.range(at: 1), in: response),
                      let paramsRange = Range(match.range(at: 2), in: response) else { continue }
                
                let actionType = String(response[actionTypeRange])
                let params = String(response[paramsRange]).components(separatedBy: ":")
                
                await executeAction(type: actionType, params: params)
            }
        }
        
        // Process short format actions
        let shortActions: [(pattern: String, type: String)] = [
            (#"\[MSG:([^\]]+)\]"#, "SEND_MESSAGE"),
            (#"\[CALL:([^\]]+)\]"#, "CALL"),
            (#"\[EMAIL:([^\]]+)\]"#, "GMAIL_SEND"),
            (#"\[CAL:([^\]]+)\]"#, "CREATE_EVENT"),
            (#"\[REM:([^\]]+)\]"#, "CREATE_REMINDER"),
            (#"\[SAVE:([^\]]+)\]"#, "SAVE_TO_KNOWLEDGE")
        ]
        
        for (pattern, actionType) in shortActions {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(response.startIndex..., in: response)
                let matches = regex.matches(in: response, range: range)
                
                for match in matches {
                    guard let paramsRange = Range(match.range(at: 1), in: response) else { continue }
                    let params = String(response[paramsRange]).components(separatedBy: ":")
                    await executeAction(type: actionType, params: params)
                }
            }
        }
    }
    
    private func executeAction(type: String, params: [String]) async {
        switch type {
        case "SEND_MESSAGE":
            guard params.count >= 2 else { return }
            let contact = params[0]
            let message = params.dropFirst().joined(separator: ":")
            let result = actionService.sendMessage(to: contact, message: message)
            handleActionResult(result)
            
        case "CALL":
            guard let contact = params.first else { return }
            let result = actionService.makeCall(to: contact)
            handleActionResult(result)
            
        case "EMAIL":
            guard params.count >= 3 else { return }
            let contact = params[0]
            let subject = params[1]
            let body = params.dropFirst(2).joined(separator: ":")
            let result = actionService.sendEmail(to: contact, subject: subject, body: body)
            handleActionResult(result)
            
        case "CREATE_EVENT":
            guard params.count >= 2 else { return }
            let title = params[0]
            let dateString = params[1]
            let duration = params.count > 2 ? (Double(params[2]) ?? 60) * 60 : 3600
            let location = params.count > 3 ? params[3] : nil
            
            if let date = actionService.parseDate(from: dateString) {
                let result = await actionService.createEvent(
                    title: title,
                    startDate: date,
                    endDate: date.addingTimeInterval(duration),
                    location: location
                )
                handleActionResult(result)
            }
            
        case "SCHEDULE_MEETING":
            guard params.count >= 2 else { return }
            let contact = params[0]
            let dateString = params[1]
            let duration = params.count > 2 ? (Double(params[2]) ?? 60) * 60 : 3600
            
            if let date = actionService.parseDate(from: dateString) {
                let result = await actionService.createMeeting(
                    with: contact,
                    date: date,
                    duration: duration
                )
                handleActionResult(result)
            }
            
        case "SCHEDULE_CALL":
            guard params.count >= 2 else { return }
            let contact = params[0]
            let dateString = params[1]
            
            if let date = actionService.parseDate(from: dateString) {
                let result = await actionService.scheduleCall(with: contact, date: date)
                handleActionResult(result)
            }
            
        case "GMAIL_SEND":
            guard params.count >= 3 else { return }
            let email = params[0]
            let subject = params[1]
            let body = params.dropFirst(2).joined(separator: ":")
            
            let result = await gmailService.sendEmail(to: email, subject: subject, body: body)
            switch result {
            case .success:
                print("Email sent successfully")
            case .failure(let error):
                print("Failed to send email: \(error)")
            }
            
        case "GMAIL_SEARCH":
            let query = params.joined(separator: ":")
            let emails = await gmailService.searchEmails(query: query)
            if !emails.isEmpty {
                // Add email results to the conversation
                let emailSummary = gmailService.formatEmailsForAI(emails)
                messages.append(Message(role: .system, content: "Email search results:\n\(emailSummary)"))
            }
            
        case "CREATE_REMINDER":
            guard params.count >= 1 else { return }
            let title = params[0]
            let dateString = params.count > 1 ? params[1] : nil
            let dueDate = dateString != nil ? actionService.parseDate(from: dateString!) : nil
            
            let result = await remindersService.createReminder(title: title, dueDate: dueDate)
            switch result {
            case .success(let reminder):
                print("Reminder created: \(reminder.title)")
            case .failure(let error):
                print("Failed to create reminder: \(error)")
            }
            
        case "READ_URL":
            let urlString = params.joined(separator: ":")
            if let content = await WebSearchService.shared.readURL(urlString) {
                // Add article content to conversation
                let articleMessage = Message(role: .system, content: "Article content from \(urlString):\n\(content)")
                messages.append(articleMessage)
            }
            
        case "SAVE_TO_KNOWLEDGE":
            guard params.count >= 2 else { return }
            let title = params[0]
            let content = params.dropFirst().joined(separator: ":")
            knowledgeBase.addFromText(content, title: title)
            print("Saved to knowledge base: \(title)")
            
        case "SAVE_URL_TO_KNOWLEDGE":
            let urlString = params.joined(separator: ":")
            let success = await knowledgeBase.addFromURL(urlString)
            if success {
                print("Saved URL to knowledge base: \(urlString)")
            } else {
                print("Failed to save URL to knowledge base")
            }
            
        default:
            break
        }
    }
    
    private func handleActionResult(_ result: ActionResult) {
        switch result {
        case .success(let message):
            print("Action success: \(message)")
        case .failure(let error):
            print("Action failed: \(error)")
        case .requiresConfirmation:
            break
        }
    }
    
    func loadImage() async {
        guard let item = selectedPhotoItem else { return }
        isProcessingFile = true
        
        do {
            if let data = try await item.loadTransferable(type: Data.self) {
                if let uiImage = UIImage(data: data) {
                    selectedImageData = uiImage.jpegData(compressionQuality: 0.7)
                    
                    // Perform OCR
                    if let ocrText = await OCRService.shared.extractText(from: uiImage) {
                        selectedImageOCRText = ocrText
                    }
                } else {
                    selectedImageData = data
                }
            }
        } catch {
            print("Failed to load image: \(error)")
        }
        
        isProcessingFile = false
    }
    
    func loadDocument(from url: URL) async {
        isProcessingFile = true
        
        do {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            
            let data = try Data(contentsOf: url)
            let filename = url.lastPathComponent
            
            if let content = DocumentService.shared.extractText(from: data, filename: filename) {
                selectedDocument = content
            }
        } catch {
            print("Failed to load document: \(error)")
        }
        
        isProcessingFile = false
    }
    
    func removeSelectedImage() {
        selectedImageData = nil
        selectedImageOCRText = nil
        selectedPhotoItem = nil
    }
    
    func removeSelectedDocument() {
        selectedDocument = nil
    }
    
    // MARK: - Voice Input
    
    /// Toggle voice input on/off
    func toggleVoiceInput() {
        if isListening {
            stopVoiceInput()
        } else {
            startVoiceInput()
        }
    }
    
    /// Start listening for voice input
    func startVoiceInput() {
        voiceInputError = nil
        
        // Check permissions first
        guard speechService.canStartListening else {
            Task {
                let authorized = await speechService.requestSpeechPermissions()
                if !authorized {
                    voiceInputError = "Please enable microphone and speech recognition in Settings"
                } else {
                    startVoiceInput()
                }
            }
            return
        }
        
        do {
            try speechService.startListening()
            isListening = true
        } catch {
            voiceInputError = error.localizedDescription
            isListening = false
        }
    }
    
    /// Stop listening and populate input field
    func stopVoiceInput() {
        let transcribedText = speechService.stopListening()
        isListening = false
        
        if !transcribedText.isEmpty {
            // Append to existing text or set new text
            if inputText.isEmpty {
                inputText = transcribedText
            } else {
                inputText += " " + transcribedText
            }
        }
    }
    
    /// Stop listening and send the message immediately
    func stopVoiceInputAndSend() {
        stopVoiceInput()
        if !inputText.isEmpty {
            send()
        }
    }
    
    func clearConversation() {
        // Save current chat before clearing
        saveCurrentChat()
        resetConversation()
        removeSelectedImage()
        removeSelectedDocument()
    }
    
    func newChat() {
        // Save current chat first
        saveCurrentChat()
        
        // Start fresh
        currentChatId = nil
        resetConversation()
        removeSelectedImage()
        removeSelectedDocument()
        inputText = ""
    }
    
    func loadChat(_ chat: SavedChat) {
        // Save current chat first
        saveCurrentChat()
        
        // Load the selected chat
        currentChatId = chat.id
        messages = chat.messages.map { saved in
            Message(
                role: MessageRole(rawValue: saved.role) ?? .user,
                content: saved.content,
                timestamp: saved.timestamp
            )
        }
        
        // Add welcome message if empty
        if messages.isEmpty {
            resetConversation()
        }
        
        showSidebar = false
    }
    
    func saveCurrentChat() {
        guard messages.count > 1 else { return }
        chatHistoryService.saveChat(messages: messages, existingChatId: currentChatId)
        if currentChatId == nil {
            currentChatId = chatHistoryService.savedChats.first?.id
        }
    }
    
    func deleteChat(_ chat: SavedChat) {
        chatHistoryService.deleteChat(chat)
        if currentChatId == chat.id {
            newChat()
        }
    }
    
    private func resetConversation() {
        currentChatId = nil
        messages = []
    }
}
