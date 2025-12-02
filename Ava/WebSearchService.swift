import Foundation

struct SearchResult: Identifiable {
    let id = UUID()
    let title: String
    let snippet: String
    let url: String
    let imageURL: String?
    let price: String?
    let source: String
}

struct ImageSearchResult: Identifiable {
    let id = UUID()
    let imageURL: String
    let thumbnailURL: String
    let sourceURL: String
    let title: String
}

actor WebSearchService {
    static let shared = WebSearchService()
    
    private init() {}
    
    // MARK: - Read URL/Article
    
    func readURL(_ urlString: String) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            // Check content type
            if let httpResponse = response as? HTTPURLResponse,
               let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type"),
               !contentType.contains("text/html") && !contentType.contains("text/plain") {
                return nil
            }
            
            guard let html = String(data: data, encoding: .utf8) else { return nil }
            return extractArticleContent(from: html)
        } catch {
            print("Error reading URL: \(error)")
            return nil
        }
    }
    
    private func extractArticleContent(from html: String) -> String {
        var content = html
        
        // Remove scripts and styles
        content = content.replacingOccurrences(
            of: #"<script[^>]*>[\s\S]*?</script>"#,
            with: "",
            options: .regularExpression
        )
        content = content.replacingOccurrences(
            of: #"<style[^>]*>[\s\S]*?</style>"#,
            with: "",
            options: .regularExpression
        )
        content = content.replacingOccurrences(
            of: #"<nav[^>]*>[\s\S]*?</nav>"#,
            with: "",
            options: .regularExpression
        )
        content = content.replacingOccurrences(
            of: #"<header[^>]*>[\s\S]*?</header>"#,
            with: "",
            options: .regularExpression
        )
        content = content.replacingOccurrences(
            of: #"<footer[^>]*>[\s\S]*?</footer>"#,
            with: "",
            options: .regularExpression
        )
        
        // Try to extract article or main content
        if let articleMatch = content.range(of: #"<article[^>]*>([\s\S]*?)</article>"#, options: .regularExpression) {
            content = String(content[articleMatch])
        } else if let mainMatch = content.range(of: #"<main[^>]*>([\s\S]*?)</main>"#, options: .regularExpression) {
            content = String(content[mainMatch])
        }
        
        // Extract title
        var title = ""
        if let titleMatch = html.range(of: #"<title[^>]*>([^<]+)</title>"#, options: .regularExpression) {
            let titleHTML = String(html[titleMatch])
            title = titleHTML.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        }
        
        // Remove all HTML tags
        content = content.replacingOccurrences(
            of: #"<[^>]+>"#,
            with: " ",
            options: .regularExpression
        )
        
        // Decode HTML entities
        content = decodeHTMLEntities(content)
        
        // Clean up whitespace
        content = content.replacingOccurrences(
            of: #"\s{2,}"#,
            with: " ",
            options: .regularExpression
        )
        content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Limit content length
        let maxLength = 4000
        if content.count > maxLength {
            content = String(content.prefix(maxLength)) + "..."
        }
        
        if !title.isEmpty {
            return "Title: \(title)\n\nContent:\n\(content)"
        }
        return content
    }
    
    // MARK: - Web Search
    
    func search(query: String, maxResults: Int = 5) async -> [SearchResult] {
        // Try DuckDuckGo HTML search
        let results = await searchDuckDuckGo(query: query, maxResults: maxResults)
        if !results.isEmpty {
            return results
        }
        return []
    }
    
    private func searchDuckDuckGo(query: String, maxResults: Int) async -> [SearchResult] {
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let urlString = "https://html.duckduckgo.com/html/?q=\(encodedQuery)"
        
        guard let url = URL(string: urlString) else { return [] }
        
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let html = String(data: data, encoding: .utf8) else { return [] }
            return parseDuckDuckGoResults(html: html, maxResults: maxResults)
        } catch {
            print("Search error: \(error)")
            return []
        }
    }
    
    private func parseDuckDuckGoResults(html: String, maxResults: Int) -> [SearchResult] {
        var results: [SearchResult] = []
        
        // Pattern for result blocks
        let resultBlockPattern = #"<div class="result[^"]*"[^>]*>[\s\S]*?</div>\s*</div>"#
        
        guard let blockRegex = try? NSRegularExpression(pattern: resultBlockPattern, options: []) else {
            return parseSimpleResults(html: html, maxResults: maxResults)
        }
        
        let range = NSRange(html.startIndex..., in: html)
        let matches = blockRegex.matches(in: html, options: [], range: range)
        
        for match in matches.prefix(maxResults) {
            guard let matchRange = Range(match.range, in: html) else { continue }
            let block = String(html[matchRange])
            
            // Extract URL
            var url = ""
            if let urlMatch = block.range(of: #"href="([^"]+)""#, options: .regularExpression) {
                url = String(block[urlMatch])
                    .replacingOccurrences(of: "href=\"", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                
                // DuckDuckGo wraps URLs
                if let actualURL = url.components(separatedBy: "uddg=").last?.removingPercentEncoding {
                    url = actualURL.components(separatedBy: "&").first ?? url
                }
            }
            
            // Extract title
            var title = ""
            if let titleMatch = block.range(of: #"class="result__a"[^>]*>([^<]+)<"#, options: .regularExpression) {
                title = String(block[titleMatch])
                    .replacingOccurrences(of: #"class="result__a"[^>]*>"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: "<", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            
            // Extract snippet
            var snippet = ""
            if let snippetMatch = block.range(of: #"class="result__snippet"[^>]*>([^<]+)"#, options: .regularExpression) {
                snippet = String(block[snippetMatch])
                    .replacingOccurrences(of: #"class="result__snippet"[^>]*>"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            
            // Extract price if present
            var price: String? = nil
            let pricePattern = #"\$[\d,]+\.?\d*|\d+\.?\d*\s*(USD|EUR|GBP)"#
            if let priceMatch = snippet.range(of: pricePattern, options: .regularExpression) {
                price = String(snippet[priceMatch])
            }
            
            // Get source domain
            let source = URL(string: url)?.host ?? ""
            
            if !title.isEmpty && !url.isEmpty {
                results.append(SearchResult(
                    title: decodeHTMLEntities(title),
                    snippet: decodeHTMLEntities(snippet),
                    url: url,
                    imageURL: nil,
                    price: price,
                    source: source
                ))
            }
        }
        
        if results.isEmpty {
            return parseSimpleResults(html: html, maxResults: maxResults)
        }
        
        return results
    }
    
    private func parseSimpleResults(html: String, maxResults: Int) -> [SearchResult] {
        var results: [SearchResult] = []
        
        // Simpler fallback pattern
        let pattern = #"<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>([^<]+)</a>"#
        
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return []
        }
        
        let range = NSRange(html.startIndex..., in: html)
        let matches = regex.matches(in: html, options: [], range: range)
        
        for match in matches.prefix(maxResults) {
            guard match.numberOfRanges >= 3,
                  let urlRange = Range(match.range(at: 1), in: html),
                  let titleRange = Range(match.range(at: 2), in: html) else { continue }
            
            var url = String(html[urlRange])
            let title = String(html[titleRange])
            
            // Extract actual URL from DuckDuckGo redirect
            if let actualURL = url.components(separatedBy: "uddg=").last?.removingPercentEncoding {
                url = actualURL.components(separatedBy: "&").first ?? url
            }
            
            let source = URL(string: url)?.host ?? ""
            
            results.append(SearchResult(
                title: decodeHTMLEntities(title),
                snippet: "",
                url: url,
                imageURL: nil,
                price: nil,
                source: source
            ))
        }
        
        return results
    }
    
    // MARK: - Image Search
    
    func searchImages(query: String, maxResults: Int = 6) async -> [ImageSearchResult] {
        // Image search requires JavaScript rendering which isn't available
        // Return empty for now - images come from regular search results
        _ = query // Suppress unused parameter warning
        _ = maxResults
        return []
    }
    
    // MARK: - Product Search
    
    func searchProducts(query: String, maxResults: Int = 5) async -> [SearchResult] {
        // Add shopping keywords to query
        let shoppingQuery = "\(query) price buy"
        return await search(query: shoppingQuery, maxResults: maxResults)
    }
    
    // MARK: - Helpers
    
    nonisolated func formatResultsForAI(_ results: [SearchResult]) -> String {
        guard !results.isEmpty else {
            return "No search results found."
        }
        
        var formatted = "Web search results:\n\n"
        for (index, result) in results.enumerated() {
            formatted += "[\(index + 1)] \(result.title)\n"
            if !result.snippet.isEmpty {
                formatted += "\(result.snippet)\n"
            }
            if let price = result.price {
                formatted += "Price: \(price)\n"
            }
            formatted += "Source: \(result.source)\n"
            formatted += "URL: \(result.url)\n\n"
        }
        return formatted
    }
    
    private func decodeHTMLEntities(_ string: String) -> String {
        var result = string
        let entities = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&#x27;", "'"),
            ("&apos;", "'"),
            ("&#x2F;", "/"),
            ("&mdash;", "—"),
            ("&ndash;", "–")
        ]
        
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        
        // Handle numeric entities
        result = result.replacingOccurrences(
            of: "&#(\\d+);",
            with: "",
            options: .regularExpression
        )
        
        return result
    }
}
