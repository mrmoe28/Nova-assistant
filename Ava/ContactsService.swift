import Foundation
import Contacts

struct ContactInfo: Identifiable {
    let id: String
    let fullName: String
    let firstName: String
    let lastName: String
    let phoneNumbers: [String]
    let emailAddresses: [String]
    let organization: String?
    
    var primaryPhone: String? {
        phoneNumbers.first
    }
    
    var primaryEmail: String? {
        emailAddresses.first
    }
}

@Observable
final class ContactsService {
    static let shared = ContactsService()
    
    private let store = CNContactStore()
    var authorizationStatus: CNAuthorizationStatus = .notDetermined
    var isAuthorized: Bool = false
    var contacts: [ContactInfo] = []
    
    private init() {
        checkAuthorizationStatus()
    }
    
    private func checkAuthorizationStatus() {
        authorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
        isAuthorized = authorizationStatus == .authorized
    }
    
    func requestAccess() async -> Bool {
        do {
            let granted = try await store.requestAccess(for: .contacts)
            await MainActor.run {
                self.isAuthorized = granted
                self.authorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
            }
            if granted {
                await loadContacts()
            }
            return granted
        } catch {
            print("Contacts access error: \(error)")
            return false
        }
    }
    
    func loadContacts() async {
        guard isAuthorized else { return }
        
        // Run contact fetching on background thread
        let fetchedContacts = await Task.detached { [store] () -> [ContactInfo] in
            let keysToFetch: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactIdentifierKey as CNKeyDescriptor
            ]
            
            let request = CNContactFetchRequest(keysToFetch: keysToFetch)
            request.sortOrder = .givenName
            
            var contacts: [ContactInfo] = []
            
            do {
                try store.enumerateContacts(with: request) { contact, _ in
                    let info = ContactInfo(
                        id: contact.identifier,
                        fullName: "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces),
                        firstName: contact.givenName,
                        lastName: contact.familyName,
                        phoneNumbers: contact.phoneNumbers.map { $0.value.stringValue },
                        emailAddresses: contact.emailAddresses.map { $0.value as String },
                        organization: contact.organizationName.isEmpty ? nil : contact.organizationName
                    )
                    
                    // Only include contacts with a name
                    if !info.fullName.isEmpty {
                        contacts.append(info)
                    }
                }
            } catch {
                print("Failed to fetch contacts: \(error)")
            }
            
            return contacts
        }.value
        
        await MainActor.run {
            self.contacts = fetchedContacts
        }
    }
    
    func searchContacts(query: String) -> [ContactInfo] {
        let lowercasedQuery = query.lowercased()
        return contacts.filter { contact in
            contact.fullName.lowercased().contains(lowercasedQuery) ||
            contact.firstName.lowercased().contains(lowercasedQuery) ||
            contact.lastName.lowercased().contains(lowercasedQuery) ||
            (contact.organization?.lowercased().contains(lowercasedQuery) ?? false)
        }
    }
    
    func findContact(name: String) -> ContactInfo? {
        let results = searchContacts(query: name)
        return results.first
    }
    
    func formatContactsForAI(limit: Int = 20) -> String {
        guard isAuthorized, !contacts.isEmpty else { return "" }
        
        var result = "User's contacts (\(contacts.count) total):\n"
        
        for contact in contacts.prefix(limit) {
            result += "• \(contact.fullName)"
            if let phone = contact.primaryPhone {
                result += " - \(phone)"
            }
            result += "\n"
        }
        
        if contacts.count > limit {
            result += "... and \(contacts.count - limit) more contacts"
        }
        
        return result
    }
}

