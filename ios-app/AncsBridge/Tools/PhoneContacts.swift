import Contacts
import UIKit

/// Source of the address book, so the controller can be tested without the Contacts framework.
protocol ContactSource {
    var hasAccess: Bool { get }
    func requestAccess(_ done: @escaping (Bool) -> Void)
    /// Reads off the main thread and answers on it.
    func all(_ done: @escaping ([ContactEntry]?) -> Void)
    /// A small square JPEG, answered on the main thread.
    func photo(_ id: String, _ done: @escaping (Data?) -> Void)
}

struct PhoneContacts: ContactSource {
    var hasAccess: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .authorized || status == .limited
    }

    func requestAccess(_ done: @escaping (Bool) -> Void) {
        CNContactStore().requestAccess(for: .contacts) { granted, _ in DispatchQueue.main.async { done(granted) } }
    }

    private static var keys: [CNKeyDescriptor] {
        [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
         CNContactOrganizationNameKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactImageDataAvailableKey as CNKeyDescriptor]
    }

    private static func name(_ contact: CNContact) -> String {
        CNContactFormatter.string(from: contact, style: .fullName) ?? contact.organizationName
    }

    func all(_ done: @escaping ([ContactEntry]?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            var entries: [ContactEntry] = []
            let request = CNContactFetchRequest(keysToFetch: Self.keys)
            let ok = (try? CNContactStore().enumerateContacts(with: request) { contact, _ in
                for phone in contact.phoneNumbers {
                    entries.append(ContactEntry(name: Self.name(contact), number: phone.value.stringValue,
                                                photoID: contact.imageDataAvailable ? contact.identifier : nil))
                }
            }) != nil
            DispatchQueue.main.async { done(ok ? entries : nil) }
        }
    }

    static let photoSide = 112.0

    func photo(_ id: String, _ done: @escaping (Data?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let contact = try? CNContactStore().unifiedContact(withIdentifier: id, keysToFetch: [CNContactThumbnailImageDataKey as CNKeyDescriptor])
            let small = contact?.thumbnailImageData.flatMap(UIImage.init(data:)).flatMap(Self.square)
            DispatchQueue.main.async { done(small) }
        }
    }

    private static func square(_ image: UIImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let scale = photoSide / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: photoSide, height: photoSide), format: format).image { _ in
            image.draw(in: CGRect(x: (photoSide - size.width) / 2, y: (photoSide - size.height) / 2, width: size.width, height: size.height))
        }.jpegData(compressionQuality: 0.6)
    }

    /// Numbers of the contacts called exactly `name`, mobiles alone when there are any.
    static func numbers(named name: String) -> [String] {
        guard PhoneContacts().hasAccess, !name.isEmpty,
              let found = try? CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name),
                                                                keysToFetch: keys) else { return [] }
        let phones = found.filter { Self.name($0) == name }.flatMap(\.phoneNumbers)
        let mobiles = phones.filter { $0.label == CNLabelPhoneNumberMobile || $0.label == CNLabelPhoneNumberiPhone }
        return (mobiles.isEmpty ? phones : mobiles).map(\.value.stringValue)
    }
}
