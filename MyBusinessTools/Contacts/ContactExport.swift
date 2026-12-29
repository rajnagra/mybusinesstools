import Contacts
import Foundation

/// The parts of a contact that can be exported.
///
/// Notes aren't here: iOS only lets an app read them with special permission from Apple.
enum ContactField: CaseIterable, Identifiable {
    case name, nickname, phonetic, company, department, jobTitle, phones, emails, addresses, websites, birthday, dates, relations, social, messaging, photo

    var id: Self { self }

    var title: String {
        switch self {
        case .name: "Name"
        case .nickname: "Nickname"
        case .phonetic: "Phonetic Names"
        case .company: "Company"
        case .department: "Department"
        case .jobTitle: "Job Title"
        case .phones: "Phone Numbers"
        case .emails: "Email Addresses"
        case .addresses: "Addresses"
        case .websites: "Websites"
        case .birthday: "Birthday"
        case .dates: "Other Dates"
        case .relations: "Related People"
        case .social: "Social Profiles"
        case .messaging: "Instant Messaging"
        case .photo: "Photo"
        }
    }

    func isFilled(in c: CNContact) -> Bool {
        switch self {
        case .name: [c.namePrefix, c.givenName, c.middleName, c.familyName, c.previousFamilyName, c.nameSuffix].contains { !$0.isEmpty }
        case .nickname: !c.nickname.isEmpty
        case .phonetic: [c.phoneticGivenName, c.phoneticMiddleName, c.phoneticFamilyName, c.phoneticOrganizationName].contains { !$0.isEmpty }
        case .company: !c.organizationName.isEmpty
        case .department: !c.departmentName.isEmpty
        case .jobTitle: !c.jobTitle.isEmpty
        case .phones: !c.phoneNumbers.isEmpty
        case .emails: !c.emailAddresses.isEmpty
        case .addresses: !c.postalAddresses.isEmpty
        case .websites: !c.urlAddresses.isEmpty
        case .birthday: c.birthday != nil || c.nonGregorianBirthday != nil
        case .dates: !c.dates.isEmpty
        case .relations: !c.contactRelations.isEmpty
        case .social: !c.socialProfiles.isEmpty
        case .messaging: !c.instantMessageAddresses.isEmpty
        case .photo: c.imageDataAvailable
        }
    }
}

enum ContactFormat: String, CaseIterable, Identifiable {
    case csv, card

    var id: Self { self }
    var title: String { self == .csv ? "CSV Spreadsheet" : "Contact Cards" }
}

/// Reads contacts and turns the chosen fields into a CSV or contact card (vCard) file.
/// Nothing here changes the user's contacts.
struct ContactExport {
    let contacts: [CNContact]
    let fields: Set<ContactField>

    // MARK: - Reading

    /// Every contact the user has shared with the app, without photos, in the order Contacts shows them.
    static func readAll() throws -> [CNContact] {
        let keys = [
            CNContactIdentifierKey, CNContactTypeKey, CNContactNamePrefixKey, CNContactGivenNameKey, CNContactMiddleNameKey,
            CNContactFamilyNameKey, CNContactPreviousFamilyNameKey, CNContactNameSuffixKey, CNContactNicknameKey,
            CNContactOrganizationNameKey, CNContactDepartmentNameKey, CNContactJobTitleKey, CNContactPhoneticGivenNameKey,
            CNContactPhoneticMiddleNameKey, CNContactPhoneticFamilyNameKey, CNContactPhoneticOrganizationNameKey,
            CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactPostalAddressesKey, CNContactUrlAddressesKey,
            CNContactBirthdayKey, CNContactNonGregorianBirthdayKey, CNContactDatesKey, CNContactRelationsKey,
            CNContactSocialProfilesKey, CNContactInstantMessageAddressesKey, CNContactImageDataAvailableKey,
        ] as [CNKeyDescriptor]
        let request = CNContactFetchRequest(keysToFetch: keys + [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)])
        request.sortOrder = .userDefault
        var found: [CNContact] = []
        try CNContactStore().enumerateContacts(with: request) { contact, _ in found.append(contact) }
        return found
    }

    static func displayName(_ c: CNContact) -> String {
        if let name = CNContactFormatter.string(from: c, style: .fullName), !name.isEmpty { return name }
        return [c.organizationName, c.nickname, c.emailAddresses.first.map { $0.value as String } ?? "", c.phoneNumbers.first?.value.stringValue ?? ""]
            .first { !$0.isEmpty } ?? "No Name"
    }

    // MARK: - Files

    func file(_ format: ContactFormat) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Share", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(format == .csv ? "Contacts.csv" : "Contacts.vcf")
        try (format == .csv ? csv() : cards()).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// One row per contact. Repeated details such as phone numbers get numbered columns, named the way
    /// Google Contacts names them so other address books are more likely to recognize them.
    func csv() -> Data {
        var headers: [String] = []
        var columns: [[String]] = []
        func add(_ header: String, _ value: (CNContact) -> String) {
            headers.append(header)
            columns.append(contacts.map(value))
        }
        /// Adds a numbered set of columns for each item, up to the most any one contact has.
        func addList<T>(_ name: String, _ parts: [String], _ list: (CNContact) -> [T], _ values: (T) -> [String]) {
            let lists = contacts.map(list)
            for i in 0..<(lists.map(\.count).max() ?? 0) {
                let cells = lists.map { $0.indices.contains(i) ? values($0[i]) : [] }
                for (p, part) in parts.enumerated() {
                    headers.append("\(name) \(i + 1) - \(part)")
                    columns.append(cells.map { $0.isEmpty ? "" : $0[p] })
                }
            }
        }

        for field in ContactField.allCases where fields.contains(field) {
            switch field {
            case .name:
                add("Name Prefix", \.namePrefix)
                add("First Name", \.givenName)
                add("Middle Name", \.middleName)
                add("Last Name", \.familyName)
                add("Name Suffix", \.nameSuffix)
                add("Maiden Name", \.previousFamilyName)
            case .nickname:
                add("Nickname", \.nickname)
            case .phonetic:
                add("Phonetic First Name", \.phoneticGivenName)
                add("Phonetic Middle Name", \.phoneticMiddleName)
                add("Phonetic Last Name", \.phoneticFamilyName)
                add("Phonetic Organization Name", \.phoneticOrganizationName)
            case .company:
                add("Organization Name", \.organizationName)
            case .department:
                add("Organization Department", \.departmentName)
            case .jobTitle:
                add("Organization Title", \.jobTitle)
            case .phones:
                addList("Phone", ["Label", "Value"], \.phoneNumbers) { [Self.label($0.label), $0.value.stringValue] }
            case .emails:
                addList("E-mail", ["Label", "Value"], \.emailAddresses) { [Self.label($0.label), $0.value as String] }
            case .addresses:
                addList("Address", ["Label", "Street", "Extended Address", "City", "Region", "Postal Code", "Country"], \.postalAddresses) {
                    let a = $0.value
                    return [Self.label($0.label), a.street, a.subLocality, a.city,
                            [a.subAdministrativeArea, a.state].filter { !$0.isEmpty }.joined(separator: ", "), a.postalCode, a.country]
                }
            case .websites:
                addList("Website", ["Label", "Value"], \.urlAddresses) { [Self.label($0.label), $0.value as String] }
            case .birthday:
                add("Birthday") { Self.day($0.birthday) }
                if contacts.contains(where: { $0.nonGregorianBirthday != nil }) {
                    add("Birthday (Other Calendar)") { Self.day($0.nonGregorianBirthday) }
                }
            case .dates:
                addList("Event", ["Label", "Value"], \.dates) { [Self.label($0.label), Self.day($0.value as DateComponents)] }
            case .relations:
                addList("Relation", ["Label", "Value"], \.contactRelations) { [Self.label($0.label), $0.value.name] }
            case .social:
                addList("Social Profile", ["Service", "Username", "URL"], \.socialProfiles) {
                    [CNSocialProfile.localizedString(forService: $0.value.service), $0.value.username, $0.value.urlString]
                }
            case .messaging:
                addList("IM", ["Service", "Username"], \.instantMessageAddresses) {
                    [CNInstantMessageAddress.localizedString(forService: $0.value.service), $0.value.username]
                }
            case .photo:
                break // A spreadsheet can't hold pictures.
            }
        }

        var text = "\u{FEFF}" // Tells Excel the file is UTF-8, so accents and other scripts survive.
        text += headers.map(Self.cell).joined(separator: ",") + "\r\n"
        for row in contacts.indices {
            text += columns.map { Self.cell($0[row]) }.joined(separator: ",") + "\r\n"
        }
        return Data(text.utf8)
    }

    /// One vCard per contact, in a single file that Contacts, Google, Outlook and others can import.
    func cards() throws -> Data {
        var result = Data()
        let store = fields.contains(.photo) ? CNContactStore() : nil
        for contact in contacts {
            // Work through big address books without holding every photo at once.
            try autoreleasepool {
                var card = try CNContactVCardSerialization.data(with: [chosenParts(of: contact)])
                if let store, contact.imageDataAvailable,
                   let photo = try? store.unifiedContact(withIdentifier: contact.identifier, keysToFetch: [CNContactThumbnailImageDataKey as CNKeyDescriptor]).thumbnailImageData {
                    card = Self.adding(photo, to: card)
                }
                result.append(card)
            }
        }
        return result
    }

    // MARK: - Pieces

    /// A new contact with only the chosen fields, so nothing else can end up in the file.
    private func chosenParts(of c: CNContact) -> CNContact {
        let new = CNMutableContact()
        new.contactType = c.contactType
        for field in fields {
            switch field {
            case .name:
                new.namePrefix = c.namePrefix
                new.givenName = c.givenName
                new.middleName = c.middleName
                new.familyName = c.familyName
                new.previousFamilyName = c.previousFamilyName
                new.nameSuffix = c.nameSuffix
            case .nickname: new.nickname = c.nickname
            case .phonetic:
                new.phoneticGivenName = c.phoneticGivenName
                new.phoneticMiddleName = c.phoneticMiddleName
                new.phoneticFamilyName = c.phoneticFamilyName
                new.phoneticOrganizationName = c.phoneticOrganizationName
            case .company: new.organizationName = c.organizationName
            case .department: new.departmentName = c.departmentName
            case .jobTitle: new.jobTitle = c.jobTitle
            case .phones: new.phoneNumbers = c.phoneNumbers
            case .emails: new.emailAddresses = c.emailAddresses
            case .addresses: new.postalAddresses = c.postalAddresses
            case .websites: new.urlAddresses = c.urlAddresses
            case .birthday:
                new.birthday = c.birthday
                new.nonGregorianBirthday = c.nonGregorianBirthday
            case .dates: new.dates = c.dates
            case .relations: new.contactRelations = c.contactRelations
            case .social: new.socialProfiles = c.socialProfiles
            case .messaging: new.instantMessageAddresses = c.instantMessageAddresses
            case .photo: break // Added to the finished card, because iOS leaves photos out.
            }
        }
        return new
    }

    static func adding(_ photo: Data, to card: Data) -> Data {
        guard var text = String(data: card, encoding: .utf8), !text.contains("\nPHOTO"),
              let end = text.range(of: "END:VCARD", options: .backwards) else { return card }
        let type = photo.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "PNG" : "JPEG"
        // Long lines are split, with a space starting each continuation.
        var rest = Substring("PHOTO;ENCODING=b;TYPE=\(type):" + photo.base64EncodedString())
        var lines = [String(rest.prefix(75))]
        rest = rest.dropFirst(75)
        while !rest.isEmpty {
            lines.append(" " + rest.prefix(74))
            rest = rest.dropFirst(74)
        }
        text.insert(contentsOf: lines.joined(separator: "\r\n") + "\r\n", at: end.lowerBound)
        return Data(text.utf8)
    }

    private static func label(_ label: String?) -> String {
        label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? ""
    }

    /// 1985-03-14, or --03-14 when the year isn't known.
    private static func day(_ date: DateComponents?) -> String {
        guard let date, let month = date.month, let day = date.day else { return "" }
        let end = String(format: "%02d-%02d", month, day)
        guard let year = date.year, year != NSDateComponentUndefined else { return "--" + end }
        return String(format: "%04d-", year) + end
    }

    private static func cell(_ value: String) -> String {
        var value = value
        // Contacts can come from other people, so don't let a spreadsheet run one as a formula.
        if value.range(of: #"^(=|[+\-@]\s*[A-Za-z]+[(|!])"#, options: .regularExpression) != nil { value = "'" + value }
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
