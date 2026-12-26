import Foundation

/// A reply dictated on the watch: `SOH app SOH sender SOH text`. A call's quick reply has no leading SOH.
/// iOS lets no app send messages by itself, so this opens the chat with the text already written.
struct MessageReply: Equatable {
    enum App: String {
        case messages = "sms", whatsApp = "wa", whatsAppBusiness = "wb"
    }

    let app: App
    let sender: String
    let text: String

    static func isReply(_ payload: String) -> Bool { payload.hasPrefix("\u{1}") }

    init(app: App, sender: String, text: String) {
        self.app = app
        self.sender = sender
        self.text = text
    }

    init?(_ payload: String) {
        let fields = payload.split(separator: "\u{1}", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0].isEmpty, let app = App(rawValue: String(fields[1])),
              !fields[3].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.init(app: app, sender: String(fields[2]), text: String(fields[3]))
    }

    /// `numbers` are the sender's in Contacts. Without exactly one there is no telling who it is,
    /// so the user picks the chat: a message must never open on somebody else.
    func url(numbers: [String], region: String?) -> URL? {
        let candidates = Set((numbers.isEmpty && Self.looksLikeNumber(sender) ? [sender] : numbers).map(Self.dialable))
        let number = candidates.count == 1 ? candidates.first : nil
        guard let body = Self.escape(text) else { return nil }
        switch app {
        case .messages:
            return URL(string: "sms:\(number ?? "")&body=\(body)")
        case .whatsApp, .whatsAppBusiness:
            let scheme = app == .whatsApp ? "whatsapp" : "whatsapp-smb"
            let phone = number.flatMap { Self.international($0, region: region) }.map { "phone=\($0)&" } ?? ""
            return URL(string: "\(scheme)://send?\(phone)text=\(body)")
        }
    }

    private static func looksLikeNumber(_ value: String) -> Bool {
        value.filter(\.isNumber).count >= 5 && value.allSatisfy { $0.isNumber || "+-() .\u{a0}\u{202a}\u{202c}".contains($0) }
    }

    static func dialable(_ value: String) -> String {
        let digits = value.filter { $0.isASCII && $0.isNumber }
        return value.contains("+") ? "+" + digits : digits
    }

    /// WhatsApp needs the country code. Only added where the national format leaves no doubt.
    static func international(_ number: String, region: String?) -> String? {
        if number.hasPrefix("+") { return String(number.dropFirst()) }
        if number.hasPrefix("00") { return String(number.dropFirst(2)) }
        if region == "CO", number.count == 10, number.hasPrefix("3") { return "57" + number }
        return nil
    }

    private static func escape(_ value: String) -> String? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed)
    }
}
