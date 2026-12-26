import Foundation

/// A single email search result from the Envelope Index.
public struct SearchResult: Sendable {
    public let id: Int
    public let subject: String
    public let senderAddress: String
    public let senderName: String
    public let dateReceived: Date
    /// Account's display name (from AccountsMap.plist, may collide across accounts).
    public let accountName: String
    /// Account's globally unique UUID (from `mailboxes.account_id` SQLite join).
    /// Optional for backward compat with callers that construct `SearchResult`
    /// directly. When populated, callers should prefer this over `accountName`
    /// for downstream lookups — `accountName` is the display name which is
    /// non-unique under multi-account-same-display-name configurations (#101).
    public let accountId: String?
    public let mailboxPath: String
    public let isRead: Bool
    public let isFlagged: Bool
    public let toRecipients: [String]
    /// The Cc addresses, in the form of `toRecipients` (#771). Mail's index holds no Bcc rows.
    public let ccRecipients: [String]
    /// Observed type: 5=true, 0=false; unavailable/unsupported evidence=nil.
    public let isDraft: Bool?
    /// The raw `mailboxes.url` of the row's mailbox, which `search_emails` needs to find the
    /// message's `.emlx` for `include_message_id` (#682). `nil` for a result built without one.
    public let mailboxURL: String?

    public init(
        id: Int,
        subject: String,
        senderAddress: String,
        senderName: String,
        dateReceived: Date,
        accountName: String,
        accountId: String? = nil,
        mailboxPath: String,
        isRead: Bool,
        isFlagged: Bool,
        toRecipients: [String],
        ccRecipients: [String] = [],
        isDraft: Bool? = nil,
        mailboxURL: String? = nil
    ) {
        self.id = id
        self.subject = subject
        self.senderAddress = senderAddress
        self.senderName = senderName
        self.dateReceived = dateReceived
        self.accountName = accountName
        self.accountId = accountId
        self.mailboxPath = mailboxPath
        self.isRead = isRead
        self.isFlagged = isFlagged
        self.toRecipients = toRecipients
        self.ccRecipients = ccRecipients
        self.isDraft = isDraft
        self.mailboxURL = mailboxURL
    }
}

/// Parameters for searching emails via SQLite.
public struct SearchParameters: Sendable {
    /// The search query string.
    public var query: String

    /// Which field(s) to search. Default is `.any`.
    public var field: SearchField

    /// Optional account name filter.
    public var accountName: String?

    /// Optional mailbox name filter.
    public var mailbox: String?

    /// Optional start date (inclusive).
    public var dateFrom: Date?

    /// Optional end date (inclusive).
    public var dateTo: Date?

    /// Sort order. Default is `.desc` (newest first).
    public var sort: SortOrder

    /// Maximum number of results. Default is 50.
    public var limit: Int

    public init(
        query: String,
        field: SearchField = .any,
        accountName: String? = nil,
        mailbox: String? = nil,
        dateFrom: Date? = nil,
        dateTo: Date? = nil,
        sort: SortOrder = .desc,
        limit: Int = 50
    ) {
        self.query = query
        self.field = field
        self.accountName = accountName
        self.mailbox = mailbox
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.sort = sort
        self.limit = limit
    }
}

/// Which field(s) to search.
public enum SearchField: String, Sendable {
    case subject
    case sender
    case recipient
    case any
}

/// Sort order for search results.
public enum SortOrder: String, Sendable {
    case asc
    case desc
}
