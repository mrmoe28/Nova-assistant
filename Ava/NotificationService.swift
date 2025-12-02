import Foundation
import UserNotifications
import AVFoundation

@Observable
final class NotificationService: NSObject {
    static let shared = NotificationService()
    
    var isAuthorized: Bool = false
    private let notificationCenter = UNUserNotificationCenter.current()
    private let speechService = SpeechService.shared
    
    private override init() {
        super.init()
        checkAuthorizationStatus()
        notificationCenter.delegate = self
    }
    
    private func checkAuthorizationStatus() {
        notificationCenter.getNotificationSettings { settings in
            DispatchQueue.main.async {
                self.isAuthorized = settings.authorizationStatus == .authorized
            }
        }
    }
    
    func requestAccess() async -> Bool {
        do {
            let granted = try await notificationCenter.requestAuthorization(options: [.alert, .sound, .badge, .criticalAlert])
            await MainActor.run {
                self.isAuthorized = granted
            }
            return granted
        } catch {
            print("Notification access error: \(error)")
            return false
        }
    }
    
    // MARK: - Schedule Notifications
    
    func scheduleNotification(
        title: String,
        body: String,
        date: Date,
        identifier: String? = nil,
        sound: UNNotificationSound = .default,
        speakAloud: Bool = true
    ) async -> Result<String, Error> {
        guard isAuthorized else {
            return .failure(NotificationError.notAuthorized)
        }
        
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound
        content.userInfo = ["speakAloud": speakAloud, "message": "\(title). \(body)"]
        
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        
        let id = identifier ?? UUID().uuidString
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        
        do {
            try await notificationCenter.add(request)
            return .success(id)
        } catch {
            return .failure(error)
        }
    }
    
    func scheduleRepeatingNotification(
        title: String,
        body: String,
        hour: Int,
        minute: Int,
        weekdays: [Int]? = nil, // 1 = Sunday, 7 = Saturday
        identifier: String? = nil
    ) async -> Result<String, Error> {
        guard isAuthorized else {
            return .failure(NotificationError.notAuthorized)
        }
        
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["speakAloud": true, "message": "\(title). \(body)"]
        
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        
        let id = identifier ?? UUID().uuidString
        
        if let weekdays = weekdays {
            // Create separate notifications for each weekday
            for (index, weekday) in weekdays.enumerated() {
                var dayComponents = components
                dayComponents.weekday = weekday
                
                let trigger = UNCalendarNotificationTrigger(dateMatching: dayComponents, repeats: true)
                let request = UNNotificationRequest(identifier: "\(id)_\(index)", content: content, trigger: trigger)
                
                do {
                    try await notificationCenter.add(request)
                } catch {
                    return .failure(error)
                }
            }
        } else {
            // Daily notification
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
            
            do {
                try await notificationCenter.add(request)
            } catch {
                return .failure(error)
            }
        }
        
        return .success(id)
    }
    
    func scheduleTimerNotification(
        title: String,
        body: String,
        seconds: TimeInterval,
        identifier: String? = nil
    ) async -> Result<String, Error> {
        guard isAuthorized else {
            return .failure(NotificationError.notAuthorized)
        }
        
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = UNNotificationSound.defaultCritical
        content.userInfo = ["speakAloud": true, "message": "\(title). \(body)"]
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        
        let id = identifier ?? UUID().uuidString
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        
        do {
            try await notificationCenter.add(request)
            return .success(id)
        } catch {
            return .failure(error)
        }
    }
    
    // MARK: - Immediate Alerts
    
    func speakReminder(_ message: String) {
        speechService.speak(message, priority: .high)
    }
    
    func alertWithSpeech(title: String, body: String) async {
        // Send notification
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = UNNotificationSound.defaultCritical
        
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil // Immediate
        )
        
        try? await notificationCenter.add(request)
        
        // Speak it
        speechService.speak("\(title). \(body)", priority: .high)
    }
    
    // MARK: - Cancel Notifications
    
    func cancelNotification(identifier: String) {
        notificationCenter.removePendingNotificationRequests(withIdentifiers: [identifier])
    }
    
    func cancelAllNotifications() {
        notificationCenter.removeAllPendingNotificationRequests()
    }
    
    func getPendingNotifications() async -> [UNNotificationRequest] {
        return await notificationCenter.pendingNotificationRequests()
    }
    
    // MARK: - Errors
    
    enum NotificationError: Error, LocalizedError {
        case notAuthorized
        
        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Notification permissions not granted"
            }
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension NotificationService: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Speak the notification if app is in foreground
        if let speakAloud = notification.request.content.userInfo["speakAloud"] as? Bool,
           speakAloud,
           let message = notification.request.content.userInfo["message"] as? String {
            speechService.speak(message, priority: .high)
        }
        
        return [.banner, .sound, .badge]
    }
    
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        // Handle notification tap
        let userInfo = response.notification.request.content.userInfo
        
        if let speakAloud = userInfo["speakAloud"] as? Bool,
           speakAloud,
           let message = userInfo["message"] as? String {
            speechService.speak(message, priority: .high)
        }
    }
}

