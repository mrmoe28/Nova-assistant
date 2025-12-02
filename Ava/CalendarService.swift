import Foundation
import EventKit

@Observable
final class CalendarService {
    static let shared = CalendarService()
    
    private let eventStore = EKEventStore()
    var authorizationStatus: EKAuthorizationStatus = .notDetermined
    var isAuthorized: Bool = false
    
    private init() {
        checkAuthorizationStatus()
    }
    
    private func checkAuthorizationStatus() {
        authorizationStatus = EKEventStore.authorizationStatus(for: .event)
        isAuthorized = authorizationStatus == .fullAccess
    }
    
    func requestAccess() async -> Bool {
        do {
            let granted = try await eventStore.requestFullAccessToEvents()
            await MainActor.run {
                self.isAuthorized = granted
                self.authorizationStatus = EKEventStore.authorizationStatus(for: .event)
            }
            return granted
        } catch {
            print("Calendar access error: \(error)")
            return false
        }
    }
    
    /// Get events for today
    func getTodayEvents() -> [EKEvent] {
        guard isAuthorized else { return [] }
        
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)!
        
        return getEvents(from: startOfDay, to: endOfDay)
    }
    
    /// Get events for the next N days
    func getUpcomingEvents(days: Int = 7) -> [EKEvent] {
        guard isAuthorized else { return [] }
        
        let startDate = Date()
        let endDate = Calendar.current.date(byAdding: .day, value: days, to: startDate)!
        
        return getEvents(from: startDate, to: endDate)
    }
    
    private func getEvents(from startDate: Date, to endDate: Date) -> [EKEvent] {
        let predicate = eventStore.predicateForEvents(withStart: startDate, end: endDate, calendars: nil)
        let events = eventStore.events(matching: predicate)
        return events.sorted { $0.startDate < $1.startDate }
    }
    
    /// Format events for AI context
    func formatEventsForAI(_ events: [EKEvent]) -> String {
        guard !events.isEmpty else {
            return "No upcoming events."
        }
        
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        
        var result = "Calendar events:\n"
        
        for event in events.prefix(10) {
            let startTime = formatter.string(from: event.startDate)
            let title = event.title ?? "Untitled"
            result += "• \(title) - \(startTime)"
            
            if let location = event.location, !location.isEmpty {
                result += " at \(location)"
            }
            result += "\n"
        }
        
        return result
    }
    
    /// Get today's schedule summary
    func getTodaySummary() -> String {
        let events = getTodayEvents()
        
        if events.isEmpty {
            return "No events scheduled for today."
        }
        
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        
        var summary = "Today's schedule (\(events.count) event\(events.count == 1 ? "" : "s")):\n"
        
        for event in events {
            let time = formatter.string(from: event.startDate)
            summary += "• \(time): \(event.title ?? "Untitled")\n"
        }
        
        return summary
    }
}

