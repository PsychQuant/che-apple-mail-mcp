import Foundation

/// add-smart-mailboxes (#763): reads Mail's smart mailbox store.
///
/// Smart mailboxes exist only in `MailData/SyncedSmartMailboxes.plist`; neither the
/// Envelope Index nor Mail's AppleScript dictionary has them, so there is no fallback.
/// `SmartMailboxesLocalProperties.plist` holds per-mailbox local state keyed by
/// MailboxID; only `MailboxUnreadCount` is read from it.
public struct SmartMailboxStore: Sendable {
    public struct Listed: Equatable, Sendable {
        public var mailbox: SmartMailbox
        /// Mail's own unread count for this smart mailbox; nil when Mail has not stored one.
        public var unreadCount: Int?
        /// True when the smart mailbox sits inside a smart mailbox folder (its sidebar row is
        /// then below the top level of the section).
        public var inFolder: Bool = false
    }

    public static let syncedFileName = "SyncedSmartMailboxes.plist"
    public static let localPropertiesFileName = "SmartMailboxesLocalProperties.plist"

    /// `MailData` under the active `V*` directory; follows `mailStoragePathOverride` in tests.
    public static var defaultDirectory: String {
        EnvelopeIndexReader.mailStoragePath + "/MailData"
    }

    public let directory: String

    public init(directory: String = SmartMailboxStore.defaultDirectory) {
        self.directory = directory
    }

    /// Every smart mailbox, depth-first, including those inside smart mailbox folders.
    /// Folders themselves (entries without criteria) are walked, not listed.
    public func list() throws -> [Listed] {
        let root = try readPlist(Self.syncedFileName)
        guard let entries = root as? [Any] else {
            throw SmartMailboxError.storeUnreadable("\(Self.syncedFileName) is not an array of mailboxes")
        }
        let unread = readUnreadCounts()
        var result: [Listed] = []
        walk(entries, unread: unread, into: &result)
        guard Set(result.map(\.mailbox.id)).count == result.count else {
            throw SmartMailboxError.storeUnreadable("The smart mailbox store contains a duplicate MailboxID.")
        }
        return result
    }

    private func walk(_ entries: [Any], unread: [String: Int], inFolder: Bool = false, into result: inout [Listed]) {
        for entry in entries {
            guard let dict = entry as? [String: Any] else { continue }
            if dict["MailboxCriteria"] != nil, let mailbox = SmartMailbox.fromPlist(dict) {
                result.append(Listed(mailbox: mailbox, unreadCount: unread[mailbox.id], inFolder: inFolder))
            }
            if let children = dict["MailboxChildren"] as? [Any], !children.isEmpty {
                walk(children, unread: unread, inFolder: true, into: &result)
            }
        }
    }

    private func readPlist(_ name: String) throws -> Any {
        let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name)
        guard let data = try? LocalMailFile.read(url) else {
            throw SmartMailboxError.storeUnreadable(
                "Cannot read \(name) in MailData. Check that the file exists and grant Full Disk Access.")
        }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
            throw SmartMailboxError.storeUnreadable("\(name) is not a valid property list")
        }
        return plist
    }

    /// Missing or malformed local properties only drop the unread counts.
    private func readUnreadCounts() -> [String: Int] {
        guard let root = try? readPlist(Self.localPropertiesFileName) as? [String: Any] else {
            return [:]
        }
        var counts: [String: Int] = [:]
        for (id, value) in root {
            if let count = smartMailboxInteger((value as? [String: Any])?["MailboxUnreadCount"]), count >= 0 {
                counts[id] = count
            }
        }
        return counts
    }
}
