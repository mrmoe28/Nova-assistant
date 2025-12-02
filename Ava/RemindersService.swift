import Foundation
import EventKit

struct ReminderInfo: Identifiable {
    let id: String
    let title: String
    let notes: String?
    let dueDate: Date?
    let isCompleted: Bool
    let priority: Int
    let list: String
}

@Observable
final class RemindersService {
    static let shared = RemindersService()
    
    private let eventStore = EKEventStore()
    var isAuthorized: Bool = false
    var reminders: [ReminderInfo] = []
    var reminderLists: [EKCalendar] = []
    
    private init() {
        checkAuthorizationStatus()
    }
    
    private func checkAuthorizationStatus() {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        isAuthorized = (status == .fullAccess || status == .writeOnly)
    }
    
    func requestAccess() async -> Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        
        if status == .fullAccess || status == .writeOnly {
            await MainActor.run {
                self.isAuthorized = true
                self.loadReminderLists()
            }
            await self.loadReminders()
            return true
        }
        
        do {
            let granted = try await eventStore.requestFullAccessToReminders()
            await MainActor.run {
                self.isAuthorized = granted
                if granted {
                    self.loadReminderLists()
                }
            }
            if granted {
                await self.loadReminders()
            }
            return granted
        } catch {
            print("Reminders access error: \(error)")
            return false
        }
    }
    
    private func loadReminderLists() {
        reminderLists = eventStore.calendars(for: .reminder)
    }
    
    func loadReminders() async {
        guard isAuthorized else { return }
        
        let calendars = eventStore.calendars(for: .reminder)
        let predicate = eventStore.predicateForReminders(in: calendars)
        
        await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { [weak self] ekReminders in
                guard let self = self else {
                    continuation.resume()
                    return
                }
                
                let fetchedReminders = (ekReminders ?? []).compactMap { reminder in
                    ReminderInfo(
                        id: reminder.calendarItemIdentifier,
                        title: reminder.title ?? "Untitled",
                        notes: reminder.notes,
                        dueDate: reminder.dueDateComponents?.date,
                        isCompleted: reminder.isCompleted,
                        priority: reminder.priority,
                        list: reminder.calendar.title
                    )
                }
                
                Task { @MainActor in
                    self.reminders = fetchedReminders
                }
                continuation.resume()
            }
        }
    }
    
    func createReminder(
        title: String,
        notes: String? = nil,
        dueDate: Date? = nil,
        priority: Int = 0,
        listName: String? = nil
    ) async -> Result<ReminderInfo, Error> {
        guard isAuthorized else {
            return .failure(ReminderError.notAuthorized)
        }
        
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = title
        reminder.notes = notes
        reminder.priority = priority
        
        // Set calendar (list)
        if let listName = listName,
           let calendar = reminderLists.first(where: { $0.title.lowercased() == listName.lowercased() }) {
            reminder.calendar = calendar
        } else {
            reminder.calendar = eventStore.defaultCalendarForNewReminders()
        }
        
        // Set due date with alarm
        if let dueDate = dueDate {
            let dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: dueDate
            )
            reminder.dueDateComponents = dueDateComponents
            
            // Add alarm at due time
            let alarm = EKAlarm(absoluteDate: dueDate)
            reminder.addAlarm(alarm)
        }
        
        do {
            try eventStore.save(reminder, commit: true)
            
            let info = ReminderInfo(
                id: reminder.calendarItemIdentifier,
                title: reminder.title ?? title,
                notes: notes,
                dueDate: dueDate,
                isCompleted: false,
                priority: priority,
                list: reminder.calendar.title
            )
            
            await loadReminders()
            return .success(info)
        } catch {
            return .failure(error)
        }
    }
    
    func completeReminder(id: String) async -> Bool {
        guard isAuthorized else { return false }
        
        let predicate = eventStore.predicateForReminders(in: nil)
        
        return await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { [weak self] reminders in
                guard let self = self,
                      let reminder = reminders?.first(where: { $0.calendarItemIdentifier == id }) else {
                    continuation.resume(returning: false)
                    return
                }
                
                reminder.isCompleted = true
                do {
                    try self.eventStore.save(reminder, commit: true)
                    Task {
                        await self.loadReminders()
                    }
                    continuation.resume(returning: true)
                } catch {
                    print("Failed to complete reminder: \(error)")
                    continuation.resume(returning: false)
                }
            }
        }
    }
    
    func deleteReminder(id: String) async -> Bool {
        guard isAuthorized else { return false }
        
        let predicate = eventStore.predicateForReminders(in: nil)
        
        return await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { [weak self] reminders in
                guard let self = self,
                      let reminder = reminders?.first(where: { $0.calendarItemIdentifier == id }) else {
                    continuation.resume(returning: false)
                    return
                }
                
                do {
                    try self.eventStore.remove(reminder, commit: true)
                    Task {
                        await self.loadReminders()
                    }
                    continuation.resume(returning: true)
                } catch {
                    print("Failed to delete reminder: \(error)")
                    continuation.resume(returning: false)
                }
            }
        }
    }
    
    func getIncompleteReminders() -> [ReminderInfo] {
        reminders.filter { !$0.isCompleted }
    }
    
    func getUpcomingReminders(hours: Int = 24) -> [ReminderInfo] {
        let now = Date()
        let future = now.addingTimeInterval(TimeInterval(hours * 3600))
        
        return reminders.filter { reminder in
            guard !reminder.isCompleted,
                  let dueDate = reminder.dueDate else { return false }
            return dueDate >= now && dueDate <= future
        }.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }
    
    func formatRemindersForAI() -> String {
        let incomplete = getIncompleteReminders()
        guard !incomplete.isEmpty else { return "No pending reminders." }
        
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        
        var result = "Pending reminders (\(incomplete.count)):\n"
        
        for reminder in incomplete.prefix(10) {
            result += "• \(reminder.title)"
            if let dueDate = reminder.dueDate {
                result += " - Due: \(formatter.string(from: dueDate))"
            }
            result += "\n"
        }
        
        return result
    }
    
    enum ReminderError: Error, LocalizedError {
        case notAuthorized
        case notFound
        
        var errorDescription: String? {
            switch self {
            case .notAuthorized:
                return "Reminders access not authorized"
            case .notFound:
                return "Reminder not found"
            }
        }
    }
}

