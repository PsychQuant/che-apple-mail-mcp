import Foundation
import MailSQLite

/// Read only the fields each tool can return. In particular, never pass a
/// preference dictionary or a decoder error (which can quote it) to the client.
struct LocalMailReaders: Sendable {
    static let live = LocalMailReaders(home: FileManager.default.homeDirectoryForCurrentUser,
                                       mailInfo: URL(fileURLWithPath: "/System/Applications/Mail.app/Contents/Info.plist"))

    let home: URL
    let mailInfo: URL

    private var mailData: URL { home.appendingPathComponent("Library/Mail/V10/MailData") }
    private var cloud: URL { home.appendingPathComponent("Library/Mobile Documents/com~apple~mail/Data/V4") }
    private enum Failure: Error { case unavailable }

    func read(_ tool: String, name: String? = nil) throws -> Any {
        do {
            switch tool {
            case "list_signatures": return try signatures().rows.map { ["name": $0.SignatureName] }
            case "get_signature": return try signature(name: name)
            case "list_rules": return try rules().map { ["name": $0.RuleName] }
            case "get_rule_details": return try ruleDetails(name: name)
            case "list_smtp_servers": return try smtpServers()
            case "get_mail_app_info": return try appInfo()
            default: throw Failure.unavailable
            }
        } catch {
            throw MailError.operationFailed("LOCAL_DATA_UNAVAILABLE: \(tool): " +
                "Mail's local settings are missing, unreadable, ambiguous or unsupported.")
        }
    }

    private func plist<T: Decodable>(_ type: T.Type, at url: URL) throws -> T? {
        guard let bytes = try LocalMailFile.read(url) else { return nil }
        return try PropertyListDecoder().decode(type, from: bytes)
    }

    private func checkName(_ name: String) throws {
        guard name.utf8.count <= 4096, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw Failure.unavailable
        }
    }

    private struct Signature: Decodable, Equatable {
        let SignatureName: String
        let SignatureUniqueId: String
    }

    private func signatures() throws -> (rows: [Signature], stores: [URL]) {
        var rows: [Signature]?
        var stores: [URL] = []
        for base in [mailData, cloud] {
            let directory = base.appendingPathComponent("Signatures")
            guard let list = try plist([Signature].self, at: directory.appendingPathComponent("AllSignatures.plist"))
            else { continue }
            if let rows, rows != list { throw Failure.unavailable }
            var ids = Set<UUID>()
            for row in list {
                try checkName(row.SignatureName)
                guard let id = UUID(uuidString: row.SignatureUniqueId),
                      row.SignatureUniqueId.utf8.count == 36, ids.insert(id).inserted else { throw Failure.unavailable }
            }
            rows = list
            stores.append(directory)
        }
        guard let rows else { throw Failure.unavailable }
        return (rows, stores)
    }

    private func signature(name: String?) throws -> [String: String] {
        let (rows, stores) = try signatures()
        let matches = rows.filter { $0.SignatureName == name }
        guard matches.count == 1, let row = matches.first else { throw Failure.unavailable }
        // The filename is derived from a validated UUID, never the caller's name.
        let filename = row.SignatureUniqueId + ".mailsignature"
        var message: Data?
        for directory in stores {
            guard let bytes = try LocalMailFile.read(directory.appendingPathComponent(filename), limit: 1024 * 1024)
            else { throw Failure.unavailable }
            if let message, message != bytes { throw Failure.unavailable }
            message = bytes
        }
        guard let message, let start = RFC822Parser.headerBodySplitOffset(in: message) else {
            throw Failure.unavailable
        }
        let headers = RFC822Parser.parseHeaders(from: message)
        let bytes = Data(message[start...])
        try Self.checkMIME(header: message[..<start], fields: headers, body: bytes)
        let body = MIMEParser.parseBody(bytes, headers: headers)
        let content: String
        if let text = body.textBody { content = text }
        else if let html = body.htmlBody { content = try Self.signatureText(from: html) }
        else { throw Failure.unavailable }
        return ["name": row.SignatureName, "content": content]
    }

    /// The general mail parser recovers the original bytes after transfer
    /// errors. Here they would be indistinguishable from actual signature text.
    private static func checkMIME(header: Data, fields: [String: String], body: Data) throws {
        let keys = String(decoding: header, as: UTF8.self).components(separatedBy: .newlines)
            .compactMap { line -> String? in
                guard let colon = line.firstIndex(of: ":") else { return nil }
                return line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            }
        guard keys.filter({ $0 == "content-type" }).count == 1,
              keys.filter({ $0 == "content-transfer-encoding" }).count <= 1,
              let type = fields["content-type"]?.components(separatedBy: ";").first?.lowercased(),
              ["text/plain", "text/html"].contains(type) else { throw Failure.unavailable }
        switch fields["content-transfer-encoding"]?.lowercased() ?? "7bit" {
        case "7bit", "8bit": break
        case "base64":
            let encoded = body.filter { $0 != 13 && $0 != 10 && $0 != 32 }
            guard Data(base64Encoded: encoded) != nil else { throw Failure.unavailable }
        case "quoted-printable":
            for i in body.indices where body[i] == 61 {
                let rest = body[(i + 1)...]
                if rest.starts(with: [13, 10]) || rest.first == 10 { continue }
                guard rest.count >= 2, rest.prefix(2).allSatisfy({ byte in
                    (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
                }) else { throw Failure.unavailable }
            }
        default: throw Failure.unavailable
        }
    }

    private struct Rule: Decodable, Equatable {
        let RuleName: String
        let RuleId: String?
        let Active: Bool?
        let AllCriteriaMustBeSatisfied: Bool?
        let ShouldStopEvaluatingRules: Bool?
    }

    private func rules() throws -> [Rule] {
        var result: [Rule]?
        for url in [mailData.appendingPathComponent("SyncedRules.plist"),
                    cloud.appendingPathComponent("SyncedRules.plist"),
                    mailData.appendingPathComponent("MessageRules.plist")] {
            guard let list = try plist([Rule].self, at: url) else { continue }
            if let result, result != list { throw Failure.unavailable }
            for rule in list { try checkName(rule.RuleName) }
            result = list
        }
        guard let result else { throw Failure.unavailable }
        return result
    }

    private func ruleDetails(name: String?) throws -> [String: Any] {
        let list = try rules()
        let matches = list.filter { $0.RuleName == name }
        guard matches.count == 1, let rule = matches.first,
              let all = rule.AllCriteriaMustBeSatisfied, let stop = rule.ShouldStopEvaluatingRules
        else { throw Failure.unavailable }
        var active = rule.Active
        if let states = try plist([String: Bool].self, at: mailData.appendingPathComponent("RulesActiveState.plist")) {
            guard let id = rule.RuleId, !id.isEmpty, list.filter({ $0.RuleId == id }).count == 1,
                  let state = states[id], active == nil || active == state else { throw Failure.unavailable }
            active = state
        }
        guard let active else { throw Failure.unavailable }
        return ["name": rule.RuleName, "enabled": active, "all_conditions_must_be_met": all,
                "stop_evaluating_rules": stop]
    }

    private struct MailPreferences: Decodable {
        struct Server: Decodable, Equatable {
            let AccountType: String?
            let AccountName: String
            let Hostname: String
        }
        let DeliveryAccounts: [Server]?
    }

    private func smtpServers() throws -> [[String: String]] {
        var servers: [MailPreferences.Server]?
        for path in ["Library/Containers/com.apple.mail/Data/Library/Preferences/com.apple.mail.plist",
                     "Library/Preferences/com.apple.mail.plist"] {
            guard let source = try plist(MailPreferences.self, at: home.appendingPathComponent(path)),
                  let list = source.DeliveryAccounts else { continue }
            if let servers, servers != list { throw Failure.unavailable }
            servers = list
        }
        guard let servers else { throw Failure.unavailable }
        return try servers.map { server in
            try checkName(server.AccountName)
            guard server.AccountType == nil || server.AccountType == "SMTPAccount",
                  !server.AccountName.contains(":"), LocalAddressParser.validHost(server.Hostname)
            else { throw Failure.unavailable }
            return ["name": server.AccountName, "server_name": server.Hostname]
        }
    }

    private struct BundleInfo: Decodable {
        let CFBundleIdentifier: String
        let CFBundleShortVersionString: String
    }

    private func appInfo() throws -> [String: Any] {
        guard let info = try plist(BundleInfo.self, at: mailInfo),
              info.CFBundleIdentifier == "com.apple.mail" else { throw Failure.unavailable }
        try checkName(info.CFBundleShortVersionString)
        return ["version": info.CFBundleShortVersionString, "fetch_interval_minutes": NSNull(),
                "background_activity_count": NSNull()]
    }

    /// Extract visible text only. Keep markup inert: an attributed-string
    /// HTML importer or a WebView could load external images or styles.
    static func signatureText(from html: String) throws -> String {
        let input = Array(html.utf8)
        var output: [UInt8] = []
        // The hiding elements open around the current position, innermost last: `head` only at
        // the bottom, `template` at any depth. Hidden content is still markup, so its tags are
        // read: a template inside head or inside another template is counted, and an element
        // whose content is text is skipped whole.
        var stack: [String] = []
        var index = 0
        while index < input.count {
            let byte = input[index]
            if !stack.isEmpty && byte != 60 { index += 1; continue }
            if byte == 60 { // <
                if input[index...].starts(with: [60, 33, 45, 45]) { // <!-- ... -->
                    index += 4
                    while index < input.count && !input[index...].starts(with: [45, 45, 62]) { index += 1 }
                    guard index < input.count else { throw Failure.unavailable }
                    index += 3
                    continue
                }
                let start = index + 1
                index = try endOfSignatureTag(input, from: start)
                let inner = input[start..<(index - 1)]
                let closing = inner.first == 47
                // The name runs to a space, `/` or `>` and is compared by ASCII case only, so
                // `<script/>` is a script and KELVIN SIGN is not the letter k.
                let name = String(decoding: (closing ? inner.dropFirst() : inner)
                    .prefix { $0 > 32 && $0 != 47 && $0 != 62 }
                    .map { (65...90).contains($0) ? $0 | 0x20 : $0 }, as: UTF8.self)
                // Text, not markup, up to the element's own end tag. Script and style are never
                // shown; a visible textarea or title shows its text as written.
                if !closing, ["script", "style", "textarea", "title"].contains(name) {
                    let raw = try endOfSignatureRawText(name, input, from: index)
                    if stack.isEmpty, name == "textarea" || name == "title" {
                        appendText(input[index..<raw.content], to: &output)
                    }
                    index = raw.after
                    continue
                }
                if name == "template" {
                    if !closing { stack.append("template") }
                    else if stack.last == "template" { stack.removeLast() }
                } else if name == "head" {
                    if !closing, stack.isEmpty { stack.append("head") }
                    else if closing, stack.last == "head" { stack.removeLast() }
                } else if stack.isEmpty {
                    if (!closing && ["br", "div", "p", "li"].contains(name))
                                || (closing && ["div", "p", "li", "tr"].contains(name)),
                              !output.isEmpty, output.last != 10 {
                        output.append(10)
                    }
                }
            } else if byte == 38, let end = input[index...].prefix(16).firstIndex(of: 59),
                      let value = entity(String(decoding: input[(index + 1)..<end], as: UTF8.self)) {
                output.append(contentsOf: value.utf8)
                index = end + 1
            } else {
                appendText(input[index...index], to: &output)
                index += 1
            }
        }
        guard stack.isEmpty else { throw Failure.unavailable }
        return String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Just past the `>` of the tag whose content starts at `from`, where a `>` inside a quoted
    /// value does not count. A tag without an end makes the signature unreadable.
    private static func endOfSignatureTag(_ input: [UInt8], from: Int) throws -> Int {
        var index = from
        var quote: UInt8?
        while index < input.count {
            let c = input[index]
            index += 1
            if let q = quote { if c == q { quote = nil } }
            else if c == 34 || c == 39 { quote = c }
            else if c == 62 { return index }
        }
        throw Failure.unavailable
    }

    /// Text bytes, with runs of whitespace kept to one space.
    private static func appendText(_ bytes: ArraySlice<UInt8>, to output: inout [UInt8]) {
        for byte in bytes {
            if byte == 9 || byte == 10 || byte == 13 || byte == 32 {
                if !output.isEmpty, output.last != 32, output.last != 10 { output.append(32) }
            } else { output.append(byte) }
        }
    }

    /// Where the text content that starts at `from` ends (the `<` of the element's end tag) and
    /// where reading goes on (just past that end tag).
    private static func endOfSignatureRawText(_ name: String, _ input: [UInt8], from: Int) throws -> (content: Int, after: Int) {
        let bytes = Array(name.utf8)
        var scan = from
        while scan + 2 + bytes.count < input.count {
            if input[scan] == 60, input[scan + 1] == 47,
               zip(input[(scan + 2)...], bytes).allSatisfy({ ((65...90).contains($0) ? $0 | 0x20 : $0) == $1 }),
               [9, 10, 12, 13, 32, 47, 62].contains(input[scan + 2 + bytes.count]) {
                return (scan, try endOfSignatureTag(input, from: scan + 2 + bytes.count))
            }
            scan += 1
        }
        throw Failure.unavailable
    }

    private static func entity(_ token: String) -> String? {
        switch token {
        case "amp": return "&"
        case "gt": return ">"
        case "lt": return "<"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        default:
            guard token.hasPrefix("#") else { return nil }
            let hex = token.hasPrefix("#x") || token.hasPrefix("#X")
            guard let code = UInt32(token.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                  let scalar = Unicode.Scalar(code), !CharacterSet.controlCharacters.contains(scalar)
            else { return nil }
            return String(scalar)
        }
    }
}
