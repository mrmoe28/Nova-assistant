import Foundation

struct Memory: Identifiable, Codable, Equatable {
    let id: UUID
    let content: String
    let category: MemoryCategory
    let createdAt: Date
    var lastAccessedAt: Date
    var accessCount: Int
    
    init(content: String, category: MemoryCategory) {
        self.id = UUID()
        self.content = content
        self.category = category
        self.createdAt = Date()
        self.lastAccessedAt = Date()
        self.accessCount = 1
    }
}

enum MemoryCategory: String, Codable, CaseIterable {
    case personal = "Personal Info"
    case preference = "Preferences"
    case fact = "Facts"
    case context = "Context"
    case conversation = "Conversations"
    
    var icon: String {
        switch self {
        case .personal: return "person.fill"
        case .preference: return "heart.fill"
        case .fact: return "lightbulb.fill"
        case .context: return "brain"
        case .conversation: return "bubble.left.and.bubble.right.fill"
        }
    }
}

struct ConversationSummary: Codable {
    let date: Date
    let summary: String
    let messageCount: Int
}

@Observable
final class MemoryService {
    static let shared = MemoryService()
    
    var memories: [Memory] = []
    var conversationSummaries: [ConversationSummary] = []
    
    private let memoriesKey = "ava_memories"
    private let summariesKey = "ava_conversation_summaries"
    private let fileManager = FileManager.default
    
    private var memoriesFileURL: URL {
        let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("ava_memories.json")
    }
    
    private var summariesFileURL: URL {
        let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("ava_summaries.json")
    }
    
    private init() {
        loadMemories()
        loadSummaries()
    }
    
    // MARK: - Memory Management
    
    func addMemory(_ content: String, category: MemoryCategory) {
        // Check if similar memory exists
        if let existingIndex = memories.firstIndex(where: { 
            $0.content.lowercased() == content.lowercased() 
        }) {
            // Update existing memory
            memories[existingIndex].lastAccessedAt = Date()
            memories[existingIndex].accessCount += 1
        } else {
            // Add new memory
            let memory = Memory(content: content, category: category)
            memories.append(memory)
        }
        saveMemories()
    }
    
    func removeMemory(_ memory: Memory) {
        memories.removeAll { $0.id == memory.id }
        saveMemories()
    }
    
    func clearAllMemories() {
        memories.removeAll()
        conversationSummaries.removeAll()
        saveMemories()
        saveSummaries()
    }
    
    func getMemoriesByCategory(_ category: MemoryCategory) -> [Memory] {
        return memories.filter { $0.category == category }
    }
    
    func getRecentMemories(limit: Int = 10) -> [Memory] {
        return Array(memories.sorted { $0.lastAccessedAt > $1.lastAccessedAt }.prefix(limit))
    }
    
    func getMostRelevantMemories(limit: Int = 15) -> [Memory] {
        // Sort by a combination of recency and access frequency
        return Array(memories.sorted { m1, m2 in
            let recencyScore1 = -m1.lastAccessedAt.timeIntervalSinceNow
            let recencyScore2 = -m2.lastAccessedAt.timeIntervalSinceNow
            let score1 = Double(m1.accessCount) / (recencyScore1 / 86400 + 1)
            let score2 = Double(m2.accessCount) / (recencyScore2 / 86400 + 1)
            return score1 > score2
        }.prefix(limit))
    }
    
    // MARK: - Conversation Summaries
    
    func addConversationSummary(_ summary: String, messageCount: Int) {
        let conversationSummary = ConversationSummary(
            date: Date(),
            summary: summary,
            messageCount: messageCount
        )
        conversationSummaries.append(conversationSummary)
        
        // Keep only last 50 summaries
        if conversationSummaries.count > 50 {
            conversationSummaries = Array(conversationSummaries.suffix(50))
        }
        
        saveSummaries()
    }
    
    func getRecentSummaries(limit: Int = 5) -> [ConversationSummary] {
        return Array(conversationSummaries.suffix(limit))
    }
    
    // MARK: - Format for AI
    
    func formatMemoriesForAI() -> String {
        guard !memories.isEmpty else { return "" }
        
        var formatted = "Long-term memory (things you know about the user):\n"
        
        for category in MemoryCategory.allCases {
            let categoryMemories = getMemoriesByCategory(category)
            if !categoryMemories.isEmpty {
                formatted += "\n[\(category.rawValue)]:\n"
                for memory in categoryMemories.prefix(10) {
                    formatted += "• \(memory.content)\n"
                }
            }
        }
        
        // Add recent conversation context
        let recentSummaries = getRecentSummaries(limit: 3)
        if !recentSummaries.isEmpty {
            formatted += "\n[Recent conversation summaries]:\n"
            let dateFormatter = DateFormatter()
            dateFormatter.dateStyle = .short
            dateFormatter.timeStyle = .short
            
            for summary in recentSummaries {
                formatted += "• \(dateFormatter.string(from: summary.date)): \(summary.summary)\n"
            }
        }
        
        return formatted
    }
    
    // MARK: - Extract Memories from Text
    
    func extractAndSaveMemories(from text: String, isUserMessage: Bool) {
        let lowercased = text.lowercased()
        
        // Personal info patterns
        if isUserMessage {
            // Name
            if lowercased.contains("my name is") || lowercased.contains("i'm called") || lowercased.contains("call me") {
                if let name = extractAfterPhrase(text, phrases: ["my name is", "i'm called", "call me"]) {
                    addMemory("User's name is \(name)", category: .personal)
                }
            }
            
            // Job/Work
            if lowercased.contains("i work") || lowercased.contains("my job") || lowercased.contains("i'm a ") || lowercased.contains("i am a ") {
                if let job = extractAfterPhrase(text, phrases: ["i work as", "my job is", "i'm a", "i am a"]) {
                    addMemory("User works as \(job)", category: .personal)
                }
            }
            
            // Location
            if lowercased.contains("i live in") || lowercased.contains("i'm from") || lowercased.contains("i am from") {
                if let location = extractAfterPhrase(text, phrases: ["i live in", "i'm from", "i am from"]) {
                    addMemory("User lives in \(location)", category: .personal)
                }
            }
            
            // Preferences - likes
            if lowercased.contains("i like") || lowercased.contains("i love") || lowercased.contains("i enjoy") {
                if let preference = extractAfterPhrase(text, phrases: ["i like", "i love", "i enjoy"]) {
                    addMemory("User likes \(preference)", category: .preference)
                }
            }
            
            // Preferences - dislikes
            if lowercased.contains("i don't like") || lowercased.contains("i hate") || lowercased.contains("i dislike") {
                if let preference = extractAfterPhrase(text, phrases: ["i don't like", "i hate", "i dislike"]) {
                    addMemory("User dislikes \(preference)", category: .preference)
                }
            }
            
            // Family
            if lowercased.contains("my wife") || lowercased.contains("my husband") || 
               lowercased.contains("my son") || lowercased.contains("my daughter") ||
               lowercased.contains("my kids") || lowercased.contains("my children") {
                // Extract family mentions
                if lowercased.contains("my wife") {
                    addMemory("User has a wife", category: .personal)
                }
                if lowercased.contains("my husband") {
                    addMemory("User has a husband", category: .personal)
                }
                if lowercased.contains("my kids") || lowercased.contains("my children") {
                    addMemory("User has children", category: .personal)
                }
            }
            
            // Remember requests
            if lowercased.contains("remember that") || lowercased.contains("don't forget") {
                if let toRemember = extractAfterPhrase(text, phrases: ["remember that", "don't forget that", "don't forget"]) {
                    addMemory(toRemember, category: .fact)
                }
            }
        }
    }
    
    private func extractAfterPhrase(_ text: String, phrases: [String]) -> String? {
        let lowercased = text.lowercased()
        
        for phrase in phrases {
            if let range = lowercased.range(of: phrase) {
                let afterPhrase = text[range.upperBound...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                
                // Extract until end of sentence or reasonable length
                let endPunctuation = CharacterSet(charactersIn: ".!?,;")
                if let endIndex = afterPhrase.rangeOfCharacter(from: endPunctuation)?.lowerBound {
                    let extracted = String(afterPhrase[..<endIndex])
                    if extracted.count > 2 && extracted.count < 100 {
                        return extracted.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } else if afterPhrase.count > 2 && afterPhrase.count < 100 {
                    return String(afterPhrase.prefix(100)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return nil
    }
    
    // MARK: - Persistence
    
    private func saveMemories() {
        do {
            let data = try JSONEncoder().encode(memories)
            try data.write(to: memoriesFileURL)
        } catch {
            print("Failed to save memories: \(error)")
        }
    }
    
    private func loadMemories() {
        do {
            let data = try Data(contentsOf: memoriesFileURL)
            memories = try JSONDecoder().decode([Memory].self, from: data)
        } catch {
            memories = []
        }
    }
    
    private func saveSummaries() {
        do {
            let data = try JSONEncoder().encode(conversationSummaries)
            try data.write(to: summariesFileURL)
        } catch {
            print("Failed to save summaries: \(error)")
        }
    }
    
    private func loadSummaries() {
        do {
            let data = try Data(contentsOf: summariesFileURL)
            conversationSummaries = try JSONDecoder().decode([ConversationSummary].self, from: data)
        } catch {
            conversationSummaries = []
        }
    }
}

