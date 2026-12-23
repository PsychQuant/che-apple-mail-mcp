import Foundation
import UniformTypeIdentifiers

/// #479 — one file of a direct-written draft, in the form Mail was observed to write for a draft of its
/// own (2026-12-19): a part of a `multipart/related` beside the HTML, which refers to it by `cid:`.
/// The files are checked and read by `IMAPMIMEDraftAttachment`, as the explicit IMAP draft path does.
struct DirectDraftAttachment {
    /// The last path component, octet for octet.
    let name: String
    let contentID = UUID().uuidString
    let bytes: Data

    /// What `messages.flags` carries for a draft with any number of files.
    static let flag: Int64 = 0x400

    /// Folders macOS protects and this process, with Full Disk Access, could read. The direct write
    /// refuses them on top of the shared list, which other tools use and which stays as it is.
    static let refusedLibraryDirectories = [
        "Mail", "Containers/com.apple.mail", "Messages", "Safari", "Containers/com.apple.Safari", "Application Support/AddressBook", "Calendars",
        "Group Containers/group.com.apple.calendar",
    ]
    static let refusedDirectories = refusedLibraryDirectories.map { "\(NSHomeDirectory())/Library/\($0)" }

    // MARK: - The part

    var contentType: String {
        let unknown = "application/octet-stream"
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType?.lowercased(),
              type.utf8.allSatisfy({ Self.isPlain($0) || "/!#$&^+".utf8.contains($0) }),   // RFC 6838 section 4.2
              // These may not be base64 (RFC 2046 sections 5.1 and 5.2).
              !type.hasPrefix("message/"), !type.hasPrefix("multipart/") else { return unknown }
        return type
    }

    /// The part after its boundary line, ending in a line end.
    var part: Data {
        let parameters = nameParameters
        var data = Data("""
            Content-Transfer-Encoding: base64
            Content-Disposition: attachment;
            \t\(parameters.filename)
            Content-Type: \(contentType);
            \t\(parameters.name)
            Content-Id: <\(contentID)>


            """.utf8)
        data.append(bytes.base64EncodedData(options: [.lineLength76Characters, .endLineWithLineFeed]))
        data.append(10)
        return data
    }

    /// Letters, digits, `.`, `_` and `-`.
    private static func isPlain(_ c: UInt8) -> Bool {
        (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || c == 45 || c == 46 || c == 95
    }

    /// As it is, in quotes, or encoded: only the listed characters go out unencoded, so no name can end a
    /// parameter or a line.
    private var nameParameters: (filename: String, name: String) {
        let quotable = Set(" (),+@&=".utf8)
        if name.utf8.allSatisfy(Self.isPlain) { return ("filename=\(name)", "name=\(name)") }
        if name.utf8.allSatisfy({ Self.isPlain($0) || quotable.contains($0) }), name.utf8.first != 32, name.utf8.last != 32 {
            return ("filename=\"\(name)\"", "name=\"\(name)\"")
        }
        let percent = name.utf8.map { Self.isPlain($0) ? String(UnicodeScalar($0)) : String(format: "%%%02X", $0) }.joined()
        return ("filename*=utf-8''\(percent)", "name=\"\(DirectDraft.encodedWords(name))\"")
    }

    // MARK: - The HTML

    private var reference: String {
        "<span class=\"Apple-string-attachment\"><object type=\"application/x-apple-msg-attachment\" width=\"64\" data=\"cid:\(contentID)\"></object></span>"
    }

    /// The caller's body, then the references to the files, then the quote of a reply. Throws `Unusable`
    /// for an HTML body outside the form `StrictHTMLBody` reads, when anything is to be added.
    static func addReferences(to rendered: DirectDraft.RenderedBody, files: [DirectDraftAttachment],
                              quote: DirectDraftReply.Quote?, format: BodyFormat) throws -> DirectDraft.RenderedBody {
        guard !files.isEmpty || quote != nil else { return rendered }
        guard let end = StrictHTMLBody.placeAfterBody(rendered.html) else {
            let added = [files.isEmpty ? nil : "attachments", quote == nil ? nil : "the quote"].compactMap { $0 }
            let wayOut = [files.isEmpty ? nil : "leave the attachments out", quote == nil ? nil : "pass include_original: false"].compactMap { $0 }
            throw DirectDraftReply.Unusable(reason: "\(added.joined(separator: " and ")) can be added only to HTML in a strict form: common mail "
                + "elements, each closed by its own end tag in order, without scripts, forms, svg or unusual comments and attributes; correct "
                + "the body, or \(wayOut.joined(separator: " and "))")
        }
        let references = files.isEmpty ? "" : "<br>" + files.map(\.reference).joined()
        let markup = references + (quote.map(DirectDraftReply.markup) ?? "")
        var html = rendered.html
        html.insert(contentsOf: end == html.endIndex ? markup : markup + "\n", at: end)
        guard let quote, format != .plain else { return DirectDraft.RenderedBody(plain: rendered.plain, html: html) }
        return DirectDraft.RenderedBody(plain: DirectDraftReply.plainText(rendered.plain, then: quote), html: html)
    }
}
