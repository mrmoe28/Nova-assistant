import Foundation

/// HTTP client for Ollama's chat API with image support
final class HTTPLLMClient: LLMClient {

    struct OllamaRequest: Codable {
        let model: String
        let messages: [OllamaMessage]
        let stream: Bool
    }
    
    struct OllamaMessage: Codable {
        let role: String
        let content: String
        let images: [String]?
    }
    
    struct OllamaResponse: Codable {
        let model: String?
        let message: OllamaResponseMessage?
        let done: Bool?
        let error: String?
    }
    
    struct OllamaResponseMessage: Codable {
        let role: String
        let content: String
    }

    private let settings: AppSettings
    private let urlSession: URLSession

    init(settings: AppSettings = .shared, urlSession: URLSession = .shared) {
        self.settings = settings
        self.urlSession = urlSession
    }

    func send(messages: [Message]) async throws -> AsyncStream<String> {
        guard let endpointURL = settings.chatEndpointURL else {
            return AsyncStream { continuation in
                continuation.yield("Error: Invalid server URL. Check Settings.")
                continuation.finish()
            }
        }
        
        let ollamaMessages = messages.map { msg -> OllamaMessage in
            var images: [String]? = nil
            
            // Get image data from attachment
            if let imageData = msg.imageData {
                images = [imageData.base64EncodedString()]
            }
            
            return OllamaMessage(
                role: msg.role.rawValue,
                content: msg.content,
                images: images
            )
        }
        
        let ollamaRequest = OllamaRequest(
            model: settings.selectedModelId,
            messages: ollamaMessages,
            stream: false
        )

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 180
        
        if !settings.apiKey.isEmpty {
            request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        }

        request.httpBody = try JSONEncoder().encode(ollamaRequest)

        return AsyncStream { continuation in
            Task {
                do {
                    let (data, response) = try await urlSession.data(for: request)
                    
                    if let httpResponse = response as? HTTPURLResponse,
                       !(200...299).contains(httpResponse.statusCode) {
                        if let errorResponse = try? JSONDecoder().decode(OllamaResponse.self, from: data),
                           let errorMsg = errorResponse.error {
                            continuation.yield("Error: \(errorMsg)")
                        } else {
                            continuation.yield("Error: Server returned status \(httpResponse.statusCode)")
                        }
                        continuation.finish()
                        return
                    }

                    if let ollamaResponse = try? JSONDecoder().decode(OllamaResponse.self, from: data) {
                        if let error = ollamaResponse.error {
                            continuation.yield("Error: \(error)")
                        } else if let message = ollamaResponse.message {
                            continuation.yield(message.content)
                        } else {
                            continuation.yield("Error: Empty response")
                        }
                    } else if let text = String(data: data, encoding: .utf8) {
                        continuation.yield(text)
                    }
                    continuation.finish()
                } catch let error as URLError {
                    switch error.code {
                    case .cannotConnectToHost:
                        continuation.yield("Error: Cannot connect to Ollama.")
                    case .timedOut:
                        continuation.yield("Error: Request timed out.")
                    default:
                        continuation.yield("Error: \(error.localizedDescription)")
                    }
                    continuation.finish()
                } catch {
                    continuation.yield("Error: \(error.localizedDescription)")
                    continuation.finish()
                }
            }
        }
    }
}
