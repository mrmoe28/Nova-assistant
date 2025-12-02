import Foundation

/// Abstraction over any LLM backend (local or remote).
protocol LLMClient {
    /// Send the full conversation and receive a stream of text chunks.
    func send(messages: [Message]) async throws -> AsyncStream<String>
}

