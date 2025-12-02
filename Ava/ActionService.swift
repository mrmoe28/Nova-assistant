import Foundation
import UIKit
import EventKit
import MessageUI

enum ActionResult {
    case success(String)
    case failure(String)
    case requiresConfirmation(ActionRequest)
}

struct ActionRequest: Identifiable {
    let id = UUID()
    let type: ActionType
    let description: String
    let execute: () async -> ActionResult
}

enum ActionType {
    case sendMessage
    case makeCall
    case createEvent
    case sendEmail
    case createReminder
    case setAlarm
}

@Observable
@MainActor
final class ActionService {
    static let shared = ActionService()
    
    var pendingAction: ActionRequest? = nil
    var lastResult: String? = nil
    
    private let contactsService = ContactsService.shared
    private let calendarService = CalendarService.shared
    private let eventStore = EKEventStore()
    
    private init() {}
    
    // MARK: - Message Actions
    
    func sendMessage(to contactName: String, message: String) -> ActionResult {
        guard let contact = contactsService.findContact(name: contactName) else {
            return .failure("Could not find contact named '\(contactName)'")
        }
        
        guard let phone = contact.primaryPhone else {
            return .failure("\(contact.fullName) doesn't have a phone number")
        }
        
        // Create SMS URL
        let cleanPhone = phone.replacingOccurrences(of: "[^0-9+]", with: "", options: .regularExpression)
        let encodedMessage = message.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? message
        
        guard let url = URL(string: "sms:\(cleanPhone)&body=\(encodedMessage)") else {
            return .failure("Could not create message URL")
        }
        
        UIApplication.shared.open(url)
        return .success("Opening Messages to send to \(contact.fullName)")
    }
    
    func sendMessage(toPhone phone: String, message: String) -> ActionResult {
        let cleanPhone = phone.replacingOccurrences(of: "[^0-9+]", with: "", options: .regularExpression)
        let encodedMessage = message.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? message
        
        guard let url = URL(string: "sms:\(cleanPhone)&body=\(encodedMessage)") else {
            return .failure("Could not create message URL")
        }
        
        UIApplication.shared.open(url)
        return .success("Opening Messages to \(phone)")
    }
    
    // MARK: - Call Actions
    
    func makeCall(to contactName: String) -> ActionResult {
        guard let contact = contactsService.findContact(name: contactName) else {
            return .failure("Could not find contact named '\(contactName)'")
        }
        
        guard let phone = contact.primaryPhone else {
            return .failure("\(contact.fullName) doesn't have a phone number")
        }
        
        let cleanPhone = phone.replacingOccurrences(of: "[^0-9+]", with: "", options: .regularExpression)
        
        guard let url = URL(string: "tel:\(cleanPhone)") else {
            return .failure("Could not create call URL")
        }
        
        UIApplication.shared.open(url)
        return .success("Calling \(contact.fullName)")
    }
    
    func makeCall(toPhone phone: String) -> ActionResult {
        let cleanPhone = phone.replacingOccurrences(of: "[^0-9+]", with: "", options: .regularExpression)
        
        guard let url = URL(string: "tel:\(cleanPhone)") else {
            return .failure("Could not create call URL")
        }
        
        UIApplication.shared.open(url)
        return .success("Calling \(phone)")
    }
    
    // MARK: - Email Actions
    
    func sendEmail(to contactName: String, subject: String, body: String) -> ActionResult {
        guard let contact = contactsService.findContact(name: contactName) else {
            return .failure("Could not find contact named '\(contactName)'")
        }
        
        guard let email = contact.primaryEmail else {
            return .failure("\(contact.fullName) doesn't have an email address")
        }
        
        return sendEmail(toAddress: email, subject: subject, body: body)
    }
    
    func sendEmail(toAddress email: String, subject: String, body: String) -> ActionResult {
        let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? subject
        let encodedBody = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? body
        
        guard let url = URL(string: "mailto:\(email)?subject=\(encodedSubject)&body=\(encodedBody)") else {
            return .failure("Could not create email URL")
        }
        
        UIApplication.shared.open(url)
        return .success("Opening Mail to send to \(email)")
    }
    
    // MARK: - Calendar Actions
    
    func createEvent(
        title: String,
        startDate: Date,
        endDate: Date? = nil,
        location: String? = nil,
        notes: String? = nil,
        attendeeNames: [String] = []
    ) async -> ActionResult {
        guard calendarService.isAuthorized else {
            return .failure("Calendar access not granted")
        }
        
        let event = EKEvent(eventStore: eventStore)
        event.title = title
        event.startDate = startDate
        event.endDate = endDate ?? startDate.addingTimeInterval(3600) // Default 1 hour
        event.location = location
        event.notes = notes
        event.calendar = eventStore.defaultCalendarForNewEvents
        
        // Add attendees (contacts)
        for name in attendeeNames {
            if let contact = contactsService.findContact(name: name),
               let email = contact.primaryEmail {
                // Note: Adding attendees requires the event to be on a CalDAV calendar
                // For local calendars, we'll add to notes
                let existingNotes = event.notes ?? ""
                event.notes = existingNotes + "\nAttendee: \(contact.fullName) (\(email))"
            }
        }
        
        do {
            try eventStore.save(event, span: .thisEvent)
            
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            
            return .success("Created event '\(title)' for \(formatter.string(from: startDate))")
        } catch {
            return .failure("Failed to create event: \(error.localizedDescription)")
        }
    }
    
    func createMeeting(
        with contactName: String,
        title: String? = nil,
        date: Date,
        duration: TimeInterval = 3600,
        location: String? = nil
    ) async -> ActionResult {
        guard let contact = contactsService.findContact(name: contactName) else {
            return .failure("Could not find contact named '\(contactName)'")
        }
        
        let meetingTitle = title ?? "Meeting with \(contact.fullName)"
        let endDate = date.addingTimeInterval(duration)
        
        return await createEvent(
            title: meetingTitle,
            startDate: date,
            endDate: endDate,
            location: location,
            attendeeNames: [contactName]
        )
    }
    
    func scheduleCall(
        with contactName: String,
        date: Date,
        duration: TimeInterval = 1800 // 30 min default
    ) async -> ActionResult {
        guard let contact = contactsService.findContact(name: contactName) else {
            return .failure("Could not find contact named '\(contactName)'")
        }
        
        let title = "Call with \(contact.fullName)"
        var notes = "Phone: \(contact.primaryPhone ?? "N/A")"
        if let phone = contact.primaryPhone {
            notes += "\n\nTap to call: tel:\(phone.replacingOccurrences(of: "[^0-9+]", with: "", options: .regularExpression))"
        }
        
        return await createEvent(
            title: title,
            startDate: date,
            endDate: date.addingTimeInterval(duration),
            notes: notes,
            attendeeNames: [contactName]
        )
    }
    
    // MARK: - Parse Natural Language Date
    
    func parseDate(from text: String) -> Date? {
        let lowercased = text.lowercased()
        let calendar = Calendar.current
        let now = Date()
        
        // Today
        if lowercased.contains("today") {
            return extractTime(from: text, defaultDate: now)
        }
        
        // Tomorrow
        if lowercased.contains("tomorrow") {
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) {
                return extractTime(from: text, defaultDate: tomorrow)
            }
        }
        
        // Next week
        if lowercased.contains("next week") {
            if let nextWeek = calendar.date(byAdding: .weekOfYear, value: 1, to: now) {
                return extractTime(from: text, defaultDate: nextWeek)
            }
        }
        
        // Day of week
        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        for (index, day) in weekdays.enumerated() {
            if lowercased.contains(day) {
                let currentWeekday = calendar.component(.weekday, from: now)
                var daysToAdd = index + 1 - currentWeekday
                if daysToAdd <= 0 {
                    daysToAdd += 7
                }
                if let targetDate = calendar.date(byAdding: .day, value: daysToAdd, to: now) {
                    return extractTime(from: text, defaultDate: targetDate)
                }
            }
        }
        
        // Try standard date parsing
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        if let date = formatter.date(from: text) {
            return date
        }
        
        return nil
    }
    
    private func extractTime(from text: String, defaultDate: Date) -> Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: defaultDate)
        
        // Look for time patterns like "3pm", "3:30 pm", "15:00"
        let timePattern = #"(\d{1,2})(?::(\d{2}))?\s*(am|pm|AM|PM)?"#
        
        if let regex = try? NSRegularExpression(pattern: timePattern),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
            
            if let hourRange = Range(match.range(at: 1), in: text) {
                var hour = Int(text[hourRange]) ?? 9
                
                // Check for AM/PM
                if match.range(at: 3).location != NSNotFound,
                   let ampmRange = Range(match.range(at: 3), in: text) {
                    let ampm = String(text[ampmRange]).lowercased()
                    if ampm == "pm" && hour < 12 {
                        hour += 12
                    } else if ampm == "am" && hour == 12 {
                        hour = 0
                    }
                }
                
                components.hour = hour
                
                // Minutes
                if match.range(at: 2).location != NSNotFound,
                   let minuteRange = Range(match.range(at: 2), in: text) {
                    components.minute = Int(text[minuteRange]) ?? 0
                } else {
                    components.minute = 0
                }
            }
        } else {
            // Default to 9 AM
            components.hour = 9
            components.minute = 0
        }
        
        return calendar.date(from: components) ?? defaultDate
    }
}

