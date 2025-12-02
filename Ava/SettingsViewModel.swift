import Foundation
import Observation

enum ConnectionStatus: Equatable {
    case unknown
    case checking
    case connected(modelCount: Int)
    case disconnected(String)
    
    var displayText: String {
        switch self {
        case .unknown:
            return "Not checked"
        case .checking:
            return "Checking..."
        case .connected(let count):
            return "Connected (\(count) model\(count == 1 ? "" : "s") available)"
        case .disconnected(let reason):
            return reason
        }
    }
}

// Ollama API response for listing models
struct OllamaTagsResponse: Codable {
    let models: [OllamaModelInfo]?
}

struct OllamaModelInfo: Codable {
    let name: String
    let size: Int64?
    let digest: String?
    
    var displayName: String {
        // Remove :latest suffix for cleaner display
        let base = name.replacingOccurrences(of: ":latest", with: "")
        return base
    }
    
    var sizeString: String {
        guard let size = size else { return "" }
        let gb = Double(size) / 1_000_000_000
        if gb >= 1 {
            return String(format: "%.1f GB", gb)
        } else {
            let mb = Double(size) / 1_000_000
            return String(format: "%.0f MB", mb)
        }
    }
}

@Observable
@MainActor
final class SettingsViewModel {
    var settings = AppSettings.shared
    var connectionStatus: ConnectionStatus = .unknown
    var customModelName: String = ""
    var customModelId: String = ""
    
    func checkConnection() async {
        connectionStatus = .checking
        
        // Build URL directly from current serverURL
        let urlString = settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines) + "/api/tags"
        guard let tagsURL = URL(string: urlString) else {
            connectionStatus = .disconnected("Invalid URL")
            return
        }
        
        var request = URLRequest(url: tagsURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            if let httpResponse = response as? HTTPURLResponse {
                if (200...299).contains(httpResponse.statusCode) {
                    // Try to parse the models list
                    if let tagsResponse = try? JSONDecoder().decode(OllamaTagsResponse.self, from: data),
                       let models = tagsResponse.models {
                        
                        // Replace available models with only installed ones
                        updateAvailableModels(from: models)
                        connectionStatus = .connected(modelCount: models.count)
                    } else {
                        connectionStatus = .connected(modelCount: 0)
                    }
                } else {
                    connectionStatus = .disconnected("Status: \(httpResponse.statusCode)")
                }
            }
        } catch let error as URLError {
            switch error.code {
            case .cannotConnectToHost, .cannotFindHost:
                connectionStatus = .disconnected("Cannot connect to Ollama")
            case .timedOut:
                connectionStatus = .disconnected("Connection timed out")
            case .notConnectedToInternet:
                connectionStatus = .disconnected("No internet connection")
            default:
                connectionStatus = .disconnected(error.localizedDescription)
            }
        } catch {
            connectionStatus = .disconnected(error.localizedDescription)
        }
    }
    
    private func updateAvailableModels(from ollamaModels: [OllamaModelInfo]) {
        // Replace with only installed models
        settings.availableModels = ollamaModels.map { model in
            LLMModel(
                id: model.name,
                name: model.displayName,
                description: model.sizeString
            )
        }
        
        // If current selection isn't in the list, select first available
        if !settings.availableModels.contains(where: { $0.id == settings.selectedModelId }),
           let firstModel = settings.availableModels.first {
            settings.selectedModelId = firstModel.id
        }
    }
    
    func addCustomModel() {
        let trimmedId = customModelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = customModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard !trimmedId.isEmpty, !trimmedName.isEmpty else { return }
        
        let newModel = LLMModel(id: trimmedId, name: trimmedName, description: "Custom")
        settings.availableModels.append(newModel)
        
        customModelId = ""
        customModelName = ""
    }
    
    func deleteModel(_ model: LLMModel) {
        settings.availableModels.removeAll { $0.id == model.id }
        
        if settings.selectedModelId == model.id,
           let firstModel = settings.availableModels.first {
            settings.selectedModelId = firstModel.id
        }
    }
}
