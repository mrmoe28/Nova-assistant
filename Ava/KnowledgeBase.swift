import Foundation

// MARK: - Knowledge Entry

struct KnowledgeEntry: Identifiable, Codable {
    let id: UUID
    let title: String
    let content: String
    let source: KnowledgeSource
    let tags: [String]
    let createdAt: Date
    var lastAccessedAt: Date
    var relevanceScore: Double
    
    init(title: String, content: String, source: KnowledgeSource, tags: [String] = []) {
        self.id = UUID()
        self.title = title
        self.content = content
        self.source = source
        self.tags = tags
        self.createdAt = Date()
        self.lastAccessedAt = Date()
        self.relevanceScore = 1.0
    }
}

enum KnowledgeSource: Codable {
    case url(String)
    case file(String)
    case manual
    case learned
}

// MARK: - User Pattern

struct UserPattern: Codable {
    var topicFrequency: [String: Int] = [:]
    var timeOfDayUsage: [Int: Int] = [:] // Hour -> count
    var averageMessageLength: Double = 0
    var totalMessages: Int = 0
    var questionTopics: [String: Int] = [:]
    var preferredResponseStyle: ResponseStyle = .balanced
    
    enum ResponseStyle: String, Codable {
        case concise, balanced, detailed
    }
}

// MARK: - Learned Preference

struct LearnedPreference: Identifiable, Codable {
    let id: UUID
    let category: String
    let preference: String
    let confidence: Double
    let learnedAt: Date
    var confirmations: Int
    
    init(category: String, preference: String, confidence: Double = 0.5) {
        self.id = UUID()
        self.category = category
        self.preference = preference
        self.confidence = confidence
        self.learnedAt = Date()
        self.confirmations = 1
    }
}

// MARK: - Interaction Log

struct InteractionLog: Codable {
    let timestamp: Date
    let userMessage: String
    let assistantResponse: String
    let topics: [String]
    let sentiment: Sentiment
    
    enum Sentiment: String, Codable {
        case positive, neutral, negative, question
    }
}

// MARK: - Knowledge Base Service

@Observable
final class KnowledgeBase {
    static let shared = KnowledgeBase()
    
    var entries: [KnowledgeEntry] = []
    var userPatterns = UserPattern()
    var learnedPreferences: [LearnedPreference] = []
    var interactionLogs: [InteractionLog] = []
    
    private let fileManager = FileManager.default
    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    
    private init() {
        loadAll()
    }
    
    // MARK: - Knowledge Management
    
    func addKnowledge(title: String, content: String, source: KnowledgeSource, tags: [String] = []) {
        let entry = KnowledgeEntry(title: title, content: content, source: source, tags: tags)
        entries.append(entry)
        saveEntries()
    }
    
    func addFromURL(_ urlString: String) async -> Bool {
        guard let url = URL(string: urlString) else { return false }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let html = String(data: data, encoding: .utf8) else { return false }
            
            // Extract text content from HTML
            let content = extractTextFromHTML(html)
            let title = extractTitleFromHTML(html) ?? url.host ?? "Web Page"
            
            // Extract keywords as tags
            let tags = extractKeywords(from: content)
            
            addKnowledge(title: title, content: content, source: .url(urlString), tags: tags)
            return true
        } catch {
            print("Failed to fetch URL: \(error)")
            return false
        }
    }
    
    func addFromText(_ text: String, title: String) {
        let tags = extractKeywords(from: text)
        addKnowledge(title: title, content: text, source: .manual, tags: tags)
    }
    
    func removeEntry(_ entry: KnowledgeEntry) {
        entries.removeAll { $0.id == entry.id }
        saveEntries()
    }
    
    // MARK: - Learning from Interactions
    
    func learnFromInteraction(userMessage: String, assistantResponse: String) {
        // Update patterns
        userPatterns.totalMessages += 1
        
        // Track time of day
        let hour = Calendar.current.component(.hour, from: Date())
        userPatterns.timeOfDayUsage[hour, default: 0] += 1
        
        // Update average message length
        let currentAvg = userPatterns.averageMessageLength
        let count = Double(userPatterns.totalMessages)
        userPatterns.averageMessageLength = ((currentAvg * (count - 1)) + Double(userMessage.count)) / count
        
        // Extract topics
        let topics = extractTopics(from: userMessage)
        for topic in topics {
            userPatterns.topicFrequency[topic, default: 0] += 1
        }
        
        // Detect sentiment
        let sentiment = detectSentiment(userMessage)
        
        // Log interaction
        let log = InteractionLog(
            timestamp: Date(),
            userMessage: userMessage,
            assistantResponse: assistantResponse,
            topics: topics,
            sentiment: sentiment
        )
        interactionLogs.append(log)
        
        // Keep only last 500 logs
        if interactionLogs.count > 500 {
            interactionLogs = Array(interactionLogs.suffix(500))
        }
        
        // Learn preferences from message
        learnPreferences(from: userMessage)
        
        // Infer response style preference
        inferResponseStylePreference()
        
        saveAll()
    }
    
    private func learnPreferences(from message: String) {
        let lowercased = message.lowercased()
        
        // Communication preferences
        if lowercased.contains("be brief") || lowercased.contains("keep it short") || lowercased.contains("tldr") {
            addOrUpdatePreference(category: "communication", preference: "prefers concise responses")
            userPatterns.preferredResponseStyle = .concise
        }
        if lowercased.contains("explain more") || lowercased.contains("more detail") || lowercased.contains("elaborate") {
            addOrUpdatePreference(category: "communication", preference: "prefers detailed explanations")
            userPatterns.preferredResponseStyle = .detailed
        }
        
        // Interest detection
        let interests = [
            ("technology", ["code", "programming", "software", "app", "tech", "computer", "AI", "machine learning"]),
            ("health", ["health", "fitness", "exercise", "diet", "nutrition", "workout", "medical"]),
            ("finance", ["money", "invest", "stock", "budget", "finance", "crypto", "savings"]),
            ("travel", ["travel", "trip", "vacation", "flight", "hotel", "destination"]),
            ("food", ["recipe", "cook", "restaurant", "food", "eat", "meal"]),
            ("music", ["music", "song", "artist", "album", "playlist", "concert"]),
            ("movies", ["movie", "film", "watch", "netflix", "show", "series"]),
            ("sports", ["sports", "game", "team", "player", "score", "match"])
        ]
        
        for (interest, keywords) in interests {
            if keywords.contains(where: { lowercased.contains($0) }) {
                addOrUpdatePreference(category: "interests", preference: "interested in \(interest)")
            }
        }
    }
    
    private func addOrUpdatePreference(category: String, preference: String) {
        if let index = learnedPreferences.firstIndex(where: { 
            $0.category == category && $0.preference == preference 
        }) {
            learnedPreferences[index].confirmations += 1
        } else {
            let pref = LearnedPreference(category: category, preference: preference)
            learnedPreferences.append(pref)
        }
    }
    
    private func inferResponseStylePreference() {
        // Analyze recent interactions to infer preferred response length
        let recentLogs = interactionLogs.suffix(20)
        let avgUserLength = recentLogs.map { $0.userMessage.count }.reduce(0, +) / max(recentLogs.count, 1)
        
        if avgUserLength < 50 {
            userPatterns.preferredResponseStyle = .concise
        } else if avgUserLength > 150 {
            userPatterns.preferredResponseStyle = .detailed
        } else {
            userPatterns.preferredResponseStyle = .balanced
        }
    }
    
    // MARK: - Search & Retrieval
    
    func searchKnowledge(query: String, limit: Int = 5) -> [KnowledgeEntry] {
        let queryWords = query.lowercased().components(separatedBy: .whitespacesAndNewlines)
        
        var scored: [(entry: KnowledgeEntry, score: Double)] = []
        
        for entry in entries {
            var score = 0.0
            let contentLower = entry.content.lowercased()
            let titleLower = entry.title.lowercased()
            
            for word in queryWords where word.count > 2 {
                if titleLower.contains(word) { score += 3.0 }
                if contentLower.contains(word) { score += 1.0 }
                if entry.tags.contains(where: { $0.lowercased().contains(word) }) { score += 2.0 }
            }
            
            // Boost recent entries
            let daysSinceAccess = -entry.lastAccessedAt.timeIntervalSinceNow / 86400
            score *= (1.0 / (daysSinceAccess + 1))
            
            if score > 0 {
                scored.append((entry, score))
            }
        }
        
        return scored.sorted { $0.score > $1.score }.prefix(limit).map { $0.entry }
    }
    
    func getRelevantKnowledge(for message: String, limit: Int = 3) -> [KnowledgeEntry] {
        return searchKnowledge(query: message, limit: limit)
    }
    
    // MARK: - Format for AI
    
    func formatForAI() -> String {
        var parts: [String] = []
        
        // User patterns
        if userPatterns.totalMessages > 0 {
            parts.append("User interaction patterns:")
            parts.append("• Total conversations: \(userPatterns.totalMessages)")
            parts.append("• Preferred response style: \(userPatterns.preferredResponseStyle.rawValue)")
            
            // Top topics
            let topTopics = userPatterns.topicFrequency.sorted { $0.value > $1.value }.prefix(5)
            if !topTopics.isEmpty {
                parts.append("• Frequently discussed topics: \(topTopics.map { $0.key }.joined(separator: ", "))")
            }
        }
        
        // Learned preferences
        let strongPreferences = learnedPreferences.filter { $0.confirmations >= 2 }
        if !strongPreferences.isEmpty {
            parts.append("\nLearned preferences:")
            for pref in strongPreferences.prefix(10) {
                parts.append("• \(pref.preference)")
            }
        }
        
        return parts.joined(separator: "\n")
    }
    
    func formatKnowledgeContext(for query: String) -> String {
        let relevant = getRelevantKnowledge(for: query, limit: 3)
        guard !relevant.isEmpty else { return "" }
        
        var context = "Relevant knowledge from user's knowledge base:\n"
        for entry in relevant {
            context += "\n[\(entry.title)]:\n"
            // Truncate long content
            let truncated = entry.content.prefix(500)
            context += String(truncated)
            if entry.content.count > 500 {
                context += "..."
            }
            context += "\n"
        }
        
        return context
    }
    
    // MARK: - Helper Functions
    
    private func extractTextFromHTML(_ html: String) -> String {
        var text = html
        
        // Remove script and style tags with content
        text = text.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: "", options: .regularExpression)
        
        // Remove HTML tags
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        
        // Decode HTML entities
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        
        // Clean up whitespace
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        
        // Truncate to reasonable size
        if text.count > 5000 {
            text = String(text.prefix(5000))
        }
        
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private func extractTitleFromHTML(_ html: String) -> String? {
        if let titleRange = html.range(of: "<title[^>]*>(.*?)</title>", options: .regularExpression) {
            var title = String(html[titleRange])
            title = title.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
    
    private func extractKeywords(from text: String) -> [String] {
        let words = text.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count > 4 }
        
        // Count word frequency
        var frequency: [String: Int] = [:]
        for word in words {
            frequency[word, default: 0] += 1
        }
        
        // Filter out common words and return top keywords
        let stopWords = Set(["about", "after", "again", "being", "could", "doing", "during", "every", "found", "getting", "going", "having", "their", "there", "these", "thing", "think", "those", "through", "under", "using", "where", "which", "while", "would"])
        
        return frequency
            .filter { !stopWords.contains($0.key) && $0.value >= 2 }
            .sorted { $0.value > $1.value }
            .prefix(10)
            .map { $0.key }
    }
    
    private func extractTopics(from text: String) -> [String] {
        let topicPatterns: [String: [String]] = [
            "work": ["work", "job", "office", "meeting", "project", "deadline", "boss", "colleague"],
            "health": ["health", "doctor", "sick", "medicine", "exercise", "sleep", "tired"],
            "food": ["eat", "food", "hungry", "lunch", "dinner", "breakfast", "recipe", "cook"],
            "travel": ["travel", "trip", "flight", "hotel", "vacation", "visit"],
            "technology": ["code", "app", "software", "computer", "phone", "tech"],
            "entertainment": ["movie", "show", "music", "game", "play", "watch"],
            "finance": ["money", "pay", "cost", "price", "budget", "save", "spend"],
            "family": ["family", "kids", "children", "mom", "dad", "wife", "husband"],
            "social": ["friend", "party", "event", "meet", "hangout"]
        ]
        
        let lowercased = text.lowercased()
        var detectedTopics: [String] = []
        
        for (topic, keywords) in topicPatterns {
            if keywords.contains(where: { lowercased.contains($0) }) {
                detectedTopics.append(topic)
            }
        }
        
        return detectedTopics
    }
    
    private func detectSentiment(_ text: String) -> InteractionLog.Sentiment {
        let lowercased = text.lowercased()
        
        if text.contains("?") {
            return .question
        }
        
        let positiveWords = ["thanks", "great", "awesome", "love", "happy", "good", "excellent", "perfect", "amazing"]
        let negativeWords = ["bad", "hate", "terrible", "awful", "wrong", "angry", "frustrated", "annoyed"]
        
        let positiveCount = positiveWords.filter { lowercased.contains($0) }.count
        let negativeCount = negativeWords.filter { lowercased.contains($0) }.count
        
        if positiveCount > negativeCount { return .positive }
        if negativeCount > positiveCount { return .negative }
        return .neutral
    }
    
    // MARK: - Persistence
    
    private func saveAll() {
        saveEntries()
        savePatterns()
        savePreferences()
        saveLogs()
    }
    
    private func loadAll() {
        loadEntries()
        loadPatterns()
        loadPreferences()
        loadLogs()
    }
    
    private func saveEntries() {
        save(entries, to: "knowledge_entries.json")
    }
    
    private func loadEntries() {
        entries = load(from: "knowledge_entries.json") ?? []
    }
    
    private func savePatterns() {
        save(userPatterns, to: "user_patterns.json")
    }
    
    private func loadPatterns() {
        userPatterns = load(from: "user_patterns.json") ?? UserPattern()
    }
    
    private func savePreferences() {
        save(learnedPreferences, to: "learned_preferences.json")
    }
    
    private func loadPreferences() {
        learnedPreferences = load(from: "learned_preferences.json") ?? []
    }
    
    private func saveLogs() {
        save(interactionLogs, to: "interaction_logs.json")
    }
    
    private func loadLogs() {
        interactionLogs = load(from: "interaction_logs.json") ?? []
    }
    
    private func save<T: Encodable>(_ object: T, to filename: String) {
        let url = documentsURL.appendingPathComponent(filename)
        do {
            let data = try JSONEncoder().encode(object)
            try data.write(to: url)
        } catch {
            print("Failed to save \(filename): \(error)")
        }
    }
    
    private func load<T: Decodable>(from filename: String) -> T? {
        let url = documentsURL.appendingPathComponent(filename)
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            return nil
        }
    }
}

