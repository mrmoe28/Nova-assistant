import Foundation
import Observation

// MARK: - Insight Types

struct Insight: Identifiable, Codable {
    let id: UUID
    let type: InsightType
    let title: String
    let detail: String
    let severity: Severity
    let context: String
    let timestamp: Date
    var acknowledged: Bool
    
    init(type: InsightType, title: String, detail: String, severity: Severity, context: String) {
        self.id = UUID()
        self.type = type
        self.title = title
        self.detail = detail
        self.severity = severity
        self.context = context
        self.timestamp = Date()
        self.acknowledged = false
    }
    
    enum InsightType: String, Codable {
        case warning           // Potential danger or risk
        case opportunity       // Something beneficial the user might miss
        case inconsistency     // Contradictions in what was said
        case reminder          // Something user should follow up on
        case suggestion        // General advice
        case redFlag           // Serious concern
        case financialRisk     // Money-related warning
        case legalConcern      // Legal/contractual issues
        case socialDynamic     // Interpersonal observation
    }
    
    enum Severity: String, Codable {
        case low, medium, high, critical
    }
}

// MARK: - Observation Log

struct ObservationLog: Codable {
    let timestamp: Date
    let content: String
    let source: ObservationSource
    let analyzed: Bool
    var insights: [UUID]
    
    enum ObservationSource: String, Codable {
        case userMessage
        case webSearch
        case email
        case document
        case calendar
    }
}

// MARK: - Insights Service

@Observable
final class InsightsService {
    static let shared = InsightsService()
    
    // Guardian Mode - when enabled, Ava silently observes
    var guardianModeEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(guardianModeEnabled, forKey: "guardianModeEnabled")
        }
    }
    
    var pendingInsights: [Insight] = []
    var allInsights: [Insight] = []
    var observations: [ObservationLog] = []
    
    private let fileManager = FileManager.default
    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    
    private init() {
        guardianModeEnabled = UserDefaults.standard.bool(forKey: "guardianModeEnabled")
        loadInsights()
    }
    
    // MARK: - Observation & Analysis
    
    func observe(content: String, source: ObservationLog.ObservationSource) {
        guard guardianModeEnabled else { return }
        
        let log = ObservationLog(
            timestamp: Date(),
            content: content,
            source: source,
            analyzed: false,
            insights: []
        )
        observations.append(log)
        
        // Analyze for insights
        analyzeForInsights(content: content, source: source)
        
        // Keep only recent observations
        if observations.count > 200 {
            observations = Array(observations.suffix(200))
        }
        
        saveInsights()
    }
    
    private func analyzeForInsights(content: String, source: ObservationLog.ObservationSource) {
        let lowercased = content.lowercased()
        
        // Financial Red Flags
        let financialRedFlags = [
            ("guarantee", "Claims of guaranteed returns or outcomes are often warning signs.", Insight.Severity.high),
            ("wire transfer", "Wire transfers are often irreversible. Verify legitimacy before sending.", Insight.Severity.high),
            ("act now", "High-pressure tactics to act immediately may indicate a scam.", Insight.Severity.medium),
            ("limited time", "Artificial urgency is a common manipulation tactic.", Insight.Severity.medium),
            ("upfront fee", "Requests for upfront fees before services can be suspicious.", Insight.Severity.medium),
            ("too good to be true", "If it sounds too good to be true, it probably is.", Insight.Severity.high),
            ("crypto", "Cryptocurrency transactions are irreversible. Double-check addresses.", Insight.Severity.medium),
            ("investment opportunity", "Verify any investment through official channels before committing.", Insight.Severity.medium)
        ]
        
        for (keyword, detail, severity) in financialRedFlags {
            if lowercased.contains(keyword) {
                addInsight(
                    type: .financialRisk,
                    title: "Financial Caution: '\(keyword)'",
                    detail: detail,
                    severity: severity,
                    context: String(content.prefix(200))
                )
            }
        }
        
        // Legal/Contract Concerns
        let legalConcerns = [
            ("non-compete", "Non-compete clauses can limit future opportunities. Review carefully.", Insight.Severity.medium),
            ("liability", "Liability terms can have significant implications. Consider legal review.", Insight.Severity.medium),
            ("indemnify", "Indemnification clauses transfer risk to you. Understand the scope.", Insight.Severity.high),
            ("perpetual", "Perpetual agreements have no end date. Ensure you understand implications.", Insight.Severity.medium),
            ("exclusive", "Exclusive agreements limit your options. Negotiate terms if possible.", Insight.Severity.medium),
            ("penalty", "Penalty clauses can be costly. Know the triggers and amounts.", Insight.Severity.medium),
            ("termination", "Understand termination conditions before signing anything.", Insight.Severity.low)
        ]
        
        for (keyword, detail, severity) in legalConcerns {
            if lowercased.contains(keyword) {
                addInsight(
                    type: .legalConcern,
                    title: "Legal Note: '\(keyword)'",
                    detail: detail,
                    severity: severity,
                    context: String(content.prefix(200))
                )
            }
        }
        
        // Social/Business Red Flags
        let socialRedFlags = [
            ("don't tell anyone", "Secrecy requests can indicate problematic situations.", Insight.Severity.high),
            ("just between us", "Private dealings that can't be shared may be concerning.", Insight.Severity.medium),
            ("trust me", "Excessive emphasis on trust without evidence is a yellow flag.", Insight.Severity.low),
            ("everyone is doing it", "Peer pressure tactics are often used to bypass rational thinking.", Insight.Severity.medium),
            ("you owe me", "Guilt-based manipulation is a red flag in professional relationships.", Insight.Severity.medium),
            ("no contract needed", "Legitimate business typically uses written agreements.", Insight.Severity.high)
        ]
        
        for (keyword, detail, severity) in socialRedFlags {
            if lowercased.contains(keyword) {
                addInsight(
                    type: .redFlag,
                    title: "Social Warning: '\(keyword)'",
                    detail: detail,
                    severity: severity,
                    context: String(content.prefix(200))
                )
            }
        }
        
        // Opportunity Detection
        let opportunities = [
            ("discount", "A discount was mentioned. Consider if it's worth acting on.", Insight.Severity.low),
            ("deadline", "A deadline was mentioned. Add to calendar if important.", Insight.Severity.low),
            ("referral", "Referral opportunity mentioned. Could expand your network.", Insight.Severity.low),
            ("partnership", "Partnership mentioned. Could be valuable if aligned with goals.", Insight.Severity.low),
            ("free trial", "Free trial available. Test before committing.", Insight.Severity.low)
        ]
        
        for (keyword, detail, severity) in opportunities {
            if lowercased.contains(keyword) {
                addInsight(
                    type: .opportunity,
                    title: "Opportunity: '\(keyword)'",
                    detail: detail,
                    severity: severity,
                    context: String(content.prefix(200))
                )
            }
        }
        
        // Follow-up Reminders
        let followUpTriggers = [
            ("i'll get back to you", "Someone promised to follow up. Track this."),
            ("let me check", "Someone is checking something. Expect a response."),
            ("i'll send", "Something was promised to be sent. Follow up if not received."),
            ("we should meet", "Meeting suggested. Consider scheduling."),
            ("call me", "Call requested. Add to your to-do list.")
        ]
        
        for (trigger, detail) in followUpTriggers {
            if lowercased.contains(trigger) {
                addInsight(
                    type: .reminder,
                    title: "Follow-up: '\(trigger)'",
                    detail: detail,
                    severity: .low,
                    context: String(content.prefix(200))
                )
            }
        }
        
        // Vague Language Detection
        let vagueLanguage = [
            ("approximately", "Vague quantity. Get specifics if important."),
            ("around", "Imprecise timing or amount. Clarify if needed."),
            ("probably", "Uncertainty expressed. May need confirmation."),
            ("might", "Possibility mentioned, not commitment. Note the difference."),
            ("should be", "Not a guarantee. Get confirmation if critical.")
        ]
        
        for (word, detail) in vagueLanguage {
            if lowercased.contains(word) && source == .email {
                addInsight(
                    type: .inconsistency,
                    title: "Vague Language: '\(word)'",
                    detail: detail,
                    severity: .low,
                    context: String(content.prefix(200))
                )
            }
        }
    }
    
    private func addInsight(type: Insight.InsightType, title: String, detail: String, severity: Insight.Severity, context: String) {
        // Avoid duplicate insights
        let isDuplicate = pendingInsights.contains { existing in
            existing.title == title && 
            existing.timestamp.timeIntervalSinceNow > -3600 // Within last hour
        }
        
        guard !isDuplicate else { return }
        
        let insight = Insight(
            type: type,
            title: title,
            detail: detail,
            severity: severity,
            context: context
        )
        
        pendingInsights.append(insight)
        allInsights.append(insight)
        
        // Keep only recent insights
        if allInsights.count > 500 {
            allInsights = Array(allInsights.suffix(500))
        }
        
        saveInsights()
    }
    
    // MARK: - Retrieve Insights
    
    func getPendingInsights() -> [Insight] {
        return pendingInsights.filter { !$0.acknowledged }
    }
    
    func getHighPriorityInsights() -> [Insight] {
        return pendingInsights.filter { 
            !$0.acknowledged && ($0.severity == .high || $0.severity == .critical)
        }
    }
    
    func acknowledgeInsight(_ insight: Insight) {
        if let index = pendingInsights.firstIndex(where: { $0.id == insight.id }) {
            pendingInsights[index].acknowledged = true
        }
        if let index = allInsights.firstIndex(where: { $0.id == insight.id }) {
            allInsights[index].acknowledged = true
        }
        saveInsights()
    }
    
    func acknowledgeAll() {
        for index in pendingInsights.indices {
            pendingInsights[index].acknowledged = true
        }
        saveInsights()
    }
    
    func clearPendingInsights() {
        pendingInsights.removeAll { $0.acknowledged }
        saveInsights()
    }
    
    // MARK: - Format for AI
    
    func formatInsightsForAI() -> String {
        let pending = getPendingInsights()
        guard !pending.isEmpty else { return "" }
        
        var result = "⚠️ GUARDIAN MODE OBSERVATIONS (\(pending.count) pending):\n\n"
        
        // Group by severity
        let critical = pending.filter { $0.severity == .critical }
        let high = pending.filter { $0.severity == .high }
        let medium = pending.filter { $0.severity == .medium }
        let low = pending.filter { $0.severity == .low }
        
        if !critical.isEmpty {
            result += "🚨 CRITICAL:\n"
            for insight in critical {
                result += "• \(insight.title): \(insight.detail)\n"
            }
            result += "\n"
        }
        
        if !high.isEmpty {
            result += "⚠️ HIGH PRIORITY:\n"
            for insight in high {
                result += "• \(insight.title): \(insight.detail)\n"
            }
            result += "\n"
        }
        
        if !medium.isEmpty {
            result += "📋 NOTES:\n"
            for insight in medium.prefix(5) {
                result += "• \(insight.title)\n"
            }
            result += "\n"
        }
        
        if !low.isEmpty && critical.isEmpty && high.isEmpty {
            result += "💡 OBSERVATIONS:\n"
            for insight in low.prefix(3) {
                result += "• \(insight.title)\n"
            }
        }
        
        return result
    }
    
    func getInsightsSummary() -> String {
        let pending = getPendingInsights()
        if pending.isEmpty {
            return "No pending observations. Everything looks good so far."
        }
        
        let critical = pending.filter { $0.severity == .critical }.count
        let high = pending.filter { $0.severity == .high }.count
        let medium = pending.filter { $0.severity == .medium }.count
        let low = pending.filter { $0.severity == .low }.count
        
        var summary = "I have \(pending.count) observation(s):\n"
        if critical > 0 { summary += "• \(critical) critical\n" }
        if high > 0 { summary += "• \(high) high priority\n" }
        if medium > 0 { summary += "• \(medium) medium\n" }
        if low > 0 { summary += "• \(low) low priority\n" }
        
        return summary
    }
    
    // MARK: - Persistence
    
    private func saveInsights() {
        let url = documentsURL.appendingPathComponent("insights.json")
        let data = InsightsData(
            pendingInsights: pendingInsights,
            allInsights: allInsights,
            observations: observations
        )
        
        do {
            let encoded = try JSONEncoder().encode(data)
            try encoded.write(to: url)
        } catch {
            print("Failed to save insights: \(error)")
        }
    }
    
    private func loadInsights() {
        let url = documentsURL.appendingPathComponent("insights.json")
        
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(InsightsData.self, from: data)
            pendingInsights = decoded.pendingInsights
            allInsights = decoded.allInsights
            observations = decoded.observations
        } catch {
            // Start fresh
            pendingInsights = []
            allInsights = []
            observations = []
        }
    }
}

// MARK: - Storage Structure

private struct InsightsData: Codable {
    let pendingInsights: [Insight]
    let allInsights: [Insight]
    let observations: [ObservationLog]
}


