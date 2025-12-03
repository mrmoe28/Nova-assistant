import Foundation
import MapKit
import CoreLocation
import UserNotifications
import BackgroundTasks
import EventKit

/// Service that monitors calendar events and location to send proactive notifications
/// Examples: "You have a meeting in 30 minutes", "Leave now for your 3pm appointment"
@Observable
@MainActor
final class ProactiveNotificationService {
    static let shared = ProactiveNotificationService()
    
    // Dependencies
    private let calendarService = CalendarService.shared
    private let locationManager = LocationManager.shared
    private let notificationService = NotificationService.shared
    
    // Settings
    var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "proactiveNotificationsEnabled")
            if isEnabled {
                startMonitoring()
            } else {
                stopMonitoring()
            }
        }
    }
    
    var meetingReminderMinutes: Int = 30 {
        didSet {
            UserDefaults.standard.set(meetingReminderMinutes, forKey: "meetingReminderMinutes")
        }
    }
    
    var travelAlertEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(travelAlertEnabled, forKey: "travelAlertEnabled")
        }
    }
    
    var bufferMinutes: Int = 10 { // Extra buffer time for travel
        didSet {
            UserDefaults.standard.set(bufferMinutes, forKey: "travelBufferMinutes")
        }
    }
    
    // State
    var scheduledNotifications: [ScheduledEventNotification] = []
    var lastRefresh: Date?
    private var refreshTimer: Timer?
    private var monitoredEventIds: Set<String> = []
    
    private init() {
        loadSettings()
    }
    
    private func loadSettings() {
        isEnabled = UserDefaults.standard.object(forKey: "proactiveNotificationsEnabled") as? Bool ?? true
        meetingReminderMinutes = UserDefaults.standard.object(forKey: "meetingReminderMinutes") as? Int ?? 30
        travelAlertEnabled = UserDefaults.standard.object(forKey: "travelAlertEnabled") as? Bool ?? true
        bufferMinutes = UserDefaults.standard.object(forKey: "travelBufferMinutes") as? Int ?? 10
    }
    
    // MARK: - Monitoring
    
    func startMonitoring() {
        guard isEnabled else { return }
        
        // Initial check
        Task {
            await refreshEventNotifications()
        }
        
        // Set up periodic refresh (every 15 minutes)
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshEventNotifications()
            }
        }
    }
    
    func stopMonitoring() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        cancelAllScheduledNotifications()
    }
    
    /// Main refresh function - checks calendar and schedules notifications
    func refreshEventNotifications() async {
        guard isEnabled else { return }
        guard calendarService.isAuthorized else { return }
        
        lastRefresh = Date()
        
        // Get events for the next 24 hours
        let events = calendarService.getUpcomingEvents(days: 1)
        let now = Date()
        
        // Filter to events that haven't started yet
        let upcomingEvents = events.filter { $0.startDate > now }
        
        // Cancel notifications for events that no longer exist
        let currentEventIds = Set(upcomingEvents.compactMap { $0.eventIdentifier })
        let removedEventIds = monitoredEventIds.subtracting(currentEventIds)
        
        for eventId in removedEventIds {
            cancelNotification(forEventId: eventId)
        }
        
        // Schedule notifications for each event
        for event in upcomingEvents {
            await scheduleNotificationsForEvent(event)
        }
        
        monitoredEventIds = currentEventIds
    }
    
    // MARK: - Event Notification Scheduling
    
    private func scheduleNotificationsForEvent(_ event: EKEvent) async {
        guard let eventId = event.eventIdentifier else { return }
        
        let now = Date()
        let eventStart = event.startDate!
        let title = event.title ?? "Upcoming Event"
        
        // 1. Schedule standard reminder (e.g., 30 minutes before)
        let reminderDate = eventStart.addingTimeInterval(-Double(meetingReminderMinutes * 60))
        
        if reminderDate > now {
            let timeUntil = formatTimeUntil(eventStart)
            await scheduleNotification(
                eventId: eventId,
                type: .reminder,
                title: "📅 \(title)",
                body: "Starting \(timeUntil)",
                date: reminderDate,
                speakAloud: true
            )
        }
        
        // 2. Schedule travel alert if event has a location
        if travelAlertEnabled, let location = event.location, !location.isEmpty {
            await scheduleTravelAlert(for: event, location: location)
        }
        
        // 3. Schedule "starting now" notification
        let startingNowDate = eventStart.addingTimeInterval(-60) // 1 minute before
        if startingNowDate > now {
            await scheduleNotification(
                eventId: eventId,
                type: .startingSoon,
                title: "⏰ \(title)",
                body: "Starting now!",
                date: startingNowDate,
                speakAloud: true
            )
        }
    }
    
    private func scheduleTravelAlert(for event: EKEvent, location: String) async {
        guard let eventId = event.eventIdentifier else { return }
        guard let userLocation = locationManager.location else { return }
        
        let eventStart = event.startDate!
        let title = event.title ?? "Event"
        
        // Geocode the event location
        let geocoder = CLGeocoder()
        
        do {
            let placemarks = try await geocoder.geocodeAddressString(location)
            guard let destinationPlacemark = placemarks.first,
                  let destinationLocation = destinationPlacemark.location else { return }
            
            // Calculate travel time
            let travelTime = await calculateTravelTime(
                from: userLocation.coordinate,
                to: destinationLocation.coordinate
            )
            
            guard let travelSeconds = travelTime else { return }
            
            // Add buffer time
            let totalTravelTime = travelSeconds + Double(bufferMinutes * 60)
            let leaveByDate = eventStart.addingTimeInterval(-totalTravelTime)
            
            let now = Date()
            guard leaveByDate > now else { return }
            
            // Format travel time for display
            let travelMinutes = Int(travelSeconds / 60)
            let travelTimeString = formatTravelTime(minutes: travelMinutes)
            
            // Format event time
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            let eventTimeString = formatter.string(from: eventStart)
            
            // Check if traffic is heavy (travel time > 1.5x typical)
            let isHeavyTraffic = travelMinutes > 30 // Simplified check
            
            let body: String
            if isHeavyTraffic {
                body = "🚗 Traffic is heavy! Leave now to arrive on time for your \(eventTimeString) appointment. Travel time: \(travelTimeString)"
            } else {
                body = "🚗 Leave in \(formatTimeUntil(leaveByDate)) to arrive on time. Travel time: \(travelTimeString)"
            }
            
            await scheduleNotification(
                eventId: eventId,
                type: .travelAlert,
                title: "🗺️ Time to leave for \(title)",
                body: body,
                date: leaveByDate,
                speakAloud: true
            )
            
        } catch {
            print("Geocoding error for event location: \(error)")
        }
    }
    
    // MARK: - Travel Time Calculation
    
    private func calculateTravelTime(from source: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async -> TimeInterval? {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: source))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
        request.transportType = .automobile
        request.departureDate = Date()
        
        let directions = MKDirections(request: request)
        
        do {
            let response = try await directions.calculateETA()
            return response.expectedTravelTime
        } catch {
            print("Travel time calculation error: \(error)")
            // Fallback: estimate based on distance
            let sourceLocation = CLLocation(latitude: source.latitude, longitude: source.longitude)
            let destLocation = CLLocation(latitude: destination.latitude, longitude: destination.longitude)
            let distance = sourceLocation.distance(from: destLocation)
            
            // Assume average speed of 30 mph (48 km/h) in urban areas
            let estimatedTime = distance / 13.4 // meters per second
            return estimatedTime
        }
    }
    
    // MARK: - Notification Management
    
    private func scheduleNotification(
        eventId: String,
        type: NotificationType,
        title: String,
        body: String,
        date: Date,
        speakAloud: Bool
    ) async {
        let identifier = "\(eventId)_\(type.rawValue)"
        
        // Check if already scheduled
        if scheduledNotifications.contains(where: { $0.identifier == identifier }) {
            return
        }
        
        let result = await notificationService.scheduleNotification(
            title: title,
            body: body,
            date: date,
            identifier: identifier,
            speakAloud: speakAloud
        )
        
        switch result {
        case .success:
            let scheduled = ScheduledEventNotification(
                identifier: identifier,
                eventId: eventId,
                type: type,
                title: title,
                body: body,
                scheduledDate: date
            )
            scheduledNotifications.append(scheduled)
        case .failure(let error):
            print("Failed to schedule notification: \(error)")
        }
    }
    
    func cancelNotification(forEventId eventId: String) {
        let toCancel = scheduledNotifications.filter { $0.eventId == eventId }
        
        for notification in toCancel {
            notificationService.cancelNotification(identifier: notification.identifier)
        }
        
        scheduledNotifications.removeAll { $0.eventId == eventId }
    }
    
    func cancelAllScheduledNotifications() {
        for notification in scheduledNotifications {
            notificationService.cancelNotification(identifier: notification.identifier)
        }
        scheduledNotifications.removeAll()
        monitoredEventIds.removeAll()
    }
    
    // MARK: - Smart Suggestions
    
    /// Generate contextual suggestions based on current state
    func getContextualSuggestions() -> [ProactiveSuggestion] {
        var suggestions: [ProactiveSuggestion] = []
        let now = Date()
        let calendar = Calendar.current
        
        // Check upcoming events
        let events = calendarService.getUpcomingEvents(days: 1)
        
        for event in events {
            let eventStart = event.startDate!
            let minutesUntil = calendar.dateComponents([.minute], from: now, to: eventStart).minute ?? 0
            
            // Event starting soon
            if minutesUntil > 0 && minutesUntil <= 60 {
                suggestions.append(ProactiveSuggestion(
                    type: .upcomingEvent,
                    title: event.title ?? "Event",
                    message: "Starting in \(minutesUntil) minutes",
                    icon: "calendar",
                    priority: minutesUntil <= 15 ? .high : .medium
                ))
            }
            
            // Check if should leave for event with location
            if let location = event.location, !location.isEmpty, minutesUntil > 0 && minutesUntil <= 90 {
                suggestions.append(ProactiveSuggestion(
                    type: .travelReminder,
                    title: "Travel to \(event.title ?? "Event")",
                    message: "Check travel time to \(location)",
                    icon: "car.fill",
                    priority: .medium
                ))
            }
        }
        
        // Morning briefing suggestion (between 6-9 AM)
        let hour = calendar.component(.hour, from: now)
        if hour >= 6 && hour < 9 {
            let todayEvents = calendarService.getTodayEvents()
            if !todayEvents.isEmpty {
                suggestions.append(ProactiveSuggestion(
                    type: .morningBriefing,
                    title: "Good morning!",
                    message: "You have \(todayEvents.count) event\(todayEvents.count == 1 ? "" : "s") today",
                    icon: "sun.max.fill",
                    priority: .low
                ))
            }
        }
        
        return suggestions.sorted { $0.priority.rawValue > $1.priority.rawValue }
    }
    
    // MARK: - Helpers
    
    private func formatTimeUntil(_ date: Date) -> String {
        let now = Date()
        let interval = date.timeIntervalSince(now)
        
        if interval < 60 {
            return "less than a minute"
        } else if interval < 3600 {
            let minutes = Int(interval / 60)
            return "\(minutes) minute\(minutes == 1 ? "" : "s")"
        } else {
            let hours = Int(interval / 3600)
            let minutes = Int((interval.truncatingRemainder(dividingBy: 3600)) / 60)
            if minutes > 0 {
                return "\(hours) hour\(hours == 1 ? "" : "s") and \(minutes) minute\(minutes == 1 ? "" : "s")"
            } else {
                return "\(hours) hour\(hours == 1 ? "" : "s")"
            }
        }
    }
    
    private func formatTravelTime(minutes: Int) -> String {
        if minutes < 60 {
            return "\(minutes) min"
        } else {
            let hours = minutes / 60
            let mins = minutes % 60
            if mins > 0 {
                return "\(hours)h \(mins)m"
            } else {
                return "\(hours)h"
            }
        }
    }
}

// MARK: - Supporting Types

struct ScheduledEventNotification: Identifiable {
    let id = UUID()
    let identifier: String
    let eventId: String
    let type: NotificationType
    let title: String
    let body: String
    let scheduledDate: Date
}

enum NotificationType: String {
    case reminder = "reminder"
    case travelAlert = "travel"
    case startingSoon = "starting"
}

struct ProactiveSuggestion: Identifiable {
    let id = UUID()
    let type: SuggestionType
    let title: String
    let message: String
    let icon: String
    let priority: SuggestionPriority
    
    enum SuggestionType {
        case upcomingEvent
        case travelReminder
        case morningBriefing
        case weatherAlert
        case trafficAlert
    }
    
    enum SuggestionPriority: Int {
        case low = 0
        case medium = 1
        case high = 2
    }
}

// MARK: - EventKit Extension

extension EKEvent {
    /// Check if this event requires travel
    var requiresTravel: Bool {
        guard let location = location else { return false }
        return !location.isEmpty
    }
}

