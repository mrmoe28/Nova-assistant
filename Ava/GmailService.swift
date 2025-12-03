import Foundation
import AuthenticationServices

struct GmailMessage: Identifiable {
    let id: String
    let threadId: String
    let from: String
    let to: String
    let subject: String
    let snippet: String
    let body: String
    let date: Date
    let isUnread: Bool
    let labels: [String]
}

struct GmailThread: Identifiable {
    let id: String
    let snippet: String
    let messageCount: Int
    let messages: [GmailMessage]
}

@Observable
@MainActor
final class GmailService: NSObject {
    static let shared = GmailService()
    
    // OAuth Configuration
    private let clientId = "1003240424954-2t6amco8smpm7nk3puaii8q1apd35f27.apps.googleusercontent.com"
    private let redirectUri = "com.googleusercontent.apps.1003240424954-2t6amco8smpm7nk3puaii8q1apd35f27:/oauth2callback"
    private let scopes = [
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/gmail.send",
        "https://www.googleapis.com/auth/gmail.modify"
    ].joined(separator: " ")
    
    // State
    var isAuthenticated: Bool = false
    var userEmail: String = ""
    var isLoading: Bool = false
    var recentEmails: [GmailMessage] = []
    var unreadCount: Int = 0
    
    // Tokens
    private var accessToken: String? {
        didSet {
            if let token = accessToken {
                KeychainHelper.save(key: "gmail_access_token", value: token)
            } else {
                KeychainHelper.delete(key: "gmail_access_token")
            }
        }
    }
    private var refreshToken: String? {
        didSet {
            if let token = refreshToken {
                KeychainHelper.save(key: "gmail_refresh_token", value: token)
            } else {
                KeychainHelper.delete(key: "gmail_refresh_token")
            }
        }
    }
    private var tokenExpiry: Date?
    
    private var webAuthSession: ASWebAuthenticationSession?
    
    private override init() {
        super.init()
        loadSavedTokens()
    }
    
    // MARK: - Token Management
    
    private func loadSavedTokens() {
        accessToken = KeychainHelper.load(key: "gmail_access_token")
        refreshToken = KeychainHelper.load(key: "gmail_refresh_token")
        userEmail = UserDefaults.standard.string(forKey: "gmail_user_email") ?? ""
        
        if accessToken != nil {
            isAuthenticated = true
            Task {
                await refreshAccessTokenIfNeeded()
                await fetchUnreadCount()
            }
        }
    }
    
    // MARK: - OAuth Authentication
    
    func signIn() async -> Bool {
        let authURL = buildAuthURL()
        
        return await withCheckedContinuation { continuation in
            webAuthSession = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: "com.googleusercontent.apps.1003240424954-2t6amco8smpm7nk3puaii8q1apd35f27"
            ) { [weak self] callbackURL, error in
                guard let self = self else {
                    continuation.resume(returning: false)
                    return
                }
                
                if let error = error {
                    print("OAuth error: \(error.localizedDescription)")
                    continuation.resume(returning: false)
                    return
                }
                
                guard let callbackURL = callbackURL,
                      let code = self.extractCode(from: callbackURL) else {
                    continuation.resume(returning: false)
                    return
                }
                
                Task {
                    let success = await self.exchangeCodeForTokens(code: code)
                    if success {
                        await self.fetchUserProfile()
                        await self.fetchUnreadCount()
                    }
                    continuation.resume(returning: success)
                }
            }
            
            webAuthSession?.presentationContextProvider = self
            webAuthSession?.prefersEphemeralWebBrowserSession = false
            webAuthSession?.start()
        }
    }
    
    func signOut() {
        accessToken = nil
        refreshToken = nil
        tokenExpiry = nil
        isAuthenticated = false
        userEmail = ""
        recentEmails = []
        unreadCount = 0
        UserDefaults.standard.removeObject(forKey: "gmail_user_email")
    }
    
    private func buildAuthURL() -> URL {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent")
        ]
        return components.url!
    }
    
    private func extractCode(from url: URL) -> String? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        return components?.queryItems?.first(where: { $0.name == "code" })?.value
    }
    
    private func exchangeCodeForTokens(code: String) async -> Bool {
        let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
        
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        
        let body = [
            "code": code,
            "client_id": clientId,
            "redirect_uri": redirectUri,
            "grant_type": "authorization_code"
        ]
        request.httpBody = body.map { "\($0.key)=\($0.value)" }.joined(separator: "&").data(using: .utf8)
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(TokenResponse.self, from: data)
            
            accessToken = response.access_token
            refreshToken = response.refresh_token ?? refreshToken
            tokenExpiry = Date().addingTimeInterval(TimeInterval(response.expires_in))
            isAuthenticated = true
            
            return true
        } catch {
            print("Token exchange error: \(error)")
            return false
        }
    }
    
    private func refreshAccessTokenIfNeeded() async {
        guard let refreshToken = refreshToken else { return }
        
        if let expiry = tokenExpiry, expiry > Date().addingTimeInterval(300) {
            return // Token still valid for at least 5 minutes
        }
        
        let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
        
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        
        let body = [
            "refresh_token": refreshToken,
            "client_id": clientId,
            "grant_type": "refresh_token"
        ]
        request.httpBody = body.map { "\($0.key)=\($0.value)" }.joined(separator: "&").data(using: .utf8)
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(TokenResponse.self, from: data)
            
            accessToken = response.access_token
            tokenExpiry = Date().addingTimeInterval(TimeInterval(response.expires_in))
        } catch {
            print("Token refresh error: \(error)")
            signOut()
        }
    }
    
    // MARK: - Gmail API Calls
    
    private func fetchUserProfile() async {
        guard let token = accessToken else { return }
        
        let url = URL(string: "https://www.googleapis.com/gmail/v1/users/me/profile")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let profile = try JSONDecoder().decode(GmailProfile.self, from: data)
            userEmail = profile.emailAddress
            UserDefaults.standard.set(userEmail, forKey: "gmail_user_email")
        } catch {
            print("Profile fetch error: \(error)")
        }
    }
    
    func fetchUnreadCount() async {
        guard let token = accessToken else { return }
        await refreshAccessTokenIfNeeded()
        
        let url = URL(string: "https://www.googleapis.com/gmail/v1/users/me/messages?q=is:unread&maxResults=1")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(MessageListResponse.self, from: data)
            unreadCount = response.resultSizeEstimate ?? 0
        } catch {
            print("Unread count error: \(error)")
        }
    }
    
    func fetchRecentEmails(maxResults: Int = 10) async -> [GmailMessage] {
        guard let token = accessToken else { return [] }
        await refreshAccessTokenIfNeeded()
        
        isLoading = true
        defer { isLoading = false }
        
        let url = URL(string: "https://www.googleapis.com/gmail/v1/users/me/messages?maxResults=\(maxResults)")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(MessageListResponse.self, from: data)
            
            var messages: [GmailMessage] = []
            for messageRef in response.messages ?? [] {
                if let message = await fetchMessage(id: messageRef.id) {
                    messages.append(message)
                }
            }
            
            recentEmails = messages
            return messages
        } catch {
            print("Fetch emails error: \(error)")
            return []
        }
    }
    
    func fetchMessage(id: String) async -> GmailMessage? {
        guard let token = accessToken else { return nil }
        
        let url = URL(string: "https://www.googleapis.com/gmail/v1/users/me/messages/\(id)?format=full")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(MessageResponse.self, from: data)
            return parseMessage(response)
        } catch {
            print("Fetch message error: \(error)")
            return nil
        }
    }
    
    func searchEmails(query: String, maxResults: Int = 10) async -> [GmailMessage] {
        guard let token = accessToken else { return [] }
        await refreshAccessTokenIfNeeded()
        
        isLoading = true
        defer { isLoading = false }
        
        let encodedQuery = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let url = URL(string: "https://www.googleapis.com/gmail/v1/users/me/messages?q=\(encodedQuery)&maxResults=\(maxResults)")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            let response = try JSONDecoder().decode(MessageListResponse.self, from: data)
            
            var messages: [GmailMessage] = []
            for messageRef in response.messages ?? [] {
                if let message = await fetchMessage(id: messageRef.id) {
                    messages.append(message)
                }
            }
            
            return messages
        } catch {
            print("Search emails error: \(error)")
            return []
        }
    }
    
    func sendEmail(to: String, subject: String, body: String) async -> Result<String, Error> {
        guard let token = accessToken else {
            return .failure(GmailError.notAuthenticated)
        }
        await refreshAccessTokenIfNeeded()
        
        // Build RFC 2822 email
        let email = [
            "To: \(to)",
            "Subject: \(subject)",
            "Content-Type: text/plain; charset=utf-8",
            "",
            body
        ].joined(separator: "\r\n")
        
        guard let emailData = email.data(using: .utf8) else {
            return .failure(GmailError.encodingError)
        }
        
        let base64Email = emailData.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        
        let url = URL(string: "https://www.googleapis.com/gmail/v1/users/me/messages/send")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["raw": base64Email])
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 {
                let sendResponse = try JSONDecoder().decode(SendResponse.self, from: data)
                return .success(sendResponse.id)
            } else {
                let errorStr = String(data: data, encoding: .utf8) ?? "Unknown error"
                return .failure(GmailError.sendFailed(errorStr))
            }
        } catch {
            return .failure(error)
        }
    }
    
    func markAsRead(messageId: String) async -> Bool {
        guard let token = accessToken else { return false }
        
        let url = URL(string: "https://www.googleapis.com/gmail/v1/users/me/messages/\(messageId)/modify")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["removeLabelIds": ["UNREAD"]])
        
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }
    
    // MARK: - Helper Methods
    
    private func parseMessage(_ response: MessageResponse) -> GmailMessage {
        let headers = response.payload?.headers ?? []
        
        let from = headers.first(where: { $0.name == "From" })?.value ?? ""
        let to = headers.first(where: { $0.name == "To" })?.value ?? ""
        let subject = headers.first(where: { $0.name == "Subject" })?.value ?? "(No Subject)"
        let dateStr = headers.first(where: { $0.name == "Date" })?.value ?? ""
        
        let date = parseEmailDate(dateStr) ?? Date()
        let isUnread = response.labelIds?.contains("UNREAD") ?? false
        
        // Extract body
        var body = ""
        if let parts = response.payload?.parts {
            for part in parts {
                if part.mimeType == "text/plain", let data = part.body?.data {
                    body = decodeBase64(data)
                    break
                }
            }
        } else if let data = response.payload?.body?.data {
            body = decodeBase64(data)
        }
        
        return GmailMessage(
            id: response.id,
            threadId: response.threadId,
            from: from,
            to: to,
            subject: subject,
            snippet: response.snippet ?? "",
            body: body,
            date: date,
            isUnread: isUnread,
            labels: response.labelIds ?? []
        )
    }
    
    private func parseEmailDate(_ dateStr: String) -> Date? {
        let formatters = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss z"
        ]
        
        for format in formatters {
            let formatter = DateFormatter()
            formatter.dateFormat = format
            formatter.locale = Locale(identifier: "en_US_POSIX")
            if let date = formatter.date(from: dateStr) {
                return date
            }
        }
        return nil
    }
    
    private func decodeBase64(_ string: String) -> String {
        let base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        
        // Add padding if needed
        let paddedLength = ((base64.count + 3) / 4) * 4
        let padded = base64.padding(toLength: paddedLength, withPad: "=", startingAt: 0)
        
        guard let data = Data(base64Encoded: padded) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    
    func formatEmailsForAI(_ emails: [GmailMessage]) -> String {
        guard !emails.isEmpty else { return "No emails found." }
        
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        
        var result = "Recent emails (\(emails.count)):\n\n"
        
        for email in emails.prefix(5) {
            let unreadMarker = email.isUnread ? "📬 " : ""
            result += "\(unreadMarker)From: \(email.from)\n"
            result += "Subject: \(email.subject)\n"
            result += "Date: \(formatter.string(from: email.date))\n"
            result += "Preview: \(email.snippet.prefix(100))...\n\n"
        }
        
        return result
    }
    
    // MARK: - Errors
    
    enum GmailError: Error, LocalizedError {
        case notAuthenticated
        case encodingError
        case sendFailed(String)
        
        var errorDescription: String? {
            switch self {
            case .notAuthenticated:
                return "Not signed in to Gmail"
            case .encodingError:
                return "Failed to encode email"
            case .sendFailed(let reason):
                return "Failed to send email: \(reason)"
            }
        }
    }
}

// MARK: - ASWebAuthenticationPresentationContextProviding

extension GmailService: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // Safely access main actor isolated properties from nonisolated context
        if Thread.isMainThread {
            // We're on main thread, safe to access directly
            let scenes = UIApplication.shared.connectedScenes
            let windowScene = scenes.first as? UIWindowScene
            let window = windowScene?.windows.first { $0.isKeyWindow }
            return window ?? ASPresentationAnchor()
        } else {
            // Dispatch to main thread synchronously
            return DispatchQueue.main.sync {
                let scenes = UIApplication.shared.connectedScenes
                let windowScene = scenes.first as? UIWindowScene
                let window = windowScene?.windows.first { $0.isKeyWindow }
                return window ?? ASPresentationAnchor()
            }
        }
    }
}

// MARK: - API Response Types

private struct TokenResponse: Codable {
    let access_token: String
    let expires_in: Int
    let refresh_token: String?
    let token_type: String
}

private struct GmailProfile: Codable {
    let emailAddress: String
    let messagesTotal: Int?
    let threadsTotal: Int?
}

private struct MessageListResponse: Codable {
    let messages: [MessageRef]?
    let nextPageToken: String?
    let resultSizeEstimate: Int?
}

private struct MessageRef: Codable {
    let id: String
    let threadId: String
}

private struct MessageResponse: Codable {
    let id: String
    let threadId: String
    let labelIds: [String]?
    let snippet: String?
    let payload: PayloadPart?
}

private struct PayloadPart: Codable {
    let mimeType: String?
    let headers: [Header]?
    let body: BodyData?
    let parts: [PayloadPart]?
}

private struct Header: Codable {
    let name: String
    let value: String
}

private struct BodyData: Codable {
    let size: Int?
    let data: String?
}

private struct SendResponse: Codable {
    let id: String
    let threadId: String
    let labelIds: [String]?
}

// MARK: - Keychain Helper

private enum KeychainHelper {
    static func save(key: String, value: String) {
        guard let data = value.data(using: .utf8) else { return }
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecValueData as String: data
        ]
        
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }
    
    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        guard status == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        
        return string
    }
    
    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

