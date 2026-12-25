import Contacts

@MainActor
enum ContactTools {
    static let all: [Tool] = [
        Tool(name: "find_contacts", group: .contacts,
             description: "Finds contacts by name, at most 20.",
             schema: object(["name": text("All or part of the name")], required: ["name"]),
             run: find),
        Tool(name: "create_contact", group: .contacts,
             description: "Adds a contact.",
             schema: object([
                 "given_name": text("First name"),
                 "family_name": text("Last name"),
                 "company": text("Company"),
                 "phone": text("Phone number"),
                 "email": text("Email address"),
             ], required: ["given_name"]),
             asks: true,
             run: create),
    ]

    private static func find(_ args: Args) async throws -> ToolOutput {
        let keys = [
            CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
            CNContactPhoneNumbersKey, CNContactEmailAddressesKey, CNContactBirthdayKey,
        ] as [CNKeyDescriptor]
        let matches = try CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingName: try args.need("name")), keysToFetch: keys)
        return .json(matches.prefix(20).map { contact -> [String: Any] in
            var item: [String: Any] = [
                "given_name": contact.givenName,
                "family_name": contact.familyName,
                "company": contact.organizationName,
                "phones": contact.phoneNumbers.map { $0.value.stringValue },
                "emails": contact.emailAddresses.map { $0.value as String },
            ]
            if let month = contact.birthday?.month, let day = contact.birthday?.day { item["birthday"] = "\(month)/\(day)" }
            return item
        })
    }

    private static func create(_ args: Args) async throws -> ToolOutput {
        let contact = CNMutableContact()
        contact.givenName = try args.need("given_name")
        contact.familyName = args.string("family_name") ?? ""
        contact.organizationName = args.string("company") ?? ""
        if let phone = args.string("phone") {
            contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone))]
        }
        if let email = args.string("email") {
            contact.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: email as NSString)]
        }
        let request = CNSaveRequest()
        request.add(contact, toContainerWithIdentifier: nil)
        try CNContactStore().execute(request)
        return .text("Added \(contact.givenName) \(contact.familyName).")
    }
}
