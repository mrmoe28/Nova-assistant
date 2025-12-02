import Foundation
import PDFKit
import UniformTypeIdentifiers

struct DocumentContent {
    let filename: String
    let text: String
    let pageCount: Int?
}

class DocumentService {
    static let shared = DocumentService()
    
    private init() {}
    
    /// Supported document types
    static var supportedTypes: [UTType] {
        [.pdf, .plainText, .rtf, .text]
    }
    
    /// Extract text from document data
    func extractText(from data: Data, filename: String) -> DocumentContent? {
        let ext = (filename as NSString).pathExtension.lowercased()
        
        switch ext {
        case "pdf":
            return extractFromPDF(data: data, filename: filename)
        case "txt", "text", "md", "markdown", "json", "xml", "html", "css", "js", "swift", "py":
            return extractFromText(data: data, filename: filename)
        case "rtf":
            return extractFromRTF(data: data, filename: filename)
        default:
            // Try as plain text
            return extractFromText(data: data, filename: filename)
        }
    }
    
    private func extractFromPDF(data: Data, filename: String) -> DocumentContent? {
        guard let document = PDFDocument(data: data) else { return nil }
        
        var fullText = ""
        let pageCount = document.pageCount
        
        for i in 0..<min(pageCount, 50) { // Limit to 50 pages
            if let page = document.page(at: i),
               let pageText = page.string {
                fullText += pageText + "\n\n"
            }
        }
        
        guard !fullText.isEmpty else { return nil }
        
        // Truncate if too long (keep first ~10000 chars)
        if fullText.count > 10000 {
            fullText = String(fullText.prefix(10000)) + "\n\n[Document truncated...]"
        }
        
        return DocumentContent(filename: filename, text: fullText, pageCount: pageCount)
    }
    
    private func extractFromText(data: Data, filename: String) -> DocumentContent? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        
        // Truncate if too long
        if text.count > 10000 {
            text = String(text.prefix(10000)) + "\n\n[Document truncated...]"
        }
        
        return DocumentContent(filename: filename, text: text, pageCount: nil)
    }
    
    private func extractFromRTF(data: Data, filename: String) -> DocumentContent? {
        guard let attributedString = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        ) else { return nil }
        
        var text = attributedString.string
        
        if text.count > 10000 {
            text = String(text.prefix(10000)) + "\n\n[Document truncated...]"
        }
        
        return DocumentContent(filename: filename, text: text, pageCount: nil)
    }
    
    /// Format document for AI context
    func formatForAI(_ content: DocumentContent) -> String {
        var formatted = "Document: \(content.filename)\n"
        if let pages = content.pageCount {
            formatted += "Pages: \(pages)\n"
        }
        formatted += "Content:\n\(content.text)"
        return formatted
    }
}

