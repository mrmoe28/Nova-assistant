import Foundation

struct SavedChat: Identifiable, Codable {
    let id: UUID
    let title: String
    let preview: String
    let messages: [SavedMessage]
    let createdAt: Date
    let updatedAt: Date
    
    init(id: UUID = UUID(), title: String, preview: String, messages: [SavedMessage], createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.preview = preview
        self.messages = messages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct SavedMessage: Codable {
    let role: String
    let content: String
    let timestamp: Date
    let hasImage: Bool
}

@Observable
final class ChatHistoryService {
    static let shared = ChatHistoryService()
    
    var savedChats: [SavedChat] = []
    
    private let fileManager = FileManager.default
    private var fileURL: URL {
        let documentsPath = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsPath.appendingPathComponent("chat_history.json")
    }
    
    private init() {
        loadChats()
    }
    
    func saveChat(messages: [Message], existingChatId: UUID? = nil) {
        guard messages.count > 1 else { return } // Don't save empty chats
        
        // Filter out system messages and convert to saveable format
        let savedMessages = messages
            .filter { $0.role != .system }
            .map { SavedMessage(
                role: $0.role.rawValue,
                content: $0.content,
                timestamp: $0.timestamp,
                hasImage: $0.hasImage
            )}
        
        guard !savedMessages.isEmpty else { return }
        
        // Generate title from first user message
        let firstUserMessage = savedMessages.first { $0.role == "user" }?.content ?? "New Chat"
        let title = String(firstUserMessage.prefix(50))
        
        // Generate preview from last assistant message
        let lastAssistantMessage = savedMessages.last { $0.role == "assistant" }?.content ?? ""
        let preview = String(lastAssistantMessage.prefix(100))
        
        if let existingId = existingChatId,
           let index = savedChats.firstIndex(where: { $0.id == existingId }) {
            // Update existing chat
            savedChats[index] = SavedChat(
                id: existingId,
                title: title,
                preview: preview,
                messages: savedMessages,
                createdAt: savedChats[index].createdAt,
                updatedAt: Date()
            )
        } else {
            // Create new chat
            let chat = SavedChat(
                title: title,
                preview: preview,
                messages: savedMessages
            )
            savedChats.insert(chat, at: 0)
        }
        
        // Keep only last 100 chats
        if savedChats.count > 100 {
            savedChats = Array(savedChats.prefix(100))
        }
        
        persistChats()
    }
    
    func deleteChat(_ chat: SavedChat) {
        savedChats.removeAll { $0.id == chat.id }
        persistChats()
    }
    
    func clearAllHistory() {
        savedChats.removeAll()
        persistChats()
    }
    
    func getChat(by id: UUID) -> SavedChat? {
        return savedChats.first { $0.id == id }
    }
    
    private func persistChats() {
        do {
            let data = try JSONEncoder().encode(savedChats)
            try data.write(to: fileURL)
        } catch {
            print("Failed to save chat history: \(error)")
        }
    }
    
    private func loadChats() {
        do {
            let data = try Data(contentsOf: fileURL)
            savedChats = try JSONDecoder().decode([SavedChat].self, from: data)
        } catch {
            savedChats = []
        }
    }
}

