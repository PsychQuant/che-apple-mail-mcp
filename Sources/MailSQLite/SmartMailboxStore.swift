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
        let syncedPath = (directory as NSString).appendingPathComponent(Self.syncedFileName)
        let root = try readPlist(at: syncedPath)
        guard let entries = root as? [Any] else {
            throw SmartMailboxError.storeUnreadable("\(Self.syncedFileName) is not an array of mailboxes")
        }
        let unread = readUnreadCounts()
        var result: [Listed] = []
        try walk(entries, unread: unread, into: &result)
        // An id is how every tool names a smart mailbox. Two entries with one id cannot be
        // told apart, so neither is offered: the store is refused as a whole.
        var counts: [String: Int] = [:]
        for listed in result { counts[listed.mailbox.id, default: 0] += 1 }
        if let (id, count) = counts.filter({ $0.value > 1 }).min(by: { $0.key < $1.key }) {
            throw SmartMailboxError.storeUnreadable("\(count) smart mailboxes share the id \(id)")
        }
        return result
    }

    /// `list()`, except that a plist file that does not exist is an empty store. Mail creates
    /// the file with the first smart mailbox, so before a create "no file" means "none yet".
    /// Only a path that is known not to exist (ENOENT) counts: without Full Disk Access the
    /// lookup fails with a permission error instead, and that still throws.
    public func listOrEmptyIfAbsent() throws -> [Listed] {
        let path = (directory as NSString).appendingPathComponent(Self.syncedFileName)
        var info = stat()
        if lstat(path, &info) != 0, errno == ENOENT { return [] }
        return try list()
    }

    /// Lists every entry that carries criteria. An entry that cannot be read as a mailbox
    /// (not a dictionary, criteria without an id or a name, children that are not a list) is
    /// not skipped: a listing with a hole in it would pass for the whole store.
    private func walk(_ entries: [Any], unread: [String: Int], inFolder: Bool = false, into result: inout [Listed]) throws {
        for entry in entries {
            guard let dict = entry as? [String: Any] else {
                throw SmartMailboxError.storeUnreadable("\(Self.syncedFileName) holds an entry that is not a mailbox")
            }
            if dict["MailboxCriteria"] != nil {
                guard let mailbox = SmartMailbox.fromPlist(dict) else {
                    throw SmartMailboxError.storeUnreadable("\(Self.syncedFileName) holds a smart mailbox without an id or a name")
                }
                result.append(Listed(mailbox: mailbox, unreadCount: unread[mailbox.id], inFolder: inFolder))
            }
            guard let children = dict["MailboxChildren"] else {
                // Neither criteria nor children: not a smart mailbox and not shown to be a folder.
                guard dict["MailboxCriteria"] != nil else {
                    throw SmartMailboxError.storeUnreadable("\(Self.syncedFileName) holds an entry that is neither a smart mailbox nor a folder")
                }
                continue
            }
            guard let list = children as? [Any] else {
                throw SmartMailboxError.storeUnreadable("\(Self.syncedFileName) holds a mailbox whose children are not a list")
            }
            try walk(list, unread: unread, inFolder: true, into: &result)
        }
    }

    private func readPlist(at path: String) throws -> Any {
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch let error as NSError {
            let underlying = (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
            if error.code == NSFileReadNoPermissionError || underlying == Int(EPERM) || underlying == Int(EACCES) {
                throw SmartMailboxError.storeUnreadable(
                    "cannot read \(Self.syncedFileName): permission denied — grant Full Disk Access to this server")
            }
            if error.code == NSFileReadNoSuchFileError || underlying == Int(ENOENT) {
                throw SmartMailboxError.storeUnreadable(
                    "\(Self.syncedFileName) does not exist — Mail has no smart mailboxes store on this account")
            }
            throw SmartMailboxError.storeUnreadable("cannot read \(Self.syncedFileName): \(error.localizedDescription)")
        }
        do {
            return try PropertyListSerialization.propertyList(from: data, format: nil)
        } catch {
            throw SmartMailboxError.storeUnreadable("\(Self.syncedFileName) is not a valid property list")
        }
    }

    /// Missing or malformed local properties only drop the unread counts.
    private func readUnreadCounts() -> [String: Int] {
        let path = (directory as NSString).appendingPathComponent(Self.localPropertiesFileName)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return [:]
        }
        var counts: [String: Int] = [:]
        for (id, value) in root {
            // A plist integer only: a boolean or a real is not a count.
            if let count = SmartMailboxPlistScalar.int((value as? [String: Any])?["MailboxUnreadCount"]) { counts[id] = count }
        }
        return counts
    }
}
