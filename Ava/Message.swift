import Foundation
import SwiftUI

enum MessageRole: String, Codable {
    case user
    case assistant
    case system
}

enum AttachmentType {
    case image
    case document
    case searchResults
}

struct Attachment: Identifiable, Equatable {
    let id = UUID()
    let type: AttachmentType
    let data: Data?
    let filename: String?
    let extractedText: String?
    let searchResults: [SearchResultData]?
    
    static func == (lhs: Attachment, rhs: Attachment) -> Bool {
        lhs.id == rhs.id
    }
    
    static func image(data: Data, ocrText: String? = nil) -> Attachment {
        Attachment(type: .image, data: data, filename: nil, extractedText: ocrText, searchResults: nil)
    }
    
    static func document(data: Data, filename: String, text: String) -> Attachment {
        Attachment(type: .document, data: data, filename: filename, extractedText: text, searchResults: nil)
    }
    
    static func search(results: [SearchResultData]) -> Attachment {
        Attachment(type: .searchResults, data: nil, filename: nil, extractedText: nil, searchResults: results)
    }
}

struct SearchResultData: Equatable {
    let title: String
    let snippet: String
    let url: String
    let imageURL: String?
    let price: String?
    let source: String
    
    init(title: String, snippet: String, url: String, imageURL: String? = nil, price: String? = nil, source: String = "") {
        self.title = title
        self.snippet = snippet
        self.url = url
        self.imageURL = imageURL
        self.price = price
        self.source = source
    }
}

struct Message: Identifiable, Equatable {
    let id: UUID
    let role: MessageRole
    var content: String
    let timestamp: Date
    var attachment: Attachment?
    
    init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        timestamp: Date = Date(),
        attachment: Attachment? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.attachment = attachment
    }
    
    var hasImage: Bool {
        attachment?.type == .image && attachment?.data != nil
    }
    
    var hasDocument: Bool {
        attachment?.type == .document
    }
    
    var hasSearchResults: Bool {
        attachment?.type == .searchResults
    }
    
    var uiImage: UIImage? {
        guard let data = attachment?.data else { return nil }
        return UIImage(data: data)
    }
    
    var imageData: Data? {
        guard attachment?.type == .image else { return nil }
        return attachment?.data
    }
}
