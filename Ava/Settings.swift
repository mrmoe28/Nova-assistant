import Foundation

struct LLMModel: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let description: String
}

@Observable
final class AppSettings {
    static let shared = AppSettings()
    
    var serverURL: String {
        didSet { save() }
    }
    
    var selectedModelId: String {
        didSet { save() }
    }
    
    var availableModels: [LLMModel] = [] {
        didSet { save() }
    }
    
    var apiKey: String {
        didSet { save() }
    }
    
    private let defaults = UserDefaults.standard
    
    private init() {
        self.serverURL = defaults.string(forKey: "serverURL") ?? "http://localhost:11434"
        self.selectedModelId = defaults.string(forKey: "selectedModelId") ?? ""
        self.apiKey = defaults.string(forKey: "apiKey") ?? ""
        
        if let data = defaults.data(forKey: "availableModels"),
           let models = try? JSONDecoder().decode([LLMModel].self, from: data) {
            self.availableModels = models
        }
    }
    
    private func save() {
        defaults.set(serverURL, forKey: "serverURL")
        defaults.set(selectedModelId, forKey: "selectedModelId")
        defaults.set(apiKey, forKey: "apiKey")
        
        if let data = try? JSONEncoder().encode(availableModels) {
            defaults.set(data, forKey: "availableModels")
        }
    }
    
    var selectedModel: LLMModel? {
        availableModels.first { $0.id == selectedModelId }
    }
    
    /// Ollama chat endpoint
    var chatEndpointURL: URL? {
        URL(string: serverURL + "/api/chat")
    }
    
    /// Ollama tags endpoint (to list available models)
    var tagsEndpointURL: URL? {
        URL(string: serverURL + "/api/tags")
    }
}
