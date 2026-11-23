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
        walk(entries, unread: unread, into: &result)
        return result
    }

    private func walk(_ entries: [Any], unread: [String: Int], into result: inout [Listed]) {
        for entry in entries {
            guard let dict = entry as? [String: Any] else { continue }
            if dict["MailboxCriteria"] != nil, let mailbox = SmartMailbox.fromPlist(dict) {
                result.append(Listed(mailbox: mailbox, unreadCount: unread[mailbox.id]))
            }
            if let children = dict["MailboxChildren"] as? [Any], !children.isEmpty {
                walk(children, unread: unread, into: &result)
            }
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
            if let count = (value as? [String: Any])?["MailboxUnreadCount"] as? Int { counts[id] = count }
        }
        return counts
    }
}
