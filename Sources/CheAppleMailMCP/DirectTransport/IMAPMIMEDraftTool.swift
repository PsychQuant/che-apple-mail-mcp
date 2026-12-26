import Foundation
import MailSQLite
import CheMCPKit

/// Only the explicit IMAP branch of create_draft. No Mail composer or
/// local draft writer participates in this operation.
enum IMAPMIMEDraftTool {
    private static let keys: Set<String> = [
        "transport", "account_id", "from_address", "from_name", "to", "cc", "bcc", "subject",
        "body", "format", "signature", "reply_to_message_id", "attachments"
    ]

    static func run(_ arguments: [String: Value], services: DirectTransportServices) async throws -> String {
        guard arguments["transport"] == .string("imap") else {
            throw MailError.invalidParameter("IMAP draft creation requires transport: imap")
        }
        if let extra = arguments.keys.sorted().first(where: { !keys.contains($0) }) {
            throw MailError.invalidParameter("IMAP create_draft does not accept \(AppendDraftTool.printable(extra))")
        }
        if let signature = arguments["signature"], signature != .object(["mode": .string("none")]) {
            throw MailError.invalidParameter("IMAP create_draft cannot apply Mail signatures. Omit signature or use mode none")
        }
        guard let subject = try AppendDraftTool.string(arguments, "subject"),
              let body = try AppendDraftTool.string(arguments, "body"), arguments["to"] != nil else {
            throw MailError.invalidParameter("IMAP create_draft requires to, subject and body")
        }
        let rawFormat = try AppendDraftTool.string(arguments, "format") ?? "plain"
        guard let format = BodyFormat(rawValue: rawFormat) else {
            throw MailError.invalidParameter("IMAP create_draft accepts plain, html or markdown")
        }
        let fromName = try AppendDraftTool.string(arguments, "from_name")
        guard subject.utf8.count <= AppendDraftTool.maxSubjectOctets,
              (fromName?.utf8.count ?? 0) <= AppendDraftTool.maxFromNameOctets,
              safeHeader(subject), fromName.map(safeHeader) ?? true,
              !subject.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw MailError.invalidParameter("IMAP create_draft needs a nonblank subject (up to 2000 bytes), an optional from_name (up to 200 bytes), and single-line headers")
        }
        let parent = try AppendDraftTool.string(arguments, "reply_to_message_id").map(parentID)
        let count = ["to", "cc", "bcc"].reduce(0) { total, field in
            if case .array(let items)? = arguments[field] { return total + items.count }
            return total
        }
        guard (1...AppendDraftTool.maxRecipients).contains(count) else {
            throw MailError.invalidParameter("IMAP create_draft requires 1 to \(AppendDraftTool.maxRecipients) recipients in total")
        }
        let to = try mailboxes(arguments, "to")
        let cc = try mailboxes(arguments, "cc")
        let bcc = try mailboxes(arguments, "bcc")
        if let refusal = AppendDraftTool.refusal(to: to.map(\.address), cc: cc.map(\.address),
                                                 bcc: bcc.map(\.address), subject: subject, body: body, fromName: fromName) {
            throw MailError.invalidParameter(refusal)
        }
        let (account, from) = try sender(arguments, directory: services.stateDirectory)
        if case .array(let paths)? = arguments["attachments"], paths.count > IMAPMIMEDraftAttachment.countLimit {
            throw MailError.invalidParameter("IMAP create_draft accepts at most 50 attachments")
        }
        let paths = try AppendDraftTool.strings(arguments, "attachments")
        let files: [IMAPMIMEDraftAttachment]
        do { files = try await IMAPMIMEDraftAttachment.validate(paths) }
        catch let refusal as AttachmentHomeRule.Refusal { throw MailError.invalidParameter(refusal.reason) }
        // After the sender and the attachments, before the credential and any
        // connection: an HTML body whose text is all hidden has no plain-text
        // alternative (#785).
        if format == .html, !body.isEmpty, IMAPMIMEDraftBody.plainAlternative(body).isEmpty {
            throw MailError.invalidParameter(IMAPMIMEDraftBody.noVisibleText)
        }
        try Task.checkCancellation()
        let environment = AppendDraftTool.Environment(stateDirectory: services.stateDirectory,
                                                      password: services.password, openSession: services.openSession,
                                                      now: Date.init, newID: UUID.init)
        return try await AppendDraftTool.append(account: account, environment) {
            let id = "<\(environment.newID().uuidString)\(from.drop(while: { $0 != "@" }))>"
            var headers = [
                "From: \(mailbox(name: fromName, address: from))",
                encodedText(subject).map { "Subject: \($0)" } ?? DirectDraft.subjectHeader(subject),
                "Date: \(DirectDraft.rfc5322Date(environment.now(), timeZone: .current))",
                "Message-ID: \(id)", "MIME-Version: 1.0"
            ]
            if let parent {
                headers += ["In-Reply-To: \(parent)", "References: \(parent)"]
            }
            for (field, recipients) in [("To", to), ("Cc", cc), ("Bcc", bcc)] where !recipients.isEmpty {
                // #756: fold between complete mailboxes, never inside a quoted
                // display name. Encoded words carry their own continuation.
                let boxes = recipients.map { mailbox(name: $0.name, address: $0.address) }
                let joined = "\(field): " + boxes.joined(separator: ", ")
                headers.append(joined.utf8.count <= DirectDraft.maxLineOctets && !joined.contains("\n")
                               ? joined : "\(field): " + boxes.joined(separator: ",\n "))
            }
            let mime = try IMAPMIMEDraftBody.encode(headers: headers, body: body, format: format, files: files)
            try Task.checkCancellation()
            return DraftMessage.Built(mime: mime, messageID: id)
        }
    }

    private static func sender(_ arguments: [String: Value], directory: URL) throws -> (DirectTransportConfig.Account, String) {
        let id = try AppendDraftTool.string(arguments, "account_id")
        let address = try AppendDraftTool.string(arguments, "from_address")
        guard id != nil || address != nil, id.map({ UUID(uuidString: $0) != nil }) ?? true,
              address.map(AppendDraftTool.isBareAddress) ?? true else {
            throw MailError.invalidParameter("IMAP create_draft needs a configured account_id or a bare from_address")
        }
        let config: DirectTransportConfig
        do {
            guard let loaded = try DirectTransportConfig.load(from: directory.appendingPathComponent(DirectTransportConfig.fileName)) else {
                throw MailError.operationFailed("Direct transport is not configured. Nothing was appended")
            }
            config = loaded
        } catch let problem as DirectTransportConfig.Problem {
            throw MailError.operationFailed("\(problem). Nothing was appended")
        }
        let matches = config.accounts.filter { account in
            (id.map { DirectTransportConfig.equalIgnoringASCIICase(account.accountID, $0) } ?? true)
                && (address.map(account.mayUseFrom) ?? true)
        }
        guard matches.count == 1, let account = matches.first, AppendDraftTool.isBareAddress(account.address) else {
            throw MailError.invalidParameter("The sender must match one configured IMAP account. Specify account_id to disambiguate an allowed alias")
        }
        return (account, address ?? account.address)
    }

    private static func safeHeader(_ text: String) -> Bool {
        !text.unicodeScalars.contains {
            $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029
        }
    }

    private static func mailboxes(_ arguments: [String: Value], _ key: String) throws -> [(name: String?, address: String)] {
        try AppendDraftTool.strings(arguments, key).map { raw in
            guard raw.utf8.count <= DirectDraft.maxLineOctets, safeHeader(raw) else {
                throw MailError.invalidParameter("Invalid \(key) recipient length or control character")
            }
            let parsed = parseRecipient(raw)
            guard AppendDraftTool.isBareAddress(parsed.address),
                  (parsed.name?.utf8.count ?? 0) <= AppendDraftTool.maxFromNameOctets,
                  EmailAddress.singleCanonical(raw) == parsed.address.lowercased() else {
                throw MailError.invalidParameter("Each \(key) entry must be one address with an optional display name of at most 200 bytes. Quote names containing commas")
            }
            return parsed
        }
    }

    /// Encode literal encoded-word delimiters as text. RFC 2047 limits each
    /// word to 75 ASCII characters. A single Swift Character can span many
    /// scalars, so extend #756's chunking to that case without splitting UTF-8.
    private static func encodedText(_ text: String) -> String? {
        guard text.contains("=?") || text.utf8.contains(where: { $0 >= 128 }) else { return nil }
        guard text.contains(where: { $0.utf8.count > 45 }) else { return DirectDraft.encodedWords(text) }
        var chunk = Data()
        var words: [String] = []
        for scalar in text.unicodeScalars {
            if chunk.count + scalar.utf8.count > 45 {
                words.append("=?utf-8?B?\(chunk.base64EncodedString())?=")
                chunk.removeAll(keepingCapacity: true)
            }
            chunk.append(contentsOf: scalar.utf8)
        }
        words.append("=?utf-8?B?\(chunk.base64EncodedString())?=")
        return words.joined(separator: "\n ")
    }

    private static func mailbox(name: String?, address: String) -> String {
        if let name, let encoded = encodedText(name) { return "\(encoded) <\(address)>" }
        return DirectDraft.formatMailbox(name: name, address: address)
    }

    /// One RFC 5322 dot-atom pair, optionally bracketed, with room on the
    /// physical header line. A reply never infers its recipients.
    private static func parentID(_ raw: String) throws -> String {
        let invalid = MailError.invalidParameter("reply_to_message_id must be one Message-ID such as <parent@x.example>")
        guard raw.utf8.count <= DirectDraft.maxLineOctets else { throw invalid }
        let core = raw.hasPrefix("<") && raw.hasSuffix(">") ? raw.dropFirst().dropLast() : raw[...]
        let atoms = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&'*+-/=?^_`{|}~".utf8)
        let halves = core.utf8.split(separator: 64, omittingEmptySubsequences: false)
        guard halves.count == 2, halves.allSatisfy({ half in
            half.split(separator: 46, omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0.allSatisfy(atoms.contains) }
        }), "In-Reply-To: <>".utf8.count + core.utf8.count <= DirectDraft.maxLineOctets else { throw invalid }
        return "<\(core)>"
    }
}
