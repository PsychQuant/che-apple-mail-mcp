import Foundation
import Logging
import CheMCPKit
import MailSQLite

/// The two direct tools must use the same state directory (including the
/// submission lock), credential source and transport. Never supplied by MCP.
struct DirectTransportServices: Sendable {
    let stateDirectory: URL
    let password: @Sendable (String) throws -> String?
    let openSession: @Sendable (DirectTransportConfig.Account, String) async throws -> DirectTransportSession

    static let live = Self(
        stateDirectory: ClassificationPolicyStore.defaultDirectory,
        password: { try DirectTransportCredential.read(address: $0) },
        openSession: { try await SwiftMailSession.open(account: $0, password: $1) })
}

/// MCP Server for Apple Mail
final class CheAppleMailMCPServer: Sendable {
    private let server: Server
    private let transport: ShutdownOnWriteFailureTransport
    private let appAccess: MailAccessPolicy
    private let directTransport: DirectTransportServices
    private let localMailReaders: LocalMailReaders
    private let rolesDirectory: URL
    private let mailController = MailController.shared
    private let accountIdentityCache = AccountIdentityCache {
        try await MailController.shared.configuredAccountIdentities()
    }
    private let tools: [Tool]
    /// The tools this instance answers `tools/list` with. For tests.
    var registeredTools: [Tool] { tools }
    /// Owns the Envelope Index reader and retries the open when it failed (#537).
    private let indexProvider: IndexReaderProvider
    /// The reader, or `nil` while it cannot be opened. Asked on every use, so a
    /// read tool that runs after the index becomes available takes the SQLite
    /// fast path without a restart; the retry itself is rate-limited by the
    /// provider (30 s) and logged to stderr.
    private var indexReader: EnvelopeIndexReader? { indexProvider.current() }

    /// The mapping a test passed to `init`; nil in production (#612, #633).
    private let accountMapping: [String: String]?
    private let classificationStore: ClassificationPolicyStore
    private let classificationEngine: ClassificationPlanEngine
    private let classificationLoader: (@Sendable (String) async throws -> ClassificationMessage)?
    /// Builds the per-call Message-ID lookup for `search_emails` with `include_message_id`; nil in
    /// production (the real lookup). A test passes one to count or fail the file reads and the
    /// store-folder listings (#682).
    private let messageIDLookupFactory: (@Sendable () -> MessageIDLookup)?
    /// The `MailData` directory `list_smart_mailboxes` reads; nil in production, where the
    /// store resolves the active `~/Library/Mail/V*/MailData` on each call (#763).
    private let smartMailboxDirectory: String?
    /// The Mail.app whose loctables name the smart mailbox editor's menu entries; nil in
    /// production (the installed Mail.app). A test passes a synthetic bundle (#763).
    private let smartMailboxMailAppPath: String?
    /// What `create_smart_mailbox` and `update_smart_mailbox` ask of Mail; nil in production
    /// (`MailController`). A test passes a stand-in so no script can reach Mail (#763).
    private let smartMailboxControl: (any SmartMailboxMailControl)?

    init(databasePath: String = EnvelopeIndexReader.defaultDatabasePath,
         initialSync: Bool = false,
         classificationDirectory: URL = ClassificationPolicyStore.defaultDirectory,
         classificationLoader: (@Sendable (String) async throws -> ClassificationMessage)? = nil,
         accountMapping: [String: String]? = nil,
         vipMailboxesPath: String? = nil,
         messageIDLookupFactory: (@Sendable () -> MessageIDLookup)? = nil,
         appAccess: MailAccessPolicy? = nil,
         directTransport: DirectTransportServices = .live,
         localMailReaders: LocalMailReaders = .live,
         smartMailboxDirectory: String? = nil,
         smartMailboxMailAppPath: String? = nil,
         smartMailboxControl: (any SmartMailboxMailControl)? = nil) async throws {
        self.appAccess = try appAccess ?? MailAccessPolicy.configured()
        self.directTransport = directTransport
        self.localMailReaders = localMailReaders
        self.rolesDirectory = classificationDirectory
        self.accountMapping = accountMapping
        self.smartMailboxDirectory = smartMailboxDirectory
        self.smartMailboxMailAppPath = smartMailboxMailAppPath
        self.smartMailboxControl = smartMailboxControl
        self.messageIDLookupFactory = messageIDLookupFactory
        self.classificationStore = ClassificationPolicyStore(directory: classificationDirectory)
        self.classificationEngine = ClassificationPlanEngine(store: self.classificationStore)
        self.classificationLoader = classificationLoader
        self.tools = Self.defineTools()
        self.server = Server(
            name: "che-apple-mail-mcp",
            version: AppVersion.current,
            capabilities: .init(tools: .init())
        )
        // #349-B: a stdout write failure ends the session instead of leaving
        // the server executing mutations whose responses vanish.
        self.transport = ShutdownOnWriteFailureTransport(
            // No limit on the length: past the 16 MiB of the SDK a message ends the server without an answer.
            wrapping: StdioTransport(maximumMessageLength: .max), logger: Logger(label: "che-apple-mail-mcp"))

        // The SQLite reader is optional. Only auto permits native fallback
        // when it is unavailable. The provider first tries to open here, so a
        // startup failure is logged as before (now with the FDA probe result
        // added); it keeps retrying after that (#537). Unless a test passes
        // `accountMapping` (#612), the account mapping is read from AccountsMap.plist
        // inside `EnvelopeIndexReader.init`, not via AppleScript, so startup is not
        // blocked on Mail.
        //
        // Every failure surfaces to stderr so users can diagnose silent perf
        // degradation (#69 — without this log, every read tool silently
        // bypasses the SQLite + .emlx fast path with no observable cause).
        // The FDA probe reads the same path as the open, so a probe started
        // against a test-owned path never touches the user's index (#329 verify).
        self.indexProvider = IndexReaderProvider(
            open: { try EnvelopeIndexReader(databasePath: databasePath, accountMapping: accountMapping,
                                            vipMailboxesPath: vipMailboxesPath) },
            probe: { FDAStatus.probeDetail(path: databasePath) },
            log: { Diagnostics.emit($0) })
        _ = indexProvider.current()

        await registerHandlers()

        // Startup checks our own version file only. Keep the explicit sync
        // option for the stdio probe that simulates a blocked Mail actor.
        let requestSync = initialSync && self.appAccess == .auto
        Task { [mailController] in
            await mailController.warnIfStale()
            if requestSync { _ = try? await mailController.checkForNewMail() }
        }
    }

    func run() async throws {
        // The server exists only now, so the shutdown hook is installed here.
        await transport.setOnWriteFailure { [server] in await server.stop() }
        // Holds back the end of the input until the calls read before it are answered, for 30 seconds at most. After a
        // write that failed it waits for nothing: the hook above stops the server.
        try await server.start(transport: AnsweringTransport(transport))
        try await server.waitUntilFinished()
    }

    // MARK: - Index read failures (#549)

    /// A read the Envelope Index could not complete (prepare or step failure,
    /// database not open). Auto can fall back for these. Resolution answers
    /// such as `accountNotResolvable` and `mailboxNotResolvable` do not.
    static func isIndexReadFailure(_ error: Error) -> Bool {
        if case MailSQLiteError.queryFailed = error { return true }
        return false
    }

    /// Only auto can return nil to a read handler with a Mail fallback.
    private func readIndex(for tool: String) throws -> EnvelopeIndexReader? {
        let reader = indexReader
        if reader == nil, appAccess == .never {
            throw MailAccessPolicy.unavailable(tool, Self.missingIndex)
        }
        return reader
    }

    private static let missingIndex = "The Envelope Index is unavailable. Check Full Disk Access with check_fda."

    private func logIndexFallback(_ tool: String, _ error: Error) throws {
        if appAccess == .never {
            throw MailAccessPolicy.unavailable(tool, "The local index query failed.")
        }
        Diagnostics.emit("SQLite \(tool) fast path failed: \(error.localizedDescription); "
            + "falling through to AppleScript\n")
    }

    /// An absent row and an unreadable file each allow auto to ask Mail.
    /// Keep local paths and raw SQLite errors out of the tool response.
    private func readLocalMessage<T>(_ tool: String, id: String, perItem: Bool = false,
                                     read: (EnvelopeIndexReader, Int) throws -> T?) throws -> T? {
        // The parameter is judged before the index: under `never` a malformed id is a parameter
        // error whether or not the index can be opened.
        if appAccess == .never, Int(id) == nil { throw MailError.invalidParameter("id must be a numeric message id") }
        guard let reader = try readIndex(for: tool) else { return nil }
        guard let rowID = Int(id) else { return nil }
        let cause: FastPathFallthrough
        do {
            if let value = try read(reader, rowID) { return value }
            cause = .rowIdNotIndexed
        } catch {
            if appAccess == .never {
                let reason = Self.isIndexReadFailure(error)
                    ? "The message could not be read from the local index."
                    : "The local .emlx is missing or unreadable. Check the download and Full Disk Access."
                throw MailAccessPolicy.unavailable(tool, reason)
            }
            cause = .error(error.localizedDescription)
        }
        if appAccess == .never {
            throw MailAccessPolicy.unavailable(tool, "The message has no matching local mailbox row.")
        }
        logFastPathFallthrough(tool: tool, rowId: rowID, reason: cause, perItem: perItem)
        return nil
    }

    /// A query that found no attachments is only conclusive for a known
    /// message. In auto preserve the historical, unvalidated metadata result.
    private func indexAttachmentRows(_ tool: String, id: String, perItem: Bool = false) throws
        -> (Int, [[String: Any]], String?)? {
        try readLocalMessage(tool, id: id, perItem: perItem) { reader, rowID in
            let rows = try reader.listAttachments(messageId: rowID)
            let url = try reader.mailboxURL(forMessageId: rowID)
            if url == nil, appAccess == .never { return nil }
            return (rowID, rows, url)
        }
    }

    // MARK: - Tool Definitions

    private static let transportOption: Value = .object([
        "type": .string("string"), "enum": .array([.string("mail"), .string("imap")]),
        "default": .string("mail"),
        "description": .string("mail uses the original Mail operation. imap explicitly requests a configured server account, with no fallback to Mail. Never repeat an unknown result automatically.")
    ])
    private static let expectedMessageIDOption: Value = .object([
        "type": .string("string"),
        "description": .string("IMAP only. If provided, require this exact Message-ID including angle brackets in addition to verifying the local row, account, mailbox, UID and UIDVALIDITY. If omitted, nothing compares the message with the one you looked at: the checks then only establish that row id names one message on the server and did not change during this call.")
    ])
    private static let imapChangeNote = " With transport=imap, supply the configured account address as account_name, the exact indexed mailbox and a positive local row ID. The server verifies UIDVALIDITY, UID and Message-ID, then checks the change. Outcome is confirmed, unchanged or unknown. Do not retry unknown. Mail reflects changes after sync. NOT YET RUN AGAINST A REAL MAIL SERVER: transport=imap has only run against test doubles; until the live result is recorded on issue #790, treat every outcome as unverified."
    private static let draftReceiptNote = " For an unindexed server draft only, replace id with a complete draft_receipt from append_draft or IMAP create_draft and supply account_id. The server rechecks the drafts mailbox and Draft flag."
    private static let draftReceiptOption: Value = .object([
        "type": .string("object"), "description": .string("IMAP only. Original appended result with UID and UIDVALIDITY. Do not combine with id or expected_message_id."),
        "additionalProperties": .bool(false),
        "properties": .object([
            "outcome": .object(["type": .string("string"), "enum": .array([.string("appended")])]),
            "message_id": .object(["type": .string("string")]),
            "mailbox": .object(["type": .string("string")]),
            "uid": .object(["type": .string("integer"), "minimum": .int(1), "maximum": .int(4294967294)]),
            "uid_validity": .object(["type": .string("integer"), "minimum": .int(1), "maximum": .int(4294967295)]),
            "notes": .object(["type": .string("array"), "items": .object(["type": .string("string")])])
        ]),
        "required": .array([.string("outcome"), .string("message_id"), .string("mailbox"), .string("uid"), .string("uid_validity")])
    ])

    static func defineTools() -> [Tool] {
        definedTools().map { tool in
            // #816: the live-check caveat goes on every tool whose record has no passed latest run.
            var annotated = tool
            annotated.description = LiveCheckCaveat.describe(tool.name, tool.description)
            guard let access = ToolAccess.of(tool.name) else { return annotated }
            annotated.annotations = access.annotations
            return annotated
        }
    }

    private static func definedTools() -> [Tool] {
        [
            // Account Tools
            Tool(
                name: "list_accounts",
                description: "List accounts from local Mail directories and AccountsMap.plist. Local rows have account_source=local, enabled=null and identity_complete=false. An unknown address leaves the UUID as the name. If the directory cannot be read or a primary address is missing, auto tries Mail for the configured list (account_source=mail).",
                inputSchema: .object(["type": .string("object"), "properties": .object([
                    "include_configured": .object(["type": .string("boolean"), "default": .bool(false),
                        "description": .string("Require Mail's configured aliases and enabled states. Fails if unavailable or CHE_MAIL_APP_ACCESS=never.")])
                ])])
            ),
            Tool(
                name: "check_fda",
                description: "Check whether Full Disk Access is granted (functionally probes the Apple Mail Envelope Index) and retry opening this server's own index reader now, then report the server's actual state: reader open, just recovered, or still unavailable (with the error and the reconnect step). Returns the exact steps to grant access if not. Use when SQLite-only features (search_emails projection=ids/count, export_emails_markdown) fail with an 'unavailable' error.",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),
            Tool(
                name: "check_accessibility",
                description: "Check whether Accessibility (GUI-scripting) is granted via AXIsProcessTrusted(). Required for the #175 wrapper-free compose path (compose_email / create_draft use mailto + keystrokes so the body isn't wrapped in <blockquote type=\"cite\"> on mobile clients), except when the experimental direct-write create_draft path (CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1) creates the draft — that path needs Full Disk Access and Automation instead, and applies only when the call meets its conditions. Returns status plus steps to grant it. Separate grant from check_fda. If denied, GUI-based composing calls are refused before composition starts; there is no fallback to the removed legacy compose route (#304); use open_mailto for a zero-TCC compose window (no attachments; save or send manually). This does not check Automation permission or guarantee that later GUI steps succeed.",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),
            Tool(
                name: "check_automation",
                description: "Check whether Automation (Apple Events to Mail) is granted TO THIS BINARY — the third TCC axis after check_fda and check_accessibility (#293). Non-prompting probe (AEDeterminePermissionToAutomateTarget, askUserIfNeeded=false). Four states with remediation: granted / denied (recorded -1743 — macOS never re-prompts; System Settings entry or tccutil reset, #288) / not-determined (run any Mail tool to trigger the prompt) / Mail-not-running (open Mail.app first; the probe deliberately has no side effects). Note (#288, #772): macOS checks the process it holds responsible for this server, so osascript working in your shell does NOT mean this binary is authorized. Zero-TCC compose fallback: open_mailto (#287).",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),
            // #465 — read-only view of Mail's own unified log (find where an event chain stops)
            MailLogTool.definition,
            Tool(
                name: "get_account_info",
                description: "Look up a local mail account. Local enabled state is unknown (null) and addresses omit aliases. For configured addresses and enabled state use list_accounts with include_configured=true in auto mode.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account's display name OR email address. If an email-form name is ambiguous across accounts, also pass account_id.")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Mail.app's globally-unique account UUID (from list_accounts / search_emails `account_id`). Optional escape hatch when account_name is an email-form name or ambiguous display name (#202).")])
                    ]),
                    "required": .array([.string("account_name")])
                ])
            ),

            // Mailbox Tools
            Tool(
                name: "list_mailboxes",
                description: "List all mailboxes (folders) for an account",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account's display name OR email address (optional — lists all accounts' mailboxes if omitted). A name that resolves to no account is rejected, not silently expanded to every account.")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Mail.app's globally-unique account UUID (from list_accounts / search_emails `account_id`). Optional escape hatch when account_name is an email-form name or ambiguous display name (#202).")])
                    ])
                ])
            ),
            Tool(
                name: "create_mailbox",
                description: "Create a new mailbox (folder) in an account",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("Name of the new mailbox")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The account to create the mailbox in")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")])
                    ]),
                    "required": .array([.string("name"), .string("account_name")])
                ])
            ),
            Tool(
                name: "delete_mailbox",
                description: "Delete a mailbox (folder) from an account",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("Name of the mailbox to delete")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The account containing the mailbox")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")])
                    ]),
                    "required": .array([.string("name"), .string("account_name")])
                ])
            ),

            // Email Reading Tools
            Tool(
                name: "list_emails",
                description: "List emails in a mailbox. Returns an envelope object {results, returned, limit, truncated} (NOT a bare array): `truncated` is true when more emails matched than `limit` — raise `limit` or narrow the query to retrieve the rest. On the SQLite fast path `truncated` is definitive (limit+1 fetch); on the AppleScript fallback it is a best-effort `returned == limit` heuristic (#204). Each result carries is_draft: true when the message or a copy of it has Mail's draft type (5) or draft flag; false only when it has neither and neither it nor a copy sits in a folder named as drafts; null when that cannot be established, including the AppleScript fallback. A folder name is never evidence of a draft.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name (e.g., 'INBOX')")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). When not empty it selects the account on the local read and on the Mail fallback alike, ahead of account_name (#739).")]),
                        "limit": .object(["type": .string("integer"), "description": .string("Maximum number of emails to return (default: 50)")])
                    ]),
                    "required": .array([.string("mailbox"), .string("account_name")])
                ])
            ),
            Tool(
                name: "get_email",
                description: "Get full content of a specific email. Reads the local .emlx first. In CHE_MAIL_APP_ACCESS=never a header-only partial message returns body_downloaded=false and nudge_delivered=false without asking Mail to download it. Returns HTML by default (preserving links), or plain text/raw source with format parameter. Caveat (#561): the decoding of malformed mail (raw 8-bit bytes in a quoted-printable part, non-ASCII bytes under a us-ascii label) was tested on synthetic messages and has not been compared against a real mailbox.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID (numeric rowId). A rowId present in the Envelope Index is self-addressing — mailbox/account_name are then optional (#299).")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Optional since #299: mailbox name. Omit it for a numeric rowId — the Envelope Index resolves the account's REAL (localized, possibly nested) mailbox path itself, which is what lets the body-materialization nudge be reached from an id alone (export manifests and search summary/ids projections return no account). Supplying it keeps the pre-#299 selector verbatim; if a supplied pair fails AppleScript resolution the call retries once with the derived pair and logs the substitution to stderr.")]),
                        "account_name": .object(["type": .string("string"), "description": .string("Optional since #299: the mail account (display_name). Omit for a numeric rowId — the Envelope Index yields the account UUID, a strictly better selector (globally unique, so immune to the same-display_name collision of #101).")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180). Takes precedence over both account_name and the #299 derived UUID.")]),
                        "format": .object(["type": .string("string"), "description": .string("Content format: 'html' (default, preserves links), 'text' (plain text), 'source' (full MIME)")])
                    ]),
                    "required": .array([.string("id")])
                ])
            ),
            Tool(
                name: "search_emails",
                description: "Search emails across ALL accounts and mailboxes using fast SQLite index (millisecond speed on 250K+ emails). Supports searching by subject, sender, recipient, or all fields. Results include `account_name` (display name) AND `account_id` (Mail.app's globally-unique UUID) — pass `account_id` through to `save_attachment` / other AppleScript-routed tools when the display_name is ambiguous (multi-account-same-display_name configurations — see #101). Returns an envelope object {results, returned, limit, truncated} (NOT a bare array): `truncated` is true when more emails matched than `limit` — raise `limit` or narrow the query to retrieve the rest. On the SQLite fast path `truncated` is definitive (limit+1 fetch); on the AppleScript fallback it is a best-effort `returned == limit` heuristic (#204). For BULK collection (e.g. feeding export_emails_markdown), use `projection: \"ids\"` to get just rowId strings (far smaller payload, no per-row recipient fetch) and `dedup: \"logical\"` to collapse Gmail mailbox duplicates server-side; `projection: \"count\"` returns just the total match count for scoping (#208). Each full and summary result carries is_draft: true when the message or a copy of it has Mail's draft type (5) or draft flag; false only when it has neither and neither it nor a copy sits in a folder named as drafts; null when that cannot be established, including the AppleScript fallback. A folder name is never evidence of a draft. With dedup: logical the flag describes the row kept for each group; ids/count projections are unchanged. Set `include_message_id: true` (default false) to add `message_id` to each full or summary row: the RFC 5322 Message-ID, read from the message's .emlx header block (one file read per row, so it costs more than the default). Three states: a non-empty string is the value (angle brackets kept) and equals what get_email and the batch export report for the same message; the empty string means the message has no Message-ID header, or an empty one; a missing `message_id` key means unknown, in these cases only: no readable .emlx for the row; the file could not be read or its length line could not be parsed (including one over 4096 bytes); the header block does not end within the first 256 KiB of the message (including a larger message whose lines end in lone CR); the value is longer than 4096 bytes; or the row came from the AppleScript fallback, which never fills it. In the middle three get_email may still report a value, because it reads the whole file. Treat a missing key as unknown, not as no Message-ID and not as a new message. The read stops at the end of the header block and never looks at more than the first 256 KiB of a message; the first 4096 bytes of the file are also read to find the length line, whatever they hold. Not valid with projection ids or count. Not yet run against a real mail store (tracked in #682).",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "query": .object(["type": .string("string"), "description": .string("Search query string")]),
                        "field": .object(["type": .string("string"), "description": .string("Search field: 'subject', 'sender', 'recipient', or 'any' (default: 'any' — searches all fields)")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox to search in (optional — omit to search all mailboxes)")]),
                        "account_name": .object(["type": .string("string"), "description": .string("Mail account (optional — omit to search all accounts)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180).")]),
                        "date_from": .object(["type": .string("string"), "description": .string("Start date filter, ISO 8601 (e.g., '2026-01-01')")]),
                        "date_to": .object(["type": .string("string"), "description": .string("End date filter, ISO 8601 (e.g., '2026-03-31')")]),
                        "limit": .object(["type": .string("integer"), "description": .string("Maximum results (default: 50)")]),
                        "sort": .object(["type": .string("string"), "description": .string("Sort order by date: 'desc' (newest first, default) or 'asc' (oldest first)")]),
                        "projection": .object(["type": .string("string"), "description": .string("Result shape: 'full' (default, the {results,returned,limit,truncated} envelope of full objects), 'ids' (envelope whose `results` is an array of message rowId strings only — orders-of-magnitude smaller, for bulk collection feeding export_emails_markdown), 'summary' (envelope whose `results` elements are triage objects with only `id`/`date`/`sender`/`subject`/`mailbox`/`is_draft` — between `ids` and `full`, for human triage without the full per-row cost), or 'count' (just {count}, the total matches ignoring `limit`, for scoping). 'ids'/'summary'/'count' require the SQLite index (#208/#177).")]),
                        "dedup": .object(["type": .string("string"), "description": .string("'none' (default) or 'logical'. 'logical' collapses mailbox-duplicate copies (same subject+sender+date_received, e.g. Gmail INBOX/Archive/All Mail) to one row server-side. Valid with projection 'ids', 'summary', or 'count' — not 'full' (#208/#177). With 'summary', each row's is_draft describes the row kept for its group.")]),
                        "include_message_id": .object(["type": .string("boolean"), "description": .string("Default false. When true, each full or summary row carries `message_id`: a non-empty string is the Message-ID (the value get_email reports), \"\" means the message has no Message-ID header or an empty one, and a missing key means unknown: the value could not be read, is over 4096 bytes, the header block does not end within the first 256 KiB of the message, or the row came from the AppleScript fallback. Reads the .emlx header block per row. Not valid with projection 'ids' or 'count'. Not yet run against a real mail store (#682).")])
                    ]),
                    "required": .array([.string("query")])
                ])
            ),
            Tool(
                name: "get_unread_count",
                description: "Get the number of unread emails",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name (optional)")]),
                        "account_name": .object(["type": .string("string"), "description": .string("Account name (optional)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). When not empty it selects the account on the local read and on the Mail fallback alike, ahead of account_name (#739).")])
                    ])
                ])
            ),

            // Email Action Tools
            Tool(
                name: "mark_read",
                description: "Mark an email as read or unread" + Self.imapChangeNote + Self.draftReceiptNote,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "transport": Self.transportOption,
                        "draft_receipt": Self.draftReceiptOption,
                        "expected_message_id": Self.expectedMessageIDOption,
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "read": .object(["type": .string("boolean"), "description": .string("true=read, false=unread")])
                    ]),
                    "required": .array([.string("mailbox"), .string("account_name"), .string("read")])
                ])
            ),
            Tool(
                name: "flag_email",
                description: "Flag or unflag an email" + Self.imapChangeNote + Self.draftReceiptNote,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "transport": Self.transportOption,
                        "draft_receipt": Self.draftReceiptOption,
                        "expected_message_id": Self.expectedMessageIDOption,
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "flagged": .object(["type": .string("boolean"), "description": .string("true=flag, false=unflag")])
                    ]),
                    "required": .array([.string("mailbox"), .string("account_name"), .string("flagged")])
                ])
            ),
            Tool(
                name: "move_email",
                description: "Move an email to another mailbox" + Self.imapChangeNote,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "transport": Self.transportOption,
                        "expected_message_id": Self.expectedMessageIDOption,
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "from_mailbox": .object(["type": .string("string"), "description": .string("Source mailbox")]),
                        "to_mailbox": .object(["type": .string("string"), "description": .string("Destination mailbox")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")])
                    ]),
                    "required": .array([.string("id"), .string("from_mailbox"), .string("to_mailbox"), .string("account_name")])
                ])
            ),
            Tool(
                name: "delete_email",
                description: "Delete an email (move to trash)" + Self.imapChangeNote,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "transport": Self.transportOption,
                        "expected_message_id": Self.expectedMessageIDOption,
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name")])
                ])
            ),

            // Compose Tools
            Tool(
                name: "compose_email",
                description: composeSignatureToolDescription + " " + "MAILTO_URL_TOO_LONG refuses encoded URLs above 8000 before any Mail query or GUI operation; check_compose_length reports exact body/total size. Create a short or empty-body draft and manually paste the full body in Mail (keep it where the user chooses), or use separately approved smaller messages. Compose and send a new email. The body always comes from Mail's own editor, never from an AppleScript body assignment — that assignment triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\">, which the sender cannot see locally while Gmail and Outlook show it as quoted text (#304). If a preflight eligibility check refuses the call before GUI work starts, it FAILS with a named reason and an alternative and creates/sends nothing. Eight named input/eligibility reasons: encoded mailto URL above 8000 (MAILTO_URL_TOO_LONG); format is not 'plain'; empty subject; Accessibility not granted (grant it, or use open_mailto — zero TCC, no attachments); from_address is not a bare addr-spec; an attachment path contains non-ASCII characters (create the draft without attachments and drag the file in, #220); a to/cc/bcc recipient carries a display name on this SEND (use bare addresses, or create_draft — where display names in to/cc/bcc are supported, #277/#404 — and send from Mail); signature mode named whose name is missing or not unique in Mail (use list_signatures for the exact name, or mode none). If the clean path fails AT the send-keystroke stage the tool does NOT retry (the mail may already be sent — a retry could send a duplicate): it returns an unknown-send-state error telling you to check Sent/Outbox before re-sending (#242).",

                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "signature": ComposeSignatureSelection.schema,
                        "to": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Recipient email addresses. Accepts bare addresses or RFC 5322 mailbox form (Name <a@b.c>, #251); a mailto URL carries addr-spec only (RFC 6068), so on create_draft / update_draft a list carrying ANY display name is filled through the compose window instead — the field is located by its AXIdentifier (Mail.toField / Mail.ccField / Mail.bccField), focused, pasted, Tab-committed, and its tokens are read back before saving (#277 to, #404 cc/bcc); a hidden Bcc field is revealed via View ▸ Bcc Address Field and left visible (result: bcc_field_revealed: true); after saving, cc/bcc addresses are re-read from the draft (result: recipients_verified: true|false + recipients_diff, draft kept either way). On compose_email (a SEND) any display name in to/cc/bcc is REFUSED — a fill that failed on a send would dispatch with missing recipients — use bare addresses, or create a draft and send it from Mail.")]),
                        "subject": .object(["type": .string("string"), "description": .string("Email subject")]),
                        "body": .object(["type": .string("string"), "description": .string("Email body content (interpreted according to 'format')")]),
                        "cc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("CC recipients (optional). Accepts bare addresses or RFC 5322 mailbox form (Name <a@b.c>, #251); a mailto URL carries addr-spec only (RFC 6068), so on create_draft / update_draft a list carrying ANY display name is filled through the compose window instead — the field is located by its AXIdentifier (Mail.toField / Mail.ccField / Mail.bccField), focused, pasted, Tab-committed, and its tokens are read back before saving (#277 to, #404 cc/bcc); a hidden Bcc field is revealed via View ▸ Bcc Address Field and left visible (result: bcc_field_revealed: true); after saving, cc/bcc addresses are re-read from the draft (result: recipients_verified: true|false + recipients_diff, draft kept either way). On compose_email (a SEND) any display name in to/cc/bcc is REFUSED — a fill that failed on a send would dispatch with missing recipients — use bare addresses, or create a draft and send it from Mail.")]),
                        "bcc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("BCC recipients (optional). Accepts bare addresses or RFC 5322 mailbox form (Name <a@b.c>, #251); a mailto URL carries addr-spec only (RFC 6068), so on create_draft / update_draft a list carrying ANY display name is filled through the compose window instead — the field is located by its AXIdentifier (Mail.toField / Mail.ccField / Mail.bccField), focused, pasted, Tab-committed, and its tokens are read back before saving (#277 to, #404 cc/bcc); a hidden Bcc field is revealed via View ▸ Bcc Address Field and left visible (result: bcc_field_revealed: true); after saving, cc/bcc addresses are re-read from the draft (result: recipients_verified: true|false + recipients_diff, draft kept either way). On compose_email (a SEND) any display name in to/cc/bcc is REFUSED — a fill that failed on a send would dispatch with missing recipients — use bare addresses, or create a draft and send it from Mail.")]),
                        "attachments": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Absolute file paths to attach (optional)")]),
                        "format": .object(["type": .string("string"), "enum": .array([.string("plain")]), "description": .string("Body format. \"plain\" is the ONLY supported value and the default when omitted: the body is delivered verbatim through Mail's own editor. \"markdown\" and \"html\" were removed in #304 — no path this server ships today can deliver rich text without assigning the AppleScript html-content property, and that triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\"> (invisible to the sender, shown as quoted text by Gmail and Outlook). This is a product integration limit, not proof of impossibility: #306 reports rich-paste drafts and HTML-combination Sent/received MIME passing. Those ASCII results do not establish other OS versions, CJK, or sending with every flavor (#310). Passing either value fails with that explanation; see #308 / #309 for alternative rich-text architectures.")]),
                        "from_address": .object(["type": .string("string"), "description": .string("Optional — email address (or 'Name <email>') of the account to send FROM. Must match one of your Mail.app accounts' addresses. Omit to use Mail.app's default account. Use list_accounts to discover available email addresses. Clean path supported (#219): the GUI selects this account via the compose window's From popup and READS BACK the selection, comparing addr-spec exactly — any mismatch aborts the call rather than risk sending from the wrong account. Needs Accessibility, and the address must be a bare addr-spec (a quoted local-part cannot be matched safely, so it is refused).")]),
                    ]),
                    "required": .array([.string("to"), .string("subject"), .string("body")])
                ])
            ),
            Tool(
                name: "reply_email",
                description: "Reply to an email. Mail's native reply verb builds the quoted original (correct threading headers and cite block) and only the NEW body is pasted in at the cursor. The body always comes from Mail's own editor, never from an AppleScript body assignment — that assignment triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\">, which the sender cannot see locally while Gmail and Outlook show it as quoted text (#304). When the clean path cannot run, the call FAILS with the reason and an alternative and creates/sends nothing. Three reasons apply here: format is not 'plain'; Accessibility not granted; attachments is non-empty (temporary, #534: attaching after the body paste erased the pasted body and Mail's quote while the call reported success, so any attachment is refused until #608 attaches through Mail's editor — reply with save_as_draft: true and no attachments, then drag the files into the saved reply in Mail). Optionally add extra CC, and save as draft instead of sending. The sender account is chosen by Mail's reply command (no from_address parameter). After a save_as_draft, read the saved draft back to confirm its body is present before sending it (#461).",

                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID to reply to")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "body": .object(["type": .string("string"), "description": .string("Reply content (interpreted according to 'format')")]),
                        "reply_all": .object(["type": .string("boolean"), "description": .string("Reply to all recipients (default: false). Mail builds the recipient list from the original message. With save_as_draft false (the default) the reply is SENT to every recipient of the original — the worst case, not yet checked live — so save it as a draft first (save_as_draft: true) and read its To/Cc before sending.")]),
                        "cc_additional": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Extra CC recipients to add on top of those derived from 'reply_all'. Email addresses (RFC 5322 addr-spec). Also accepts RFC 5322 mailbox form (Name <a@b.c>, #251) - the reply paste path sets recipient names natively (no mailto involved, no path change). Caveat (#609): these recipients are added to the reply after the body is pasted; that this leaves the pasted body and Mail's quote intact is expected from Mail's scripting dictionary but not yet verified live, so read a saved draft back before sending it.")]),
                        "attachments": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Currently refused whenever non-empty (temporary, #534): attaching after the body paste erased the pasted body and Mail's quote while the call reported success. Until #608 attaches through Mail's editor, omit this and pass save_as_draft: true, then open the saved reply from Drafts in Mail and drag the files into it. Kept in the schema so such a call is refused by name rather than ignored.")]),
                        "save_as_draft": .object(["type": .string("boolean"), "description": .string("If true, save the reply as a draft instead of sending it (default: false). Use when you want a human to review before send.")]),
                        "format": .object(["type": .string("string"), "enum": .array([.string("plain")]), "description": .string("Body format. \"plain\" is the ONLY supported value and the default when omitted: the body is delivered verbatim through Mail's own editor. \"markdown\" and \"html\" were removed in #304 — no path this server ships today can deliver rich text without assigning the AppleScript html-content property, and that triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\"> (invisible to the sender, shown as quoted text by Gmail and Outlook). This is a product integration limit, not proof of impossibility: #306 reports rich-paste drafts and HTML-combination Sent/received MIME passing. Those ASCII results do not establish other OS versions, CJK, or sending with every flavor (#310). Passing either value fails with that explanation; see #308 / #309 for alternative rich-text architectures.")]),
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name"), .string("body")])
                ])
            ),
            Tool(
                name: "forward_email",
                description: "Forward an email; the call SENDS the forward unless save_as_draft is true. Mail's native forward verb builds the quoted original and only the NEW body is pasted in at the cursor. Body is optional — omit it for a bare forward, which assigns nothing at all and therefore needs no Accessibility grant. The body always comes from Mail's own editor, never from an AppleScript body assignment — that assignment triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\">, which the sender cannot see locally while Gmail and Outlook show it as quoted text (#304). When the clean path cannot run, the call FAILS with the reason and an alternative and creates/sends nothing. A body that is present must be a string: any other value, null included, is refused as an invalid argument before anything is sent (#674). With a string body the forward goes through the paste path, which has Two reasons of its own to refuse the call (other arguments are validated separately): format is not 'plain'; Accessibility not granted. save_as_draft: true saves the forward as a draft instead (body required: a bare forward with save_as_draft is refused until #673); read the saved draft back to confirm its To recipients and body before sending it (#461). The draft mode has not been run against Mail yet (unit tests only), so check the first saved forward in Mail.",

                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID to forward")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "to": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Recipients to forward to")]),
                        "body": .object(["type": .string("string"), "description": .string("Optional message to add (interpreted according to 'format'). Leave the key out for a forward without a body, which is SENT as it is unless save_as_draft is true. A value that is present must be a string: any other value, null included, is refused by name before anything is sent (#674). Caveat (#609): with a body, the to recipients are added to the forward after the body is pasted, and the forward is sent unless save_as_draft is true; that this leaves the pasted body and Mail's quote intact is expected from Mail's scripting dictionary but not yet verified live.")]),
                        "save_as_draft": .object(["type": .string("boolean"), "description": .string("If true, save the forward as a draft instead of sending it (default: false, which SENDS). Requires a body for now: a forward without a body and save_as_draft: true is refused by name (#673). Use when a human should review before send.")]),
                        "format": .object(["type": .string("string"), "enum": .array([.string("plain")]), "description": .string("Body format. \"plain\" is the ONLY supported value and the default when omitted: the body is delivered verbatim through Mail's own editor. \"markdown\" and \"html\" were removed in #304 — no path this server ships today can deliver rich text without assigning the AppleScript html-content property, and that triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\"> (invisible to the sender, shown as quoted text by Gmail and Outlook). This is a product integration limit, not proof of impossibility: #306 reports rich-paste drafts and HTML-combination Sent/received MIME passing. Those ASCII results do not establish other OS versions, CJK, or sending with every flavor (#310). Passing either value fails with that explanation; see #308 / #309 for alternative rich-text architectures.")]),
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name"), .string("to")])
                ])
            ),

            // Draft Tools
            Tool(
                name: "list_drafts",
                description: "List all draft emails for one account. Each entry carries `subject` and the draft's current numeric `id` (message ROWID), accepted by update_draft.draft_id and delete_email.id. This is not a stable key: autosave or synchronization can replace the row even before the next call. Use a freshly listed id promptly and handle a stale-id refusal; for an unchanged exact subject that is unique in the same account scope, update_draft.subject_match is an alternative content selector, not a permanent identity. Resolves the account's real drafts mailbox via Mail's unified drafts mailbox (works with localized/provider-specific names like Gmail's [Gmail]/草稿 — no hardcoded 'Drafts' lookup, see #174). With mailbox-roles.json, a matching account_id and a verified drafts path, reads the local index and labels each row source=configured. Otherwise the native path requires auto mode.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_name": .object(["type": .string("string"), "description": .string("Mail's AppleScript account name (the account description, e.g. 'Google') — often NOT the email address. Required; may mismatch or be ambiguous — prefer passing `account_id` alongside for reliable matching (mirrors the #101 pattern; account_name is ignored when account_id is non-empty).")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional: Mail.app account UUID, used alongside account_name. Discoverable from list_accounts or search_emails results (the `account_id` field). When non-empty, takes precedence over account_name.")])
                    ]),
                    "required": .array([.string("account_name")])
                ])
            ),
            Tool(
                name: "create_draft",
                description: "transport=imap creates a server draft using the configured sender without opening Mail or sending. Supports named recipients, plain text, HTML, inline Markdown, and local attachments. No Mail signature. Returns message_id and appended, not_appended or unknown. Review before any separate send_draft and never retry unknown automatically. NOT YET RUN AGAINST A REAL MAIL SERVER: transport=imap has only run against test doubles; until the live result is recorded on issue #790, treat every outcome as unverified. The following applies to transport=mail (default). " + composeSignatureToolDescription + " " + "On the GUI path, MAILTO_URL_TOO_LONG refuses encoded URLs above 8000 before any GUI operation; check_compose_length reports exact body/total size. The opt-in direct write has no such limit: when it creates the draft, a long plain body is written in full (a line over 998 octets makes the html part quoted-printable, #588); a markdown or html body has the limit named under format (#477). Create a short or empty-body draft and manually paste the full body in Mail (keep it where the user chooses), or use separately approved smaller messages. Create a new draft email. When Mail is not running, the call opens it in the background, waits up to 20 seconds (then, on the GUI path, up to about 10 more for its old windows), and says so in the result; a Mail that does not start ends the call, and the error says what to do (#887). On the GUI path, success leaves the compose window open for review, manual edits and attachments; autosave or synchronization may change the saved draft ROWID before a later call. No cross-resave stable selector is exposed: both ROWID and RFC Message-ID changed in a controlled Mail resave (#405); do not treat a draft id as permanent. On the GUI path, display-name recipients (Name <email>) in to, cc AND bcc ride the clean path on DRAFTS: each list carrying a display name is omitted from the mailto URL and filled through the compose window — the field is located by its AXIdentifier (Mail.toField / Mail.ccField / Mail.bccField), focused, pasted from the clipboard, Tab-committed, and its tokens read back (count + display names) before the save (#277 to, #404 cc/bcc; needs Accessibility). A hidden Bcc field is revealed via View ▸ Bcc Address Field and deliberately left visible — the result says bcc_field_revealed: true. After the save on the GUI path — only when cc or bcc carried a display name; a bare-address call, and a draft the opt-in direct write created, get no recipients_verified — the draft carrying this subject (newest id wins, #409: another same-subject draft can be selected) has its cc/bcc ADDRESSES re-read and compared with the request: the result says recipients_verified: true, or recipients_verified: false with a recipients_diff JSON object, or recipients_receipt: unavailable when the read could not run — the draft is kept in every case, never deleted. Recipient receipt reads stop on the first failure without retry; only successful NOTFOUND reads are polled (at most three reads with 0.4 seconds between reads). Caveat: that receipt scans every account's drafts mailbox through a cancellable osascript subprocess (#406); when it hits the 45 s deadline the result says unavailable (not \"not found\") and the draft is still saved. Caveat (#408): Mail.toField / Mail.ccField / Mail.bccField were observed on Mail for macOS 27 only. One macOS 27 live run covered a mixed named+bare multi-recipient Cc list with named To/Bcc; Contacts-renamed token behavior and macOS 13–26 field identifiers remain unverified. Field lookup/reveal failure paths include FILLFIELD and BCCREVEAL before the explicit save; GUI cleanup can still fail and leave a window or draft. The body comes from Mail's own editor — or, only with CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1 and a call that meets every condition of the experimental direct-write path (the closed lists in the message-composition spec, Requirement: Direct-write draft path; if any condition fails a plain call that is not a reply takes this GUI path, unless an attachment changed or could not be read in full after it was checked, and a markdown or html call, #477, or a reply, #478, fails instead), from a MIME message written straight into Mail's store, which opens no window and needs Full Disk Access and Automation instead of Accessibility (#472/#475) — never from an AppleScript body assignment — that assignment triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\">, which the sender cannot see locally while Gmail and Outlook show it as quoted text (#304). The opt-in direct write also writes To and Cc display names and Cc recipients into Mail's store; a plain call with any Bcc that is not a reply is not written directly and takes the GUI path (#476), unless an attachment changed after it was checked. NOT YET RUN AGAINST A REAL MAIL STORE: writing cc and display-name recipients directly has only run against test stores; until the live result is recorded on issue #480, treat such a draft's recipients as unverified. If a preflight eligibility check refuses the call before GUI work starts, it FAILS with a named reason and an alternative and creates/sends nothing itself (when the direct write had asked for an upload before, the error says that the upload may already have begun). Eight named input/eligibility reasons (these govern the GUI path; when the opt-in direct write creates the draft, Accessibility, the length limit and the rule on attachment names do not apply): encoded mailto URL above 8000 (MAILTO_URL_TOO_LONG); format is not 'plain' (with CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1, markdown and html are written only by the direct write and, when it does not create the draft, fail with its reason instead of taking the GUI path, #477); empty subject; Accessibility not granted (grant it, or use open_mailto — zero TCC, no attachments); from_address is not a bare addr-spec; an attachment path contains non-ASCII characters (use the opt-in direct write, #479, or create the draft without attachments and drag the file in, #220); a to/cc/bcc recipient carries a display name on a SEND — never on a draft, where display names are GUI-filled (#277/#404) or, with the opt-in direct write, written directly (#476); signature mode named whose name is missing or not unique in Mail (use list_signatures, or mode none). On the GUI path, if a To/Cc/Bcc list contains any display name, that entire list (including bare entries and Bcc addresses) is temporarily written to the system clipboard for GUI filling (the opt-in direct write uses no clipboard). Clipboard-reading apps or Universal Clipboard may obtain it depending on system settings. Restoring prior clipboard contents cannot revoke data already read or synced. Use an all-bare list or enter recipients manually in Mail to avoid this named-list clipboard path. The opt-in direct write also writes attachments (#479), whatever the script of their names: up to 50 files of at most 10 MiB each and 15 MiB together before encoding, each a downloaded regular file given by its absolute path, without symbolic or hard links. With transport=imap and with the opt-in direct write, files in ~/Library and in hidden files or folders of the home directory are refused, except ~/Library/CloudStorage, the iCloud Drive folder itself (not the folders of single apps) and folders there that MAIL_MCP_ATTACHMENT_ROOTS names (it closes every folder it does not name, and never opens those of Mail, Messages, Safari, Contacts and Calendar); such a call ends with an error and takes no other path. A plain call that is not a reply and holds a file it refuses takes the GUI path; a markdown, html or reply call fails with the reason. When the direct write sees that a file changed, or cannot read it in full, after it was checked, the call fails in every format; the GUI path checks and opens the paths itself. Larger files take longer to upload, so the result may say that the upload is pending. An html body must be in the strict form the spec lists (common mail elements, each closed by its own end tag in order) to carry attachments, so HTML that is accepted without them can be refused with them: correct the body or leave the files out. NOT YET RUN AGAINST A REAL MAIL STORE for attachments. Not observed: that Mail lists such a draft without a restart and opens it as an editable draft, that the server keeps it with draft=1 and with its headers, body and files unchanged and without a quote wrapper (type=cite) other than the quote of a reply, that the store passes an integrity check, sending it from Mail, and Mail's own copy of each file under its Attachments folder, which is not written. Until the live result is recorded on issue #480, open such a draft in Mail and check its files before sending. Does NOT thread unless reply_to_message_id is given: without it the tool sets no In-Reply-To/References (the mailto URL it builds adds no header field beyond cc, bcc, subject and body), so a reply drafted that way is a fresh compose — one such draft was observed outside the original conversation (#510). With reply_to_message_id, a transport=mail call needs the opt-in direct write (#478), which sets In-Reply-To and References and quotes the original unless include_original is false. NOT YET RUN AGAINST A REAL MAIL STORE: a reply written directly follows the rows Mail wrote for one reply in a one-message thread; the rows for a reply inside a longer thread and the look of the draft in Mail's conversation view were not observed; until the live result is recorded on issue #480, check such a draft in Mail before sending. Whether Mail honors an In-Reply-To passed through mailto has not been tested. Without the direct write, for a draft whose headers carry the original's In-Reply-To/References, use reply_email with save_as_draft: true — the sender account is chosen by Mail's reply command (no from_address parameter).",

                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "transport": Self.transportOption,
                        "account_id": .object(["type": .string("string"), "description": .string("IMAP only. Configured account UUID. Otherwise from_address must select one configured sender.")]),
                        "from_name": .object(["type": .string("string"), "description": .string("Optional sender display name, IMAP only.")]),
                        "reply_to_message_id": .object(["type": .string("string"), "description": .string("Message-ID of the message this draft answers, with or without angle brackets. Recipients and subject stay explicit: nothing is inferred and no Re: is added. With transport=imap it sets In-Reply-To and References to this id and quotes nothing. With transport=mail it needs the experimental direct write (CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1, #478) and is refused without it: the original is looked up by this id in the local index, in the account of from_address only and not in Junk or Trash, and the call fails when messages there with the id (its sender chooses it) differ in sender, date, subject, thread headers or body (a partly downloaded copy is compared without its body), or when one cannot be read; messages that differ only in something else count as copies. The result names the sender's address, then the display name (received text, cut to \(DirectDraftReply.maxNameScalars) characters) and, when known, the date of the message used. The draft gets In-Reply-To, the References chain (cut to its first id and its last 99 when longer than 100) and, unless include_original is false, the original's text as a quote. When the direct write does not create such a draft the call fails, names why, and never takes the GUI path.")]),
                        "include_original": .object(["type": .string("boolean"), "description": .string("Only with reply_to_message_id on transport=mail. Default true: quote the original after the body, as plain text (its formatting, images and links' markup are left out). Pass false to thread without a quote, for example when the original has no text, is only partly downloaded, the html body is not in the strict form a quote can be added to, or its text is over \(AppendDraftTool.maxBodyOctets) octets.")]),
                        "signature": ComposeSignatureSelection.schema,
                        "to": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Recipient email addresses. Accepts bare addresses or RFC 5322 mailbox form (Name <a@b.c>, #251). On a draft a list carrying ANY display name is omitted from the mailto URL and filled through the compose window: the field is located by its AXIdentifier (Mail.toField), focused, pasted, Tab-committed, and its token COUNT is read back before saving (named tokens are also name-checked; a bare address's token is not, since Mail may render a Contacts card name) — #277/#404, needs Accessibility. Without Accessibility the call fails with a named reason (no legacy fallback exists since #304).")]),
                        "cc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Carbon copy recipients (optional). Accepts bare addresses or RFC 5322 mailbox form (Name <a@b.c>, #251). Bare-address cc rides the mailto URL; a cc list carrying ANY display name is filled through the compose window's Mail.ccField (located by AXIdentifier, focused, pasted, Tab-committed, token count read back) — #404. After the save the draft's cc/bcc ADDRESSES are re-read and compared with the request: the result says recipients_verified: true, or recipients_verified: false with a recipients_diff JSON object, or recipients_receipt: unavailable when that read could not run (#406) — the draft is kept in every case. Needs Accessibility; no legacy fallback exists since #304.")]),
                        "bcc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Blind carbon copy recipients (optional). Same semantics as cc (#404). Mail hides the Bcc field by default: when a display-name bcc is supplied the field is revealed via View ▸ Bcc Address Field, filled through Mail.bccField, and deliberately LEFT VISIBLE afterwards — the result says bcc_field_revealed: true and your Mail shows a Bcc field on new messages from then on.")]),
                        "subject": .object(["type": .string("string"), "description": .string("Email subject")]),
                        "body": .object(["type": .string("string"), "description": .string("Email body content (interpreted according to 'format')")]),
                        "attachments": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Absolute file paths to attach (optional). On transport=imap and on the opt-in direct write: at most 50 downloaded regular files, 10 MiB each and 15 MiB together, without symbolic or hard links; names in any script are kept. On the GUI path: ASCII paths only.")]),
                        "format": .object(["type": .string("string"), "enum": .array([.string("plain"), .string("html"), .string("markdown")]), "description": .string("Default plain. For Mail's editor, plain is the ONLY supported format. HTML and inline Markdown (bold, italic, code, strikethrough, and http, https and mailto links; no headings or lists, whose markers such as # and - stay as literal text), each body at most \(AppendDraftTool.maxBodyOctets) octets of UTF-8 (so is the HTML rendered from Markdown, before Mail's document shell is added), are written by explicit transport=imap whatever CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT holds, or, with transport=mail (explicit or default), only by the experimental direct write (CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1, #477): a draft gets an HTML part and a plain-text part. With transport=mail and without that variable they are refused. When the direct write does not create such a draft the call fails, names why, and never takes the GUI path. NOT YET RUN AGAINST A REAL MAIL STORE: a Markdown or HTML body written directly has only run against test stores; until the live result is recorded on issue #480, treat its rendering in Mail as unverified.")]),
                        "from_address": .object(["type": .string("string"), "description": .string("Optional — email address of the account to save the draft UNDER (sender selection). Must match one of your Mail.app accounts' addresses. Omit to use Mail.app's default account. Use list_accounts to discover available email addresses. Clean path supported (#219): the GUI selects this account via the compose window's From popup and READS BACK the selection, comparing addr-spec exactly — any mismatch aborts the call rather than risk sending from the wrong account. On the GUI path this needs Accessibility (the experimental direct-write path requires from_address and needs Full Disk Access and Automation instead), and the address must be a bare addr-spec (a quoted local-part cannot be matched safely, so it is refused).")]),
                    ]),
                    "required": .array([.string("to"), .string("subject"), .string("body")])
                ])
            ),
            Tool(
                name: "update_draft",
                description: composeSignatureToolDescription + " " + "Replace an existing draft (upsert): locate it by draft_id (from list_drafts) or an EXACT subject_match, create the replacement via the same mechanism and eligibility rules as create_draft, then delete the old draft. A draft_id is a transient message ROWID: autosave or synchronization can change it between list_drafts and this call. On a zero-match id, re-list in the same account scope (if this call was unscoped, choose the intended account with list_accounts first); use subject_match only when the exact subject is unchanged and unique there. There is no automatic id-to-subject retry, and subject_match is not a stable identity key. Order is deliberately create-THEN-delete with a post-create receipt — the failure direction is always toward keeping drafts (worst case both MAY exist, recoverable), never toward losing both; this is the reverse of the naive delete-first flow, chosen for data safety. Ambiguity always refuses: 0 matches (update requires an existing draft — use create_draft for a new one) or >1 matches (candidates {id, subject} are listed; retry with draft_id). Notes: Apple Mail drafts cannot be edited in place, so the replacement is a NEW draft with a NEW id (never reuse the old id); the replacement is created under create_draft's account semantics (default account unless from_address) which may differ from the old draft's account; the body inherits create_draft's refusal contract (#304) — the replacement is refused, and the OLD DRAFT LEFT UNTOUCHED, for any of the named input/eligibility reasons create_draft lists (update_draft has no direct write, so the length reason always applies). Non-ASCII attachment paths are refused before creating the replacement; create a new draft without attachments and drag files into it manually instead. On a draft a custom from_address (#219) and display-name to/cc/bcc recipients (#277/#404 — AX-addressed GUI fill with token read-back; a hidden Bcc field is revealed and left visible, reported as bcc_field_revealed: true) are supported when Accessibility is granted, and the replacement's cc/bcc addresses are re-read after the save (recipients_verified: true|false + recipients_diff in new_draft; the replacement is kept either way; true means the draft the receipt selected by subject — newest id wins, #409 — carried the requested addresses, so on a same-subject update it MAY describe the old draft). Draft scans and the final id+subject deletion run through cancellable osascript subprocesses with a 45-second per-script deadline (#406). Both the recipient receipt and post-create ID receipt stop on the first read failure without retry; only successful reads that have not found the target are polled (at most three reads, 0.4 seconds apart). An unavailable post-create ID receipt keeps the old draft and asks you to inspect Mail before retrying the update. A later macOS 27 live check (#406) covered display-name cc/bcc creation and update with Bcc already visible. Contacts-renamed token behavior and field identifiers on other macOS versions (including macOS 13–26) still require live verification (#408). Deletion moves the old draft to Trash (recoverable). The delete is gated three ways: (a) a post-create RECEIPT re-lists the drafts and requires a NEW id to appear before the old draft is touched (a GUI-path phantom success keeps the old draft, reported as deleted_old:false / not confirmed; under #405 id drift a re-saved OLD draft can also present a new id, so a new id is evidence, not proof, that the replacement exists); (b) when cc/bcc carried a display name (the receipt runs only then), the post-save recipient receipt must not report a definitive mismatch — if it does, the old draft is KEPT and deleted_old:false carries a note that says two drafts MAY exist and that the receipt identifies a draft by subject only (#409), never an instruction to delete; a receipt that could not run (recipients_receipt: unavailable, #406) does not block the delete; (c) the delete predicate conjoins id AND exact subject, so a cross-account id collision cannot delete another account's draft. If deletion fails after a confirmed create, the result reports deleted_old:false with a note matched to what is known (confirmed absent / state unknown / both MAY exist) — nothing is silently lost or over-claimed. If a To/Cc/Bcc list contains any display name, that entire list (including bare entries and Bcc addresses) is temporarily written to the system clipboard for GUI filling. Clipboard-reading apps or Universal Clipboard may obtain it depending on system settings. Restoring prior clipboard contents cannot revoke data already read or synced. Use an all-bare list or enter recipients manually in Mail to avoid this named-list clipboard path.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "signature": ComposeSignatureSelection.schema,
                        "draft_id": .object(["type": .string("string"), "description": .string("Current numeric message ROWID from list_drafts, not a stable key: autosave or synchronization may replace it before this call. Re-list in the same account scope after a zero match, or use subject_match for an unchanged unique subject. Exactly one of draft_id / subject_match is required.")]),
                        "subject_match": .object(["type": .string("string"), "description": .string("EXACT subject equality match (never substring/fuzzy — misfires would delete the wrong draft; must be non-empty — target an empty-subject draft via draft_id). Refuses when 0 or >1 drafts match. Exactly one of draft_id / subject_match is required. This content selector is not a stable identity key: the subject must remain unchanged and unique in the chosen account scope.")]),
                        "account_name": .object(["type": .string("string"), "description": .string("Optional: scope the draft search to one account (Mail's AppleScript account name, e.g. 'Google'). Omit to search all accounts' drafts (same-subject drafts across accounts then refuse as ambiguous). Prefer account_id alongside for reliable matching.")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional: Mail.app account UUID (from list_accounts). When non-empty, takes precedence over account_name for scoping.")]),
                        "to": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Replacement draft recipients — same semantics as create_draft.to (RFC 5322 mailbox form allowed; since update_draft is a draft, display names in to/cc/bcc ride the clean non-wrapped path via AX-addressed GUI fill with Accessibility, #277/#404).")]),
                        "cc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Replacement cc (optional) — same semantics as create_draft.cc (display names supported on drafts, #404).")]),
                        "bcc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Replacement bcc (optional) — same semantics as create_draft.bcc (display names supported on drafts; a hidden Bcc field is revealed and left visible, #404).")]),
                        "subject": .object(["type": .string("string"), "description": .string("Replacement draft subject.")]),
                        "body": .object(["type": .string("string"), "description": .string("Replacement body content (interpreted according to 'format').")]),
                        "attachments": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Absolute file paths to attach to the replacement (optional).")]),
                        "format": .object(["type": .string("string"), "enum": .array([.string("plain")]), "description": .string("Body format. \"plain\" is the ONLY supported value and the default when omitted: the body is delivered verbatim through Mail's own editor. \"markdown\" and \"html\" were removed in #304 — no path this server ships today can deliver rich text without assigning the AppleScript html-content property, and that triggered the reported upstream regression FB11734014, wrapping the whole letter in <blockquote type=\"cite\"> (invisible to the sender, shown as quoted text by Gmail and Outlook). This is a product integration limit, not proof of impossibility: #306 reports rich-paste drafts and HTML-combination Sent/received MIME passing. Those ASCII results do not establish other OS versions, CJK, or sending with every flavor (#310). Passing either value fails with that explanation; see #308 / #309 for alternative rich-text architectures.")]),
                        "from_address": .object(["type": .string("string"), "description": .string("Optional — sender account for the REPLACEMENT draft. Same semantics as create_draft.from_address: verified From popup (#219, read-back gated — a mismatch aborts and leaves the old draft untouched); omit to use the default account.")])
                    ]),
                    "required": .array([.string("to"), .string("subject"), .string("body")])
                ])
            ),

            // Attachment Tools
            Tool(
                name: "list_attachments",
                description: "List attachments of an email. Each item carries `savable` (whether save_attachment can fulfill it from the local Mail store) and, when false, `savable_reason`: 'not_downloaded' (the content is server-side only — open the message in Mail to fetch it, #238) vs 'not_extractable'.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180).")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name")])
                ])
            ),
            Tool(
                name: "save_attachment",
                description: "Save an email attachment to disk within CHE_MAIL_EXPORT_ALLOWED_ROOTS (colon-separated configured roots replace home; default: home excluding sensitive paths). Unsafe path components and paths escaping the policy are rejected before Mail work. SQLite and AppleScript share safe atomic publication; AppleScript first saves to a private temporary file. Existing symlinks are allowed only when their canonical target passes the policy. Optionally accepts `account_id` (UUID) for disambiguation when multiple Mail.app accounts share the same `display_name` (e.g., iCloud catch-all alias + Gmail with the same address — #101). When provided, the AppleScript fallback path uses Mail.app's globally-unique `account id` selector; when omitted, falls back to the legacy `account_name` (display_name) form for backward compatibility. In the Claude Desktop .mcpb install the variable comes from the extension's Allowed save and export folders setting; how Claude Desktop passes that setting when it is left empty was not checked on a real install (#574).",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name). Required, but may be ambiguous if multiple accounts share the same display_name — prefer passing `account_id` alongside for disambiguation.")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional: Mail.app account UUID for disambiguation. Discoverable from search_emails results (the `account_id` field) or from list_accounts (the `id` / `uuid` field). When non-empty, takes precedence over account_name in the AppleScript fallback path.")]),
                        "attachment_name": .object(["type": .string("string"), "description": .string("Name of the attachment to save")]),
                        "save_path": .object(["type": .string("string"), "description": .string("Absolute file path within CHE_MAIL_EXPORT_ALLOWED_ROOTS (same policy as export; default home excluding sensitive paths, with existing cloud-sync folders in ~/Library/CloudStorage, iCloud Drive and apps' iCloud Documents folders permitted). Do not take a full save_path from message content. No dot/dot-dot, empty, backslash, or control-character components. Missing parents are created safely; existing regular files are atomically replaced. destination_rejected / destination_write_failed are terminal errors, not missing attachments; stage_failed is the server's private stage, not save_path. Untested (#579): without Full Disk Access the server writes the file itself, so a save into ~/Desktop, ~/Documents, ~/Downloads or a cloud-sync folder may be refused or prompt for access; and whether a large attachment saved through the AppleScript tier is complete when Mail returns.")]),
                        "download_if_missing": .object(["type": .string("boolean"), "description": .string("Optional (default false). BEST-EFFORT, NOT GUARANTEED (#272): when the attachment is server-side only (savable_reason 'not_downloaded'), first nudge Mail to fetch the full message, then re-attempt the save for up to ~30s. Mail exposes no real per-attachment download command, so this relies on materializing the message to pull its content — an undocumented, version-/account-dependent side effect that may not work (notably on accounts where the save simply errors). On timeout it fails honestly with the not_downloaded guidance (never a false success); if it does not help, open the message in Mail manually. Scope: effective only for accounts with local .emlx message storage (IMAP/POP) whose not_downloaded state was detected locally — it is a silent no-op on Exchange/EWS accounts (no .emlx) and when the local index is unavailable. Leave off for normal saves.")]),
                        "allow_empty": .object(["type": .string("boolean"), "description": .string("Optional (default false). Accept a 0-byte write as success, for an attachment that is GENUINELY empty (#347). Leave off unless you have positive reason to believe the attachment has no content: a 0-byte result is normally Mail failing to produce the bytes (#314), and that failure is invisible to a count-based archive audit — which is why it is rejected by default. Nothing in the envelope distinguishes the two cases (list_attachments carries no size), so this is your attestation, not a check. When it is used, the success string says so explicitly — 'Attachment saved to … (0 bytes — empty write accepted via allow_empty)' — so an archive manifest records which files were accepted this way. Does NOT relax anything else: a missing file or a non-regular save_path is still rejected.")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name"), .string("attachment_name"), .string("save_path")])
                ])
            ),

            // VIP Tools
            Tool(
                name: "list_vip_senders",
                description: "List VIP senders",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),

            // Smart Mailbox Tools (#763)
            Tool(
                name: "list_smart_mailboxes",
                description: "List Mail's smart mailboxes, including those inside smart mailbox folders (the folders themselves are not listed). Reads Mail's SyncedSmartMailboxes.plist directly, never AppleScript (Mail's AppleScript has no smart mailboxes), so it needs Full Disk Access; an unreadable or missing store fails with SMART_MAILBOX_STORE_UNREADABLE, and so does a store with an entry that cannot be read as a mailbox or with two smart mailboxes sharing one id. Each entry: id, name, match (\"all\"|\"any\"), include_sent, include_trash, editable, unread_count (Mail's stored count, or null), in_folder (true when it sits inside a smart mailbox folder; update_smart_mailbox refuses those), criteria. A criterion in the supported mapping is listed as field, qualifier, value with editable:true; a criterion outside the supported mapping is listed raw (field:null, header, qualifier_raw, expression_raw) with editable:false, an entry that cannot be read as a criterion is listed raw with null values, and a smart mailbox is editable only when every criterion is and its stored shape is the standard one.",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),

            Tool(
                name: "list_smart_mailbox_messages",
                description: "List the messages a smart mailbox (by id from list_smart_mailboxes) contains, by evaluating its definition against the Envelope Index. That is the only path: this tool never opens, selects or changes anything in Mail, and a smart mailbox it cannot evaluate fails with a named error and returns no messages. Translatable criteria (closed list): from, any_recipient, subject, date_received, date_last_viewed, flagged, read_status, has_attachment. Named failures, checked in this order: SMART_MAILBOX_NOT_FOUND (unknown id); SMART_MAILBOX_NOT_EVALUABLE (a criterion outside that list, such as entire_message or one list_smart_mailboxes shows raw, or a smart mailbox without the standard shape; the message names every such criterion as criteria[<0-based index>] with its reason; Mail is not asked anything; Mail shows these messages in its window); ENVELOPE_INDEX_UNAVAILABLE (the index could not be opened: grant Full Disk Access, see check_fda); SMART_MAILBOX_EXCLUSIONS_UNRESOLVED (Mail did not establish which mailboxes are junk, trash or sent, so a listing could include messages Mail does not show). A failed SQLite read is also an error, never a partial list. Needs Full Disk Access. Uses Automation only to ask Mail which mailboxes are junk, trash and sent: its account list plus up to two short read-only AppleScript questions per account. Exclusions: junk always, plus trash / sent when the smart mailbox excludes them, each confirmed by Mail; a role Mail names no mailbox for, a named mailbox not found in the Envelope Index, an account list with an unreadable record, and a matching message in a mailbox whose role was not established all fail with SMART_MAILBOX_EXCLUSIONS_UNRESOLVED; exclusions go by the mailbox a message is in, so the list can hold messages Mail does not show (drafts, and Gmail messages that are sent mail only by label); every mailbox of an account Mail no longer lists is excluded; On My Mac mailboxes are kept. Result: messages (the list_emails shape plus date_received (ISO 8601 or null), mailbox (path) and account_name), newest first; truncated; evaluation (always \"sqlite\"). limit: 1-500, default 50; any other value is refused. A date criterion \"in the last N days\" is read as: on or after the start of the local day N-1 days ago, with no upper bound (a date after now matches); this range was not calibrated against what Mail shows at its edges.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The smart mailbox id (MailboxID) from list_smart_mailboxes")]),
                        "limit": .object(["type": .string("integer"), "minimum": .int(1), "maximum": .int(500), "description": .string("Maximum number of messages to return, 1-500 (default: 50). Any other value is refused, not clamped.")])
                    ]),
                    "required": .array([.string("id")])
                ])
            ),

            Tool(
                name: "create_smart_mailbox",
                description: "Create a smart mailbox. This drives Mail's own smart mailbox editor through Accessibility; Mail does not quit and Mail's plist is never written directly. On screen: Mail stays in the background when another app is in front; its editor opens, its menus flash, and it closes again, about 4 to 17 seconds for one to eight criteria and longer on a busy Mac. No keys are sent, and the pointer and the clipboard are not used. Leave Mail's editor alone meanwhile. Needs Accessibility (check_accessibility) and Full Disk Access (the store is read before and after), not Automation; Mail must be running. Arguments: name (non-empty, no control characters), match (\"all\" | \"any\"), include_sent and include_trash (default false: messages in Sent / Trash are left out), criteria (1-20). Criterion fields are a closed list of nine. from, any_recipient, subject, entire_message: qualifier contains | does_not_contain | begins_with | ends_with | is_equal_to, value a string that is not blank (empty or whitespace only) and has no control characters. date_received, date_last_viewed: qualifier in_last, value {amount: 1-9999, unit: \"days\" | \"weeks\"}. flagged: value true | false, no qualifier. read_status: value \"read\" | \"unread\", no qualifier. has_attachment: neither qualifier nor value. Any other field, qualifier or unit is refused with UNSUPPORTED_CRITERION, any malformed value or unknown argument key with INVALID_DEFINITION, before Mail is touched. Every control is read back before the editor is confirmed; on any difference the editor is cancelled and the call fails with a named error (UI_MISMATCH, UI_NOT_FOUND, LOCALIZATION_UNRESOLVED when Mail's own tables do not name the editor's menu entries for the interface language, MAIL_BUSY when Mail has an open window that is not a plain viewer window, such as a message being written, a message window or a sheet: nothing is then opened; ACCESSIBILITY_REQUIRED and SMART_MAILBOX_STORE_UNREADABLE are raised before anything opens). After confirming, Mail's store is read back for up to 5 seconds. Result: id, name, verified. verified true: the stored definition equals the request. verified false: the smart mailbox was created but the stored definition differs; diff lists each difference, and nothing is deleted or reverted. verified \"pending\": the new smart mailbox did not show in the store in time (id is null); it may exist, so check list_smart_mailboxes before calling again, because another call can create a second one. If the editor is not seen to close after it is confirmed, the store decides: the call succeeds when it holds the request (the result then carries panel_left_open:true if the editor could not be closed afterwards: close it in Mail), and otherwise fails, naming any differing definition the store holds and saying to check list_smart_mailboxes. The call is never repeated. Calls to create_smart_mailbox and update_smart_mailbox run one at a time. An explicit null counts as a value, not as an omitted argument. After a create_smart_mailbox that ended without the new smart mailbox showing in the store (verified \"pending\", or an error after the editor was confirmed), another create of the same name fails with SMART_MAILBOX_WRITE_UNCONFIRMED before anything opens, until the store shows that smart mailbox: its late entry could otherwise be reported as the later call's. Mail evaluates the smart mailbox at once, so criteria that match most of a large mail store (a lone does_not_contain, read_status, flagged false) can keep Mail busy for minutes; avoid changing such a smart mailbox repeatedly. The change syncs through iCloud to the user's other devices. Verified on macOS 27 / Mail V10 only. There is no delete tool: delete a smart mailbox in Mail.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("The smart mailbox name: non-empty after trimming, no control characters (newline and tab included)")]),
                        "match": .object(["type": .string("string"), "enum": .array([.string("all"), .string("any")]), "description": .string("Whether a message must meet all criteria or any of them")]),
                        "include_sent": .object(["type": .string("boolean"), "description": .string("Include messages in Sent (default: false)")]),
                        "include_trash": .object(["type": .string("boolean"), "description": .string("Include messages in Trash (default: false)")]),
                        "criteria": .object([
                            "type": .string("array"), "minItems": .int(1), "maxItems": .int(20),
                            "description": .string("1-20 criteria. Each: {field, qualifier?, value?}. Text fields (from, any_recipient, subject, entire_message): qualifier contains | does_not_contain | begins_with | ends_with | is_equal_to, value a non-empty string. Date fields (date_received, date_last_viewed): qualifier in_last, value {amount: 1-9999, unit: days | weeks}. flagged: value true | false. read_status: value read | unread. has_attachment: field only."),
                            "items": .object([
                                "type": .string("object"),
                                "properties": .object([
                                    "field": .object(["type": .string("string"), "enum": .array([.string("from"), .string("any_recipient"), .string("subject"), .string("entire_message"), .string("date_received"), .string("date_last_viewed"), .string("flagged"), .string("read_status"), .string("has_attachment")])]),
                                    "qualifier": .object(["type": .string("string"), "enum": .array([.string("contains"), .string("does_not_contain"), .string("begins_with"), .string("ends_with"), .string("is_equal_to"), .string("in_last")]), "description": .string("Text and date fields only")]),
                                    "value": .object(["description": .string("String (text fields), {amount, unit} (date fields), boolean (flagged), \"read\" | \"unread\" (read_status); omitted for has_attachment")])
                                ]),
                                "required": .array([.string("field")])
                            ])
                        ])
                    ]),
                    "required": .array([.string("name"), .string("match"), .string("criteria")])
                ])
            ),

            Tool(
                name: "update_smart_mailbox",
                description: "Replace the whole definition of an existing smart mailbox (id from list_smart_mailboxes). This drives Mail's own smart mailbox editor through Accessibility; Mail does not quit and Mail's plist is never written directly. On screen: Mail stays in the background when another app is in front; its editor opens, its menus flash, and it closes again, about 4 to 17 seconds for one to eight criteria and longer on a busy Mac. No keys are sent, and the pointer and the clipboard are not used. Leave Mail's editor alone meanwhile. For an update Mail also opens a viewer window when none exists, expands the Smart Mailboxes section of the sidebar when it is collapsed, and selects the smart mailbox there; afterwards it puts the section, the previously selected sidebar row and the window back. Needs Accessibility (check_accessibility) and Full Disk Access (the store is read before and after), not Automation; Mail must be running. Arguments: id, plus the same complete definition as create_smart_mailbox: name (non-empty, no control characters), match (\"all\" | \"any\"), include_sent and include_trash (default false), criteria (1-20). The whole definition is replaced: name, match, both include options and every criterion; a single criterion cannot be added or removed in place. The target is read again immediately before the editor is confirmed; if it changed, disappeared or gained a namesake meanwhile, the editor is cancelled with UI_MISMATCH. Refused before Mail is touched: SMART_MAILBOX_NOT_FOUND (unknown id); SMART_MAILBOX_NAME_AMBIGUOUS (more than one smart mailbox carries the target's current name, and the sidebar row is found by name); SMART_MAILBOX_NOT_EDITABLE (the target holds a criterion list_smart_mailboxes shows with editable:false; replacing the definition would drop it, or the target is inside a smart mailbox folder, in_folder:true). Criterion fields are a closed list of nine. from, any_recipient, subject, entire_message: qualifier contains | does_not_contain | begins_with | ends_with | is_equal_to, value a string that is not blank (empty or whitespace only) and has no control characters. date_received, date_last_viewed: qualifier in_last, value {amount: 1-9999, unit: \"days\" | \"weeks\"}. flagged: value true | false, no qualifier. read_status: value \"read\" | \"unread\", no qualifier. has_attachment: neither qualifier nor value. Any other field, qualifier or unit is refused with UNSUPPORTED_CRITERION, any malformed value or unknown argument key with INVALID_DEFINITION, before Mail is touched. Every control is read back before the editor is confirmed; on any difference the editor is cancelled and the call fails with a named error (UI_MISMATCH, UI_NOT_FOUND, LOCALIZATION_UNRESOLVED when Mail's own tables do not name the editor's menu entries for the interface language, MAIL_BUSY when Mail has an open window that is not a plain viewer window, such as a message being written, a message window or a sheet: nothing is then opened; ACCESSIBILITY_REQUIRED and SMART_MAILBOX_STORE_UNREADABLE are raised before anything opens). After confirming, Mail's store is read back for up to 5 seconds. Result: id, name, verified. verified true: the stored definition equals the request. verified false: the smart mailbox was changed but the stored definition differs; diff lists each difference, and nothing is deleted or reverted. verified \"pending\": the stored definition did not change in time; it may still change, so check list_smart_mailboxes before calling again. If the editor is not seen to close after it is confirmed, the store decides: the call succeeds when it holds the request (the result then carries panel_left_open:true if the editor could not be closed afterwards: close it in Mail), and otherwise fails, naming any differing definition the store holds and saying to check list_smart_mailboxes. The call is never repeated. Calls to create_smart_mailbox and update_smart_mailbox run one at a time. An explicit null counts as a value, not as an omitted argument. After a create_smart_mailbox that ended without the new smart mailbox showing in the store (verified \"pending\", or an error after the editor was confirmed), another create of the same name fails with SMART_MAILBOX_WRITE_UNCONFIRMED before anything opens, until the store shows that smart mailbox: its late entry could otherwise be reported as the later call's. Mail evaluates the smart mailbox at once, so criteria that match most of a large mail store (a lone does_not_contain, read_status, flagged false) can keep Mail busy for minutes; avoid changing such a smart mailbox repeatedly. The result also carries selection_restored:false when the previously selected sidebar row could not be reselected, and ui_restored:false when the section could not be collapsed again or the opened window closed; both are absent otherwise. The change syncs through iCloud to the user's other devices. Verified on macOS 27 / Mail V10 only. There is no delete tool: delete a smart mailbox in Mail.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The smart mailbox id (MailboxID) from list_smart_mailboxes")]),
                        "name": .object(["type": .string("string"), "description": .string("The smart mailbox name: non-empty after trimming, no control characters (newline and tab included)")]),
                        "match": .object(["type": .string("string"), "enum": .array([.string("all"), .string("any")]), "description": .string("Whether a message must meet all criteria or any of them")]),
                        "include_sent": .object(["type": .string("boolean"), "description": .string("Include messages in Sent (default: false)")]),
                        "include_trash": .object(["type": .string("boolean"), "description": .string("Include messages in Trash (default: false)")]),
                        "criteria": .object([
                            "type": .string("array"), "minItems": .int(1), "maxItems": .int(20),
                            "description": .string("1-20 criteria. Each: {field, qualifier?, value?}. Text fields (from, any_recipient, subject, entire_message): qualifier contains | does_not_contain | begins_with | ends_with | is_equal_to, value a non-empty string. Date fields (date_received, date_last_viewed): qualifier in_last, value {amount: 1-9999, unit: days | weeks}. flagged: value true | false. read_status: value read | unread. has_attachment: field only."),
                            "items": .object([
                                "type": .string("object"),
                                "properties": .object([
                                    "field": .object(["type": .string("string"), "enum": .array([.string("from"), .string("any_recipient"), .string("subject"), .string("entire_message"), .string("date_received"), .string("date_last_viewed"), .string("flagged"), .string("read_status"), .string("has_attachment")])]),
                                    "qualifier": .object(["type": .string("string"), "enum": .array([.string("contains"), .string("does_not_contain"), .string("begins_with"), .string("ends_with"), .string("is_equal_to"), .string("in_last")]), "description": .string("Text and date fields only")]),
                                    "value": .object(["description": .string("String (text fields), {amount, unit} (date fields), boolean (flagged), \"read\" | \"unread\" (read_status); omitted for has_attachment")])
                                ]),
                                "required": .array([.string("field")])
                            ])
                        ])
                    ]),
                    "required": .array([.string("id"), .string("name"), .string("match"), .string("criteria")])
                ])
            ),

            // Rule Tools
            Tool(
                name: "list_rules",
                description: "List all mail rules Reads a recognized Mail rules plist first. Missing or unsupported local data requires auto mode and Mail.",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),
            Tool(
                name: "enable_rule",
                description: "Enable or disable a mail rule",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("Name of the rule")]),
                        "enabled": .object(["type": .string("boolean"), "description": .string("true=enable, false=disable")])
                    ]),
                    "required": .array([.string("name"), .string("enabled")])
                ])
            ),
            Tool(
                name: "get_rule_details",
                description: "Get detailed information about a mail rule Reads verified rule and active-state fields locally when available. Only auto mode can request missing data from Mail.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("Name of the rule")])
                    ]),
                    "required": .array([.string("name")])
                ])
            ),
            Tool(
                name: "create_rule",
                description: "Create a new mail rule",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("Name of the rule")]),
                        "conditions": .object(["type": .string("array"), "description": .string("Array of conditions with header, qualifier, expression")]),
                        "actions": .object(["type": .string("object"), "description": .string("Actions: move_message, mark_read, mark_flagged, delete_message")])
                    ]),
                    "required": .array([.string("name")])
                ])
            ),
            Tool(
                name: "delete_rule",
                description: "Delete a mail rule",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("Name of the rule to delete")])
                    ]),
                    "required": .array([.string("name")])
                ])
            ),

            // Mail Check & Sync Tools
            Tool(
                name: "check_for_new_mail",
                description: "Explicitly ask Mail to check for new messages. Startup no longer checks for mail. Requires CHE_MAIL_APP_ACCESS=auto (the default).",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_name": .object(["type": .string("string"), "description": .string("Account to check (optional, checks all if omitted)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from list_accounts / search_emails) — takes precedence over account_name. Lets an email-form account_name resolve to the collision-free UUID selector instead of the account description, avoiding -1728 (#191).")])
                    ])
                ])
            ),
            Tool(
                name: "synchronize_account",
                description: "Ask Mail to synchronize an IMAP account with the server (auto mode only). Local reads reflect the last Mail sync, including after direct writes. Supply account_name (description) and/or account_id (UUID) — at least one is required.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_name": .object(["type": .string("string"), "description": .string("Account to synchronize (the Mail account description). Optional if account_id is supplied (#191).")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Account UUID (from list_accounts / search_emails) — takes precedence over account_name, and can be supplied alone. Lets an email-form account_name resolve to the collision-free UUID selector instead of the account description, avoiding -1728 (#191).")])
                    ])
                    // No `required`: at least one of account_name / account_id is enforced
                    // in the handler (#191 — account_id is a genuine standalone escape hatch).
                ])
            ),

            // Advanced Email Tools
            Tool(
                name: "copy_email",
                description: "Copy an email to another mailbox" + Self.imapChangeNote,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "transport": Self.transportOption,
                        "expected_message_id": Self.expectedMessageIDOption,
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "from_mailbox": .object(["type": .string("string"), "description": .string("Source mailbox")]),
                        "to_mailbox": .object(["type": .string("string"), "description": .string("Destination mailbox")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")])
                    ]),
                    "required": .array([.string("id"), .string("from_mailbox"), .string("to_mailbox"), .string("account_name")])
                ])
            ),
            Tool(
                name: "set_flag_color",
                description: "Set the flag color of an email (0=red, 1=orange, 2=yellow, 3=green, 4=blue, 5=purple, 6=gray, -1=clear)",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "color_index": .object(["type": .string("integer"), "description": .string("Flag color index (0-6, or -1 to clear)")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name"), .string("color_index")])
                ])
            ),
            Tool(
                name: "set_background_color",
                description: "Set the background color of an email (blue, gray, green, none, orange, purple, red, yellow)",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "color": .object(["type": .string("string"), "description": .string("Background color: blue, gray, green, none, orange, purple, red, yellow")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name"), .string("color")])
                ])
            ),
            Tool(
                name: "mark_as_junk",
                description: "Mark an email as junk or not junk",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account (display_name)")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "is_junk": .object(["type": .string("boolean"), "description": .string("true=junk, false=not junk")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name"), .string("is_junk")])
                ])
            ),
            Tool(
                name: "get_email_headers",
                description: "Get all headers of an email",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180).")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name")])
                ])
            ),
            Tool(
                name: "get_email_source",
                description: "Get the raw source of an email",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180).")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name")])
                ])
            ),
            Tool(
                name: "redirect_email",
                description: "Redirect an email (keeps original sender, different from forward)",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID for disambiguation when multiple accounts share a display_name (see #101). From search_emails results.")]),
                        "to": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Recipients to redirect to. Accepts bare addresses or RFC 5322 mailbox form (Name <a@b.c>, #263) - redirect is pure AppleScript (no mailto involved), so the name is set natively with no path change.")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name"), .string("to")])
                ])
            ),
            Tool(
                name: SendDraftTool.name,
                description: SendDraftTool.description,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_name": .object(["type": .string("string"), "description": .string("The account's address as configured in direct-transport.json")]),
                        "account_id": .object(["type": .string("string"), "description": .string("The account UUID as configured in direct-transport.json; used in preference to account_name, except that a call whose account_name names a different configured account is refused")]),
                        "draft_id": .object(["type": .string("string"), "description": .string("Numeric local message id of the draft (from list_drafts); its Message-ID is looked up in the server's drafts mailbox")]),
                        "subject_match": .object(["type": .string("string"), "description": .string("Exact subject of the draft on the server; exactly one draft must match")]),
                        "message_id": .object(["type": .string("string"), "description": .string("The draft's Message-ID, such as <local@domain>, as append_draft returns it; exactly one draft must match")]),
                    ]),
                    "additionalProperties": .bool(false),
                ])
            ),
            Tool(
                name: AppendDraftTool.name,
                description: AppendDraftTool.description,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_name": .object(["type": .string("string"), "description": .string("The account's address as configured in direct-transport.json")]),
                        "account_id": .object(["type": .string("string"), "description": .string("The account UUID as configured in direct-transport.json; used in preference to account_name, except that a call whose account_name names a different configured account is refused")]),
                        "to": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Bare addresses (name@domain); display names are refused")]),
                        "cc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Bare addresses")]),
                        "bcc": .object(["type": .string("array"), "items": .object(["type": .string("string")]), "description": .string("Bare addresses; kept in the draft's Bcc field, which send_draft removes when it submits")]),
                        "subject": .object(["type": .string("string"), "description": .string("Subject, not empty")]),
                        "body": .object(["type": .string("string"), "description": .string("Plain text body")]),
                        "from_name": .object(["type": .string("string"), "description": .string("Optional display name for the sender; the address is always the account's")]),
                    ]),
                    "required": .array([.string("subject"), .string("body")]),
                    "additionalProperties": .bool(false),
                ])
            ),
            Tool(
                name: "get_email_metadata",
                description: "Get email metadata (was forwarded, replied, redirected, size). Includes is_draft: true when the message or a copy of it has Mail's draft type (5) or draft flag; false only when it has neither and neither it nor a copy sits in a folder named as drafts; null when that cannot be established, including the AppleScript fallback. A folder name is never evidence of a draft.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                        "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                        "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180).")])
                    ]),
                    "required": .array([.string("id"), .string("mailbox"), .string("account_name")])
                ])
            ),

            // Signature Tools
            Tool(
                name: "list_signatures",
                description: "List all email signatures Reads available local and iCloud signature lists without downloading cloud placeholders. Conflicting definitions require Mail in auto mode.",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),
            Tool(
                name: "get_signature",
                description: "Get the content of a signature Looks up a unique signature in Mail's local stores. Local HTML is reduced to visible text without executing it.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "name": .object(["type": .string("string"), "description": .string("Name of the signature")])
                    ]),
                    "required": .array([.string("name")])
                ])
            ),

            // SMTP Server Tools
            Tool(
                name: "list_smtp_servers",
                description: "List all SMTP servers Local configuration is used when supported. Only server names and hosts are returned. Missing local configuration requires auto mode and Mail.",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),

            // Special Mailboxes
            Tool(
                name: "get_special_mailboxes",
                description: "Get special mailbox names. Without an account selector: the app-level unified names (inbox, drafts, sent, trash, junk, outbox). With account_id or account_name: canonical account metadata and that account's real (localized/provider) leaf names for inbox, drafts, sent, trash and junk — e.g. a Gmail account returns drafts \"草稿\", junk \"垃圾郵件\"; an Exchange inbox can localize (收件匣) (#179/#249). outbox stays unified-only. A present type may also carry `<type>_path`, the full mailbox path (e.g. drafts_path \"[Gmail]/草稿\") in the same representation as search_emails' `mailbox` field (requires Full Disk Access). It is returned only when Mail confirms that the exact Envelope Index candidate is the account's native special-mailbox child (#376); shared parent names, a unique leaf and position are not proof. No index, unavailable or ambiguous native evidence, or a slash or control character in a folder name leaves the path absent while the leaf stays present: consumers must keep a leaf-based fallback. A present path equals the leaf exactly when the mailbox is top-level. Path verification is one more bounded, read-only non-GUI query that needs an existing Automation grant. Not yet run on real Mail: a same-account lookalike such as an ordinary Projects/Drafts folder (#376). Exception for user-configured reads: a verified per-account mailbox-roles.json mapping returns source=configured and exact path components. Configured roles never authorize writes. Without a mapping, native role lookup requires auto mode.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from list_accounts / search_emails). When supplied, returns this account's per-account special-mailbox real names instead of the unified names (#179).")]),
                        "account_name": .object(["type": .string("string"), "description": .string("Optional account selector. An email address is resolved to the account UUID; otherwise matched against Mail's account name (description). Supply account_id for unambiguous matching.")])
                    ])
                ])
            ),

            // Address Tools
            Tool(
                name: "extract_name_from_address",
                description: "Extract the name from a full email address (e.g., 'John Doe <john@example.com>' -> 'John Doe') Parses one mailbox in Swift without Mail. Returns an empty name for a bare address. Rejects ambiguous lists and control characters.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "address": .object(["type": .string("string"), "description": .string("Full email address")])
                    ]),
                    "required": .array([.string("address")])
                ])
            ),
            Tool(
                name: "extract_address",
                description: "Extract the email address from a full address string (e.g., 'John Doe <john@example.com>' -> 'john@example.com') Parses one mailbox in Swift without Mail. Rejects ambiguous lists and control characters.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "address": .object(["type": .string("string"), "description": .string("Full email address")])
                    ]),
                    "required": .array([.string("address")])
                ])
            ),

            // Application Tools
            Tool(
                name: "get_mail_app_info",
                description: "Get Mail application information (version, fetch interval, background activity) A local report reads the app version without Mail and returns null for unavailable dynamic fields. In auto mode Mail is asked for current activity.",
                inputSchema: .object(["type": .string("object"), "properties": .object([:])])
            ),
            Tool(
                name: "open_mailto",
                description: "Open a mailto URL in the system default mail client via LaunchServices — ZERO Automation TCC required (#287), so it works even when AppleScript tools fail with -1743 (Not authorized to send Apple events). The mailto compose window is inherently cite-block-free (#175). Available clean compose routes: create_draft needs Automation + Accessibility TCC (the opt-in direct-write create_draft path needs Full Disk Access + Automation instead) and supports eligible attachments; THIS TOOL needs zero TCC, has no attachments (RFC 6068; drag files in manually), and opens the default mail app which may not be Mail.app. Save or send manually. The legacy AppleScript body injection that wrapped the body in blockquote type=cite was removed in #304, so there is no third path. When Automation is denied (-1743) or Accessibility is unavailable, use this tool instead of a GUI-driven composing call.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "url": .object(["type": .string("string"), "description": .string("mailto URL (e.g., 'mailto:test@example.com?subject=Hello')")])
                    ]),
                    "required": .array([.string("url")])
                ])
            ),

            // Import Tools
            Tool(
                name: "import_mailbox",
                description: "Import a mailbox from a file",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "path": .object(["type": .string("string"), "description": .string("Path to the mailbox file to import")])
                    ]),
                    "required": .array([.string("path")])
                ])
            ),

            // Batch Tools
            Tool(
                name: "get_emails_batch",
                description: "Get full content of multiple emails in a single call. Much faster than calling get_email repeatedly. Returns results for each email, including errors for any that failed.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "emails": .object([
                            "type": .string("array"),
                            "description": .string("Array of email identifiers"),
                            "items": .object([
                                "type": .string("object"),
                                "properties": .object([
                                    "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                                    "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                                    "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                                    "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180).")])
                                ]),
                                "required": .array([.string("id"), .string("mailbox"), .string("account_name")])
                            ])
                        ]),
                        "format": .object(["type": .string("string"), "description": .string("Content format: 'html' (default), 'text', 'source'")])
                    ]),
                    "required": .array([.string("emails")])
                ])
            ),
            Tool(
                name: "list_attachments_batch",
                description: "List attachments for multiple emails in a single call. Returns attachment lists for each email, including errors for any that failed.",
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "emails": .object([
                            "type": .string("array"),
                            "description": .string("Array of email identifiers"),
                            "items": .object([
                                "type": .string("object"),
                                "properties": .object([
                                    "id": .object(["type": .string("string"), "description": .string("The email ID")]),
                                    "mailbox": .object(["type": .string("string"), "description": .string("Mailbox name")]),
                                    "account_name": .object(["type": .string("string"), "description": .string("The mail account")]),
                                    "account_id": .object(["type": .string("string"), "description": .string("Optional account UUID (from search_emails / list_accounts) to disambiguate accounts that share a display_name (#101). Used only by the AppleScript fallback path; the SQLite fast path is account-agnostic (#180).")])
                                ]),
                                "required": .array([.string("id"), .string("mailbox"), .string("account_name")])
                            ])
                        ])
                    ]),
                    "required": .array([.string("emails")])
                ])
            ),
            Tool(
                name: "batch_export_emails_markdown",
                description: exportEmailsMarkdownDescription,
                inputSchema: exportEmailsMarkdownInputSchema
            ),
            Tool(
                name: "export_emails_markdown",
                description: "DEPRECATED — renamed to batch_export_emails_markdown; this alias will not be removed before the next major release (v3.0). "
                    + exportEmailsMarkdownDescription,
                inputSchema: exportEmailsMarkdownInputSchema
            ),
        ] + classificationToolDefinitions() + [checkComposeLengthTool]
    }

    /// #233 — the canonical batch-export description, shared by the canonical
    /// name and the deprecated alias so the two registrations can never diverge.
    static let exportEmailsMarkdownDescription =
        "Export a batch of emails to verbatim markdown files server-side (frozen 6-field frontmatter + verbatim body), optionally with attachments, into an allowed-roots-validated output_dir. Returns a per-email manifest. Designed for large archive jobs: one call replaces per-email fetch + client-side transcription. Concurrency contract (#236): exports to the SAME output_dir are serialized via an advisory lock (.export.lock) — an overlapping call fails fast with a clear error instead of silently overwriting colliding filenames; wait for the other run and retry. Different output_dirs run freely in parallel. The lock serializes same-host runs on a local filesystem only (flock semantics) — two machines exporting to one cloud-synced folder are not coordinated."
        + " Uses local identity evidence or a fresh in-memory snapshot. Check direction_inferred on each item. Only opts.refresh_identity=true requests configured addresses from Mail, and CHE_MAIL_APP_ACCESS=never refuses that request before writing files."

    /// #233 — the shared input schema (see the description note above).
    static let exportEmailsMarkdownInputSchema: Value = .object([
        "type": .string("object"),
        "properties": .object([
            "ids": .object([
                "type": .string("array"),
                "description": .string("Array of message id strings (SQLite rowIds)"),
                "items": .object(["type": .string("string")])
            ]),
            "mailbox": .object(["type": .string("string"), "description": .string("Optional mailbox name, used only for disclosed fallback direction. Export compares sender addresses with a 300-second in-memory snapshot of Mail configured addresses, including EWS and configured aliases. A complete snapshot plus represented account permits a confident non-match; partial/unavailable identity is disclosed via direction_inferred. SQLite-primary fallback is also marked inferred, even on a positive match. Manifests expose identity_source/identity_complete/cache age. Set opts.refresh_identity=true after changing aliases. Unconfigured SMTP From capabilities and changes after the snapshot are not inferred.")]),
            "account_name": .object(["type": .string("string"), "description": .string("Optional mail account (accepted for consistency; the SQLite fast path is account-agnostic)")]),
            "output_dir": .object(["type": .string("string"), "description": .string("Directory to write .md files into. Must pass the destination policy shared with save_attachment: the user's home, or only CHE_MAIL_EXPORT_ALLOWED_ROOTS when set; never system directories or sensitive home paths; cloud-sync folders inside ~/Library are permitted. Path traversal is rejected. In the Claude Desktop .mcpb install the variable comes from the extension's Allowed save and export folders setting; how Claude Desktop passes that setting when it is left empty was not checked on a real install (#574).")]),
            "skip_message_ids_path": .object(["type": .string("string"), "description": .string("Optional dedup escape hatch (#177): path to a file listing already-archived RFC 5322 Message-IDs (one per line; blank lines and `#` comments ignored). Emails whose Message-ID is in the set are skipped (status 'skipped', counted in the manifest's `skipped`), not rewritten — so a re-run only writes new mail. Validated read-only under the same allowed-roots policy as output_dir; missing/unreadable file → no skips.")]),
            "opts": .object([
                "type": .string("object"),
                "description": .string("Optional export options"),
                "properties": .object([
                    "include_attachments": .object(["type": .string("boolean"), "description": .string("Also export each email's attachments (data extensions → output_dir/data/, others → output_dir/attachments/<stem>/)")]),
                    "refresh_identity": .object(["type": .string("boolean"), "description": .string("Default false uses a fresh snapshot or local addresses without asking Mail. True requires auto mode and refreshes the in-memory Mail configured-address cache, bypassing its 300s TTL and 60s failure backoff while sharing any active refresh. Caller wait budget is 5s; late completion may populate the cache. Requires an existing Automation grant and running Mail; this does not request a new grant. Failure uses disclosed SQLite-primary fallback. Manifests report identity_source, identity_complete and cache age when available. Only actual booleans are accepted.")]),
                    "skip_drafts": .object(["type": .string("boolean"), "description": .string("Default false preserves existing exports. Set true to exclude known drafts before content/attachment fetch (status draft_skipped, counted in drafts_skipped); a message whose draft status is unknown is a per-item draft_status_unknown error naming the cause. Every manifest item includes is_draft (true, false or null, as in search_emails). Explicit non-boolean values, including null, are rejected; skip_drafts given outside opts, or opts that is neither an object nor null, is rejected too.")]),
                    "skip_partial": .object(["type": .string("boolean"), "description": .string("Opt-in (#283): when an email's on-disk .emlx is a partial (Mail stores it as <rowid>.partial.emlx) AND the body the .md would carry is empty, do NOT write a header-only .md; record it as status 'header_only' with body_downloaded:false instead. Default false = still written but annotated (manifest item gets body_downloaded:false, summary gets body_not_downloaded count) so bulk archives are never silently header-only. With skip_partial:true the clean re-export loop is: re-fetch flagged ids via single get_email (its fallback nudges Mail to download the body), then re-run export for just those ids — nothing stale is on disk and the skipped email's filename slot is reserved, so the re-export lands on its original name. Under the DEFAULT mode that loop is NOT safe as-is: the header-only .md was really written, so a re-export collides into a -N-suffixed duplicate next to the stale file — delete each flagged item's written_path first (or use skip_partial:true from the start).")]),
                    "filename_style": .object([
                        "type": .string("string"),
                        "enum": .array([.string("default"), .string("archive-mail")]),
                        "default": .string("default"),
                        "description": .string("Default preserves legacy naming. archive-mail preserves raw reply prefixes, Unicode and dash runs, truncates to 50 graphemes then trims dashes. Date uses the same offset-preserving Date-header value as frontmatter; values without a YYYY-MM-DD prefix use unknown-date (existing date-parser behavior is unchanged). Per-id filenames and filename_template take priority. Read final names from manifest written_path.")
                    ]),
                    "filename_template": .object(["type": .string("string"), "description": .string("Override filename with placeholders {date}/{subject}/{sender}/{message_id}")]),
                    "filenames": .object(["type": .string("object"), "description": .string("Per-id filename override map { id: name }")]),
                    "extra_frontmatter": .object(["type": .string("object"), "description": .string("Static key/value pairs appended to every file's frontmatter after the six core fields")])
                ])
            ])
        ]),
        "required": .array([.string("ids"), .string("output_dir")])
    ])

    // MARK: - Handler Registration

    private func registerHandlers() async {
        await server.setHandler(for: ListTools.self) { [tools] _, _ in
            ListTools.Result(tools: tools)
        }

        await server.setHandler(for: CallTool.self) { [weak self] params, _ in
            guard let self = self else {
                return CallTool.Result(content: [.text("Server unavailable")], isError: true)
            }
            return await self.handleToolCall(name: params.name, arguments: params.arguments ?? [:])
        }
    }

    // MARK: - Tool Call Handler

    private func classificationMessage(_ id: String, retainNativeSource: Bool = false) async throws -> ClassificationMessage {
        if let classificationLoader {
            let loaded = try await classificationLoader(id)
            guard loaded.id == id else { throw ClassificationError.invalidPlan("loader returned a different id") }
            return loaded
        }
        guard let reader = indexReader, let rowID = Int(id),
              let url = try reader.mailboxURL(forMessageId: rowID), let mailbox = MailboxURL.decode(url) else {
            throw MailError.invalidParameter("Classification requires the Envelope Index to locate ids. " + FullDiskAccessHelp.unavailableSuffix())
        }
        let metadata = try reader.getEmailMetadata(messageId: rowID)
        guard metadata["deleted"] as? Bool != true else { throw ClassificationError.invalidPlan("message is already marked deleted") }
        // Plan and refresh use the same authoritative representation. Local
        // .emlx bytes can lag Mail and are not interchangeable with Mail source.
        let native = try await mailController.classificationSource(
            id: id, accountID: mailbox.accountUUID, components: mailbox.pathComponents)
        return try classificationMessageFromNative(id: id, mailboxURL: url, metadata: metadata,
                                                    nativeSource: native, retainNativeSource: retainNativeSource)
    }

    private func handleToolCall(name: String, arguments: [String: Value]) async -> CallTool.Result {
        do {
            let result = try await executeToolCall(name: name, arguments: arguments)
            return CallTool.Result(content: [.text(result)])
        } catch {
            return CallTool.Result(content: [.text("Error: \(error.localizedDescription)")], isError: true)
        }
    }

    /// Directory access and SQLite availability are independent. A successful
    /// empty scan is conclusive, while an inaccessible directory is not.
    private func localAccounts(for tool: String) throws -> [EnvelopeIndexReader.LocalAccount]? {
        do {
            return try EnvelopeIndexReader.localAccounts(mapping: accountMapping)
        } catch {
            if appAccess == .never {
                throw MailAccessPolicy.unavailable(tool, "Cannot read local account directories. Check Full Disk Access.")
            }
            Diagnostics.emit("\(tool): account directory scan failed, asking Mail for account data.\n")
            return nil
        }
    }

    private func listAccounts(includeConfigured: Bool) async throws -> [[String: Any]] {
        if includeConfigured && appAccess == .never { throw MailAccessPolicy.disabled("list_accounts") }
        let local = includeConfigured ? nil : try localAccounts(for: "list_accounts")
        if let local, appAccess == .never || local.allSatisfy({ $0.address != nil }) {
            return local.map(\.fields)
        }
        do {
            return try await mailController.listAccounts().map { account in
                var row = account
                row["account_source"] = "mail"
                return row
            }
        } catch {
            guard let local else { throw error }
            Diagnostics.emit("list_accounts: configured addresses unavailable, returning incomplete local identity data.\n")
            return local.map(\.fields)
        }
    }

    /// Only settings that cannot be established locally need Mail. The app's
    /// activity count is dynamic, so auto requests it even with a known version.
    private func readSetting(_ tool: String, name: String? = nil,
                             native: () async throws -> Any) async throws -> String {
        if let name, name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            name.utf8.count > 4096 || name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) != nil {
            throw MailError.invalidParameter("name must be a nonempty, single-line value up to 4096 bytes")
        }
        let local: Any
        do { local = try localMailReaders.read(tool, name: name) }
        catch {
            guard appAccess == .auto else { throw error }
            Diagnostics.emit("\(tool): local settings unavailable, asking Mail.\n")
            return formatJSON(try await native())
        }
        if tool == "get_mail_app_info", appAccess == .auto {
            do { return formatJSON(try await native()) }
            catch { Diagnostics.emit("get_mail_app_info: dynamic fields unavailable, returning local version.\n") }
        }
        return formatJSON(local)
    }

    private var localRoles: LocalMailboxRoles {
        LocalMailboxRoles(directory: rolesDirectory, reader: indexReader, appAccess: appAccess)
    }

    func executeToolCall(name: String, arguments: [String: Value]) async throws -> String {
        // Decide the route once, before touching any account, GUI or network.
        // A malformed explicit choice must never reach the Mail default.
        if let transport = arguments["transport"], let route = MailToolRoute.byName[name] {
            guard route == .mailOrIMAP, case .string(let selected) = transport,
                  selected == "mail" || selected == "imap" else {
                throw MailError.invalidParameter("Invalid transport for \(name). Only tools advertising transport support mail or imap.")
            }
            if selected == "imap" {
                if name == "create_draft" {
                    return try await IMAPMIMEDraftTool.run(arguments, services: directTransport)
                }
                return try await IMAPMutationTool.run(tool: name, arguments: arguments, reader: indexReader,
                                                      services: directTransport)
            }
        }
        try appAccess.checkTool(name, registered: tools.contains { $0.name == name })
        if MailToolRoute.byName[name] == .mailOrIMAP {
            // reply_to_message_id is checked by the create_draft case: the direct write takes it too (#478).
            let imapOnly = name == "create_draft" ? ["account_id", "from_name"] : ["expected_message_id", "draft_receipt"]
            if let field = imapOnly.first(where: { arguments[$0] != nil }) {
                throw MailError.invalidParameter("\(field) on \(name) requires transport=imap")
            }
        }
        // Stable tool-name capture: several cases rebind `name` as a local
        // (`guard let name = arguments["name"]?...`), so `decodeAccountId`'s
        // diagnostics use `invokedTool` rather than the shadowed parameter.
        let invokedTool = name
        switch name {
        case "check_compose_length":
            guard let to = try optionalStringArray(arguments, key: "to"),
                  let subject = arguments["subject"]?.stringValue, let body = arguments["body"]?.stringValue else {
                throw MailError.invalidParameter("to, subject and body are required")
            }
            let report = composeLengthPreflight(to: to, subject: subject, body: body,
                cc: try optionalStringArray(arguments, key: "cc"), bcc: try optionalStringArray(arguments, key: "bcc"))
            return String(decoding: try JSONEncoder().encode(report), as: UTF8.self)

        case "get_email_classification_policy":
            return try classificationJSON(await classificationEngine.policy())

        case "configure_email_classification":
            guard let value = arguments["policy"] else { throw ClassificationError.invalidPolicy("policy is required") }
            let policy = try ClassificationPolicy.decode(JSONEncoder().encode(value))
            let approving = try classificationStringArray(arguments["approve_auto_trash_rule_ids"], name: "approve_auto_trash_rule_ids", optional: true)
            let revoking = try classificationStringArray(arguments["revoke_auto_trash_rule_ids"], name: "revoke_auto_trash_rule_ids", optional: true)
            let confirmed = try classificationBoolean(arguments["confirm_approval"], name: "confirm_approval")
            return try classificationJSON(await classificationEngine.configure(policy, approving: approving, revoking: revoking, confirmed: confirmed))

        case "classify_emails":
            let ids = try classificationStringArray(arguments["ids"], name: "ids")
            try validateClassificationIDs(ids)
            var messages: [ClassificationMessage] = []
            let readDeadline = Date().addingTimeInterval(60)
            for id in ids {
                try Task.checkCancellation()
                guard Date() < readDeadline else { throw ClassificationError.invalidPlan("classification read budget exceeded; use smaller batches") }
                messages.append(try await classificationMessage(id))
            }
            return try classificationJSON(await classificationEngine.makePlan(messages: messages))

        case "apply_email_classification":
            guard let planID = arguments["plan_id"]?.stringValue else { throw ClassificationError.invalidPlan("plan_id is required") }
            let ids = try classificationStringArray(arguments["ids"], name: "ids")
            let confirmed = try classificationBoolean(arguments["confirmed_preview"], name: "confirmed_preview")
            let result = try await classificationEngine.apply(planID: planID, ids: ids, confirmed: confirmed,
                refresh: { [self] id in try await classificationMessage(id, retainNativeSource: true) },
                move: { [self] message, digest, deadline in
                    try await mailController.moveClassifiedMessage(message, policyDigest: digest, deadline: deadline, store: classificationStore)
                })
            return try classificationJSON(result)

        // Setup / diagnostics
        case "check_fda":
            // #537: the fopen probe says whether the file can be read; only the
            // server's own reader says whether THIS process can use it. Ask the
            // reader to retry now (ignoring the 30 s interval) and report both.
            let probe = FDAStatus.probe()
            let outcome = indexProvider.forceRetry()
            let text = FDACheckReport.text(probe: probe, index: outcome)
            return probe == .granted ? text : OwnGrants.withStartUpNote(text)

        case "check_accessibility":
            // #175: Accessibility is what lets compose_email / create_draft use
            // the wrapper-free mailto path (System Events keystrokes for save /
            // send / attach). Separate grant from Full Disk Access (check_fda).
            let probe = AccessibilityStatus.probe()
            let text = AccessibilityStatus.report(for: probe)
            return probe == .granted ? text : OwnGrants.withStartUpNote(text)

        // Account Tools
        case "check_automation":
            // #293: pure mapping unit-tested in AutomationStatusTests; the
            // probe is the thin live layer (attended residue).
            let state = AutomationStatus.probe()
            let text = AutomationStatus.report(for: state)
            return state == .granted ? text : OwnGrants.withStartUpNote(text)

        case "get_mail_log_events":
            // #465: all validation + shaping live in MailLogTool; the server only dispatches.
            return try await MailLogTool.handle(arguments: arguments, source: LogShowRunner())

        case "list_accounts":
            let configured = try parseOptionalBoolean(arguments["include_configured"], name: "include_configured")
            return formatJSON(try await listAccounts(includeConfigured: configured))

        case "get_account_info":
            guard let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("account_name is required")
            }
            // #202: resolve account_id (email→UUID upgrade / ambiguous-throw).
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            if let accounts = try localAccounts(for: invokedTool) {
                // Never substitute a same-named account for a missing explicit UUID.
                if let account = accounts.first(where: { row in
                    if let accountId { return row.id == accountId }
                    return row.name == accountName
                }) {
                    return formatJSON(account.fields)
                }
// In `auto` a name the directories do not carry is still asked of Mail: an Exchange
                // account's directory can map to no address, and Mail knows its display name. An
                // explicit account_id goes to Mail as that id, so no other account is substituted.
                guard appAccess == .auto else {
                    // A directory that maps to no address is listed under its id: its display
                    // name is unknown locally, so a name that matches nothing may be that
                    // account's. That is "cannot tell", not "no such account".
                    // The local directories carry addresses, not Mail's display names: a name that
                    // matches none of them may still be an account's. That is "cannot tell". An
                    // explicit account_id that no directory carries is no account.
                    // Whether the caller gave an id, not whether the name resolved to one: a stale
                    // address mapping can resolve the name to a UUID that has no directory.
                    if (decodeAccountId(arguments, tool: invokedTool) ?? "").isEmpty {
                        throw MailAccessPolicy.unavailable(invokedTool, "No local account directory carries this name. The "
                            + "directories hold addresses, not Mail's display names, so the name cannot be told locally. Pass the account_id.")
                    }
                    throw MailError.invalidParameter("account not found: \(accountName) — use list_accounts to see configured accounts (pass account_id to disambiguate an email-form name)")
                }
                Diagnostics.emit("get_account_info: no local account directory matches the request; asking Mail\n")
            }
            let info = try await mailController.getAccountInfo(accountName: accountName, accountId: accountId)
            return formatJSON(info)

        // Mailbox Tools
        case "list_mailboxes":
            let accountName = arguments["account_name"]?.stringValue
            // #202: resolve account_id; an unresolvable name throws (in the reader
            // / resolveAccountId) instead of returning every account's boxes.
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName ?? "", tool: invokedTool)
            if let reader = try readIndex(for: invokedTool) {
                do {
                    // Only an account_id the caller gave is compared exactly; one resolved from the
                    // name keeps the earlier scope.
                    let explicit = !(decodeAccountId(arguments, tool: invokedTool) ?? "").isEmpty
                    let mailboxes = try reader.listMailboxes(accountName: accountName, accountId: accountId,
                                                             exactAccountId: explicit)
                    return formatJSON(mailboxes)
                } catch let error where Self.isIndexReadFailure(error) {
                    try logIndexFallback(invokedTool, error)
                }
            }
            let mailboxes = try await mailController.listMailboxes(accountName: accountName, accountId: accountId)
            return formatJSON(mailboxes)

        case "create_mailbox":
            guard let name = arguments["name"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("name and account_name are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.createMailbox(name: name, accountName: accountName, accountId: accountId)

        case "delete_mailbox":
            guard let name = arguments["name"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("name and account_name are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.deleteMailbox(name: name, accountName: accountName, accountId: accountId)

        // Email Reading Tools
        case "list_emails":
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("mailbox and account_name are required")
            }
            let limit = arguments["limit"]?.intValue ?? 50
            // #89: SQLite fast path is O(LIMIT) regardless of mailbox size
            // (proper LIMIT clause + indexed query on Envelope Index). The
            // AppleScript fallback below runs `count of messages of mb` +
            // `messages 1 thru limit` × 3 separate IPC calls — on Gmail
            // INBOX with 92k messages, the count operation alone can take
            // 14+ minutes (per #89 bug report on v2.1.0 pre-SQLite).
            //
            // Pre-#89: SQLite was already the default path but had NO
            // do/catch wrapper — a SQLite throw (corrupt row, schema drift)
            // would propagate to the caller instead of falling through to
            // the AppleScript path. Stderr log was also missing, so silent
            // SQLite failures had no observability.
            //
            // Post-#89: mirror the canonical pattern from save_attachment
            // (#12) / get_email_metadata (#71) — try SQLite, on throw log
            // to stderr + fall through to AppleScript. Matches the
            // "list_attachments emlx validation failed" pattern (#24).
            if let reader = try readIndex(for: invokedTool) {
                do {
                    let page = try reader.listEmailsPage(mailbox: mailbox, accountName: accountName,
                                                         accountId: decodeAccountId(arguments, tool: invokedTool), limit: limit)
                    return formatJSON(Self.resultEnvelope(results: page.results, limit: limit, truncated: page.truncated))
                } catch MailSQLiteError.mailboxNotResolvable(let name, let candidates) {
                    // #344 — this catch exists for INFRASTRUCTURE failure
                    // (corrupt row, schema drift), where retrying through
                    // AppleScript is the right move. A near-miss verdict is the
                    // opposite: the fast path succeeded and determined the name
                    // does not resolve. Falling through would hand AppleScript
                    // the same name and, on a miss, return the silent zero this
                    // diagnostic exists to abolish.
                    //
                    // The fast path takes `account_id` (#739), so it scanned
                    // the account the caller named: there is no better-informed
                    // path left to try, with or without an `account_id`.
                    throw MailSQLiteError.mailboxNotResolvable(name: name, candidates: candidates)
                } catch {
                    if appAccess == .never {
                        if Self.isIndexReadFailure(error) {
                            throw MailAccessPolicy.unavailable(invokedTool, "The local mailbox query failed.")
                        }
                        throw error
                    }
                    let message = "SQLite list_emails fast path failed for "
                        + "mailbox='\(mailbox)' account='\(accountName)': "
                        + "\(error.localizedDescription); falling through to AppleScript\n"
                    Diagnostics.emit(message)
                }
            }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            let emails = try await mailController.listEmails(mailbox: mailbox, accountName: accountName, accountId: accountId, limit: limit)
            // Fallback can't fetch limit+1 cheaply; truncated is best-effort heuristic (#204).
            return formatJSON(Self.resultEnvelope(results: emails, limit: limit, truncated: emails.count == limit))

        case "get_email":
            let id = try requireMessageId(arguments)
            // #299: `mailbox` / `account_name` are OPTIONAL. A numeric rowId is
            // self-addressing — the Envelope Index maps it to the account UUID
            // and the account's real mailbox path, which is a STRICTLY better
            // selector than a caller-supplied display name (globally unique, so
            // immune to the #101/#176 collision class). This is what makes the
            // materialization nudge below reachable at all for callers who only
            // ever received an id: an export manifest item carries no account,
            // and `search_emails`' summary/ids projections omit it too, so the
            // documented re-fetch loop used to demand a value the pipeline never
            // handed out — a wrong guess failed resolution (-1719) and the nudge
            // was never delivered (#299). Supplying the pair explicitly keeps
            // the exact pre-#299 selector.
            let suppliedMailbox = arguments["mailbox"]?.stringValue
            let suppliedAccountName = arguments["account_name"]?.stringValue
            let format = arguments["format"]?.stringValue ?? "html"
            // #299: capture addressing before parsing the file, even if the
            // file is unreadable and only Mail can fetch it.
            var derivedLocation: ResolvedMessageLocation?
            var rowIdWasIndexed = false
            let partialContent: EmailContent? = try readLocalMessage(invokedTool, id: id) { reader, rowID in
                guard let url = try reader.mailboxURL(forMessageId: rowID) else { return nil }
                rowIdWasIndexed = true
                derivedLocation = resolveMessageLocation(fromMailboxURL: url)
                return try EmlxParser.readEmail(rowId: rowID, mailboxURL: url, format: format)
            }
            if let content = partialContent {
                guard Self.partialBodyNotDownloaded(content: content, format: format) else {
                    return formatJSON(Self.emailResultObject(id: id, content: content))
                }
                if appAccess == .auto, let rowID = Int(id) {
                    logFastPathFallthrough(tool: invokedTool, rowId: rowID, reason: .partialBodyNotDownloaded)
                }
            }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            // #299: decide what the AppleScript fallback addresses with. A
            // COMPLETE caller-supplied pair wins verbatim; anything less uses
            // the whole rowId-derived pair (never a mix — see the atomicity
            // rationale on `resolveFallbackAddressing`).
            let derivedAddressing = Self.resolveFallbackAddressing(
                suppliedMailbox: nil, suppliedAccountId: nil,
                suppliedAccountName: nil, derived: derivedLocation)
            guard appAccess == .auto, let addressing = Self.resolveFallbackAddressing(
                    suppliedMailbox: suppliedMailbox, suppliedAccountId: accountId,
                    suppliedAccountName: suppliedAccountName, derived: derivedLocation) else {
                // #299 verify: this input was IMPOSSIBLE before the relaxation
                // (the schema required the pair), so throwing here would be a
                // regression introduced by the relaxation itself. When Tier 1
                // already produced a usable header-only read, return it —
                // annotated — instead of losing it.
                if let partial = partialContent {
                    var result = Self.emailResultObject(id: id, content: partial)
                    result["body_downloaded"] = false
                    result["nudge_delivered"] = false
                    return formatJSON(result)
                }
                throw MailError.invalidParameter(Self.unaddressableMessageHint(
                    id: id, indexAvailable: indexReader != nil, rowIdIndexed: rowIdWasIndexed))
            }
            // #299 verify fix: the retry target is the derived pair, but only
            // when it selects a DIFFERENT target than the attempt about to run —
            // otherwise the retry is a byte-identical second Mail round-trip.
            var retryTarget: EmailFallbackAddressing?
            if let d = derivedAddressing, !Self.addressesSameTarget(d, addressing) {
                retryTarget = d
            }
            var email: [String: Any]
            var addressedViaDerived = addressing.usedDerived
            do {
                email = try await mailController.getEmail(
                    id: id, mailbox: addressing.mailbox, accountName: addressing.accountName,
                    accountId: addressing.accountId, format: format)
            } catch MailError.scriptFailed(let message, let code)
                        where shouldRetryWithDerivedLocation(code: code) && retryTarget != nil {
                // #299 verify fix: gate the retry on the derived pair selecting a
                // DIFFERENT target, not on provenance. The earlier `!usedDerived`
                // gate disarmed the retry for exactly the callers this change
                // exists to serve (a `summary` projection hands out a mailbox but
                // no account), and could re-run a byte-identical call when the
                // caller happened to supply the derived pair itself.
                let retry = retryTarget!   // non-nil per the where-clause
                // Log the substitution (rowId + code only — a mailbox path is
                // user data and these logs get pasted into issue reports).
                Diagnostics.emit((
                    "get_email: supplied mailbox/account failed AppleScript resolution "
                    + "(code \(code)) for rowId \(id); retrying with the pair derived from "
                    + "the Envelope Index (#299)\n"))
                do {
                    email = try await mailController.getEmail(
                        id: id, mailbox: retry.mailbox, accountName: retry.accountName,
                        accountId: retry.accountId, format: format)
                } catch {
                    // Keep the FIRST diagnosis — "your selector was wrong" is more
                    // actionable than whatever the retry hit.
                    throw MailError.scriptFailed(
                        message: "\(message) (derived-location retry also failed: "
                            + "\(error.localizedDescription))", code: code)
                }
                addressedViaDerived = true
            }
            // #299 verify: disclose a substituted selector IN THE RESULT, not
            // only on stderr — the repo's #237 precedent (`[legacy path — …]`)
            // exists because a caller who cannot see the substitution cannot
            // decide about it. A caller who scoped the read to a mailbox must be
            // able to tell that the answer came from somewhere else.
            if addressedViaDerived { email["addressed_via"] = "derived_from_rowid" }
            if partialContent != nil,
               Self.fallbackBodyStillMissing((email["content"] as? String) ?? "", format: format) {
                // #274: the store had only a partial file AND the AppleScript
                // read still carries no body (format-aware: a header-only
                // source is non-empty but body-less — verify R1, Codex). The
                // fetch nudge hasn't landed (yet — the IMAP fetch may also be
                // asynchronous; a later re-read can succeed). Machine-readable
                // signal so "not downloaded" is never mistaken for "empty
                // message".
                email["body_downloaded"] = false
            }
            return formatJSON(email)

        case "search_emails":
            guard let query = arguments["query"]?.stringValue else {
                throw MailError.invalidParameter("query is required")
            }
            let mailbox = arguments["mailbox"]?.stringValue
            let accountName = arguments["account_name"]?.stringValue
            let limit = arguments["limit"]?.intValue ?? 50
            let sort = arguments["sort"]?.stringValue ?? "desc"
            let fieldStr = arguments["field"]?.stringValue ?? "any"
            let dateFromStr = arguments["date_from"]?.stringValue
            let dateToStr = arguments["date_to"]?.stringValue
            // #194: parse field + date bounds ONCE so BOTH the SQLite path and the
            // AppleScript fallback honor them (the fallback previously dropped all 3).
            let field = SearchField(rawValue: fieldStr) ?? .any
            let dateFrom = dateFromStr.flatMap { Self.parseDate($0) }
            let dateTo = dateToStr.flatMap { Self.parseDate($0) }

            // #208: projection / dedup for cheap bulk collection (ids feeds export_emails_markdown).
            // Validation extracted to a pure static helper so the spec's normative
            // "reject invalid combinations" contract is unit-testable.
            let (projection, dedup) = try Self.validateSearchProjection(
                projection: arguments["projection"]?.stringValue ?? "full",
                dedup: arguments["dedup"]?.stringValue ?? "none")
            // #682: the Message-ID is read per row only when asked for.
            let includeMessageId = try Self.parseIncludeMessageId(
                arguments["include_message_id"], projection: projection)

            // Use SQLite search if available
            if let reader = try readIndex(for: invokedTool) {
                let sortOrder = SortOrder(rawValue: sort) ?? .desc
                let params = SearchParameters(
                    query: query, field: field, accountName: accountName,
                    mailbox: mailbox, dateFrom: dateFrom, dateTo: dateTo,
                    sort: sortOrder, limit: limit
                )
                // #549: only the full projection has an AppleScript fallback; the
                // others are SQLite-only and report the failure.
                do {
                    switch projection {
                    case "ids":
                        let page = try reader.searchIds(params, dedup: dedup)
                        let ids = page.ids.map { String($0) }
                        return formatJSON([
                            "results": ids,
                            "returned": ids.count,
                            "limit": limit,
                            "truncated": page.truncated
                        ])
                    case "count":
                        let count = try reader.searchCount(params, dedup: dedup)
                        return formatJSON(["count": count])
                    case "summary":
                        // #374: triage shape adds the nullable per-message is_draft fact.
                        let page = try reader.searchSummaryPage(params, dedup: dedup)
                        var formatted: [[String: Any]] = page.results.map(Self.formatSummaryResultForJSON)
                        if includeMessageId { formatted = withMessageIDs(formatted, for: page.results) }
                        return formatJSON(Self.resultEnvelope(results: formatted, limit: limit, truncated: page.truncated))
                    default:
                        let page = try reader.searchPage(params)
                        var formatted: [[String: Any]] = page.results.map(Self.formatSearchResultForJSON)
                        if includeMessageId { formatted = withMessageIDs(formatted, for: page.results) }
                        return formatJSON(Self.resultEnvelope(results: formatted, limit: limit, truncated: page.truncated))
                    }
                } catch let error where projection == "full" && Self.isIndexReadFailure(error) {
                    try logIndexFallback(invokedTool, error)
                }
            }

            // Fallback to AppleScript — SQLite-only projections cannot be served here.
            if projection != "full" {
                throw MailError.invalidParameter("projection '\(projection)' requires the SQLite envelope index, which is unavailable. " + FullDiskAccessHelp.unavailableSuffix())
            }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            let results = try await mailController.searchEmails(query: query, mailbox: mailbox, accountName: accountName, accountId: accountId, limit: limit, sort: sort, field: field, dateFrom: dateFrom, dateTo: dateTo)
            // Fallback can't fetch limit+1 cheaply; truncated is best-effort heuristic (#204).
            return formatJSON(Self.resultEnvelope(results: results, limit: limit, truncated: results.count == limit))

        case "get_unread_count":
            let mailbox = arguments["mailbox"]?.stringValue
            let accountName = arguments["account_name"]?.stringValue
            if let reader = try readIndex(for: invokedTool) {
                do {
                    let count = try reader.getUnreadCount(mailbox: mailbox, accountName: accountName,
                                                          accountId: decodeAccountId(arguments, tool: invokedTool))
                    return "Unread count: \(count)"
                } catch let error where Self.isIndexReadFailure(error) {
                    try logIndexFallback(invokedTool, error)
                }
            }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            let count = try await mailController.getUnreadCount(mailbox: mailbox, accountName: accountName, accountId: accountId)
            return "Unread count: \(count)"

        // Email Action Tools
        case "mark_read":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let read = arguments["read"]?.boolValue else {
                throw MailError.invalidParameter("mailbox, account_name, and read are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.markRead(id: id, mailbox: mailbox, accountId: accountId, accountName: accountName, read: read)

        case "flag_email":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let flagged = arguments["flagged"]?.boolValue else {
                throw MailError.invalidParameter("mailbox, account_name, and flagged are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.flagEmail(id: id, mailbox: mailbox, accountId: accountId, accountName: accountName, flagged: flagged)

        case "move_email":
            let id = try requireMessageId(arguments)
            guard let fromMailbox = arguments["from_mailbox"]?.stringValue,
                  let toMailbox = arguments["to_mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("from_mailbox, to_mailbox, and account_name are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.moveEmail(id: id, fromMailbox: fromMailbox, toMailbox: toMailbox, accountName: accountName, accountId: accountId)

        case "delete_email":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, and account_name are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.deleteEmail(id: id, mailbox: mailbox, accountName: accountName, accountId: accountId)

        // Compose Tools
        case "compose_email":
            let signature = try ComposeSignatureSelection.parse(arguments["signature"])
            guard let toArray = arguments["to"]?.arrayValue,
                  let subject = arguments["subject"]?.stringValue,
                  let body = arguments["body"]?.stringValue else {
                throw MailError.invalidParameter("to, subject, and body are required")
            }
            let to = toArray.compactMap { $0.stringValue }
            let cc = try optionalStringArray(arguments, key: "cc")
            let bcc = try optionalStringArray(arguments, key: "bcc")
            let attachments = try optionalStringArray(arguments, key: "attachments")
            let format = try parseBodyFormatArgument(arguments["format"])
            // #131: sender account selection. Optional — omit to use Mail.app's default account.
            let fromAddress = arguments["from_address"]?.stringValue
            return try await mailController.composeEmail(to: to, subject: subject, body: body, cc: cc, bcc: bcc, attachments: attachments, format: format, fromAddress: fromAddress, signature: signature)

        case "reply_email":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let body = arguments["body"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, account_name, and body are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            let replyAll = try requireBool(arguments, key: "reply_all", default: false)
            let ccAdditional = try optionalStringArray(arguments, key: "cc_additional")
            let replyAttachments = try optionalStringArray(arguments, key: "attachments")
            let saveAsDraft = try requireBool(arguments, key: "save_as_draft", default: false)
            let format = try parseBodyFormatArgument(arguments["format"])
            return try await mailController.replyEmail(id: id, mailbox: mailbox, accountName: accountName, body: body, replyAll: replyAll, ccAdditional: ccAdditional, attachments: replyAttachments, saveAsDraft: saveAsDraft, format: format, accountId: accountId)

        case "forward_email":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let toArray = arguments["to"]?.arrayValue else {
                throw MailError.invalidParameter("mailbox, account_name, and to are required")
            }
            // #674: `body` is optional here, so a lenient read made a body that was
            // present but not a string look like no body — and the bare forward was
            // sent without the caller's note. Only a missing key means no body; any
            // value that is not a string, null included, is refused by name before
            // any Mail call. Checked
            // before the account is resolved, so a caller with both problems is
            // told about the body first.
            let body = try optionalString(arguments, key: "body")
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            let to = toArray.compactMap { $0.stringValue }
            let format = try parseBodyFormatArgument(arguments["format"])
            let saveAsDraft = try requireBool(arguments, key: "save_as_draft", default: false)
            return try await mailController.forwardEmail(id: id, mailbox: mailbox, accountName: accountName, to: to, body: body, format: format, accountId: accountId, saveAsDraft: saveAsDraft)

        // Draft Tools
        case "list_drafts":
            guard let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("account_name is required")
            }
            // #174: optional UUID disambiguation, mirroring the #101 pattern.
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            if let local = try localRoles.listDrafts(accountId: accountId) { return formatJSON(local) }
            let drafts = try await mailController.listDrafts(accountName: accountName, accountId: accountId)
            return formatJSON(drafts)

        case "create_draft":
            let signature = try ComposeSignatureSelection.parse(arguments["signature"])
            guard let toArray = arguments["to"]?.arrayValue,
                  let subject = arguments["subject"]?.stringValue,
                  let body = arguments["body"]?.stringValue else {
                throw MailError.invalidParameter("to, subject, and body are required")
            }
            let to = toArray.compactMap { $0.stringValue }
            let cc = try optionalStringArray(arguments, key: "cc")
            let bcc = try optionalStringArray(arguments, key: "bcc")
            let attachments = try optionalStringArray(arguments, key: "attachments")
            // #477: Markdown and HTML only when the direct write is enabled; it alone writes them.
            let directEnabled = DirectDraft.isEnabled
            // #478: a reply is written only directly, as a rich body is. Checked first, so that a reply
            // without the variable is refused by its own parameter in every format.
            let reply = try DirectDraftReply.parse(arguments, directEnabled: directEnabled)
            let format = try parseCreateDraftBodyFormat(arguments["format"], directEnabled: directEnabled)
            // #131: sender account selection (see compose_email).
            let fromAddress = arguments["from_address"]?.stringValue
            // #472: EXPERIMENTAL opt-in (CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1) —
            // write the draft straight into Mail's store; anything outside the
            // verified range falls back to the GUI path, with a note. #475: the
            // whole call is one timing run when CHE_MAIL_COMPOSE_TIMING_CSV is set.
            let directPath = directDraftPath()
            let opening = directPath.opening   // #887: one record for both paths of this call
            do { return try await DirectDraftPath.createDraft(
                csvPath: ComposeTiming.csvPathFromEnvironment, directEnabled: directEnabled, format: format, isReply: reply != nil,
                direct: {
                    await directPath.attempt(to: to, subject: subject, body: body, cc: cc, bcc: bcc,
                                             attachments: attachments, format: format, fromAddress: fromAddress,
                                             signature: signature, reply: reply)
                },
                gui: {
                    try await mailController.createDraft(to: to, subject: subject, body: body, cc: cc, bcc: bcc,
                                                         attachments: attachments, format: format, fromAddress: fromAddress,
                                                         signature: signature, opening: opening) + opening.disclosure
                })
            } catch { throw opening.disclosing(error) }

        case "update_draft":
            let signature = try ComposeSignatureSelection.parse(arguments["signature"])
            // #276 — upsert: locate existing draft → create replacement →
            // delete old (create-then-delete; see MailController.updateDraft).
            guard let toArray = arguments["to"]?.arrayValue,
                  let subject = arguments["subject"]?.stringValue,
                  let body = arguments["body"]?.stringValue else {
                throw MailError.invalidParameter("to, subject, and body are required")
            }
            // Verify R4 (Codex R3): key-presence + type + value validation is
            // a pure static helper so the handler boundary is unit-testable
            // without spinning up the Server/transport.
            let (draftId, subjectMatch) = try Self.validateUpdateDraftSelectors(arguments)
            let to = toArray.compactMap { $0.stringValue }
            let cc = try optionalStringArray(arguments, key: "cc")
            let bcc = try optionalStringArray(arguments, key: "bcc")
            let attachments = try optionalStringArray(arguments, key: "attachments")
            let format = try parseBodyFormatArgument(arguments["format"])
            let fromAddress = arguments["from_address"]?.stringValue
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            let result = try await mailController.updateDraft(
                draftId: draftId, subjectMatch: subjectMatch,
                accountName: arguments["account_name"]?.stringValue, accountId: accountId,
                to: to, subject: subject, body: body, cc: cc, bcc: bcc,
                attachments: attachments, format: format,
                fromAddress: fromAddress, signature: signature)
            return formatJSON(result)

        // Attachment Tools
        case "list_attachments":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, and account_name are required")
            }
            if let (rowId, sqliteAttachments, mailboxUrl) = try indexAttachmentRows(invokedTool, id: id) {
                // Cross-validate SQLite metadata against actual .emlx contents
                // (issue #24): SQLite caches attachment rows even after Mail.app
                // strips the binary on Sent / IMAP lazy-load, leaving stale
                // entries that save_attachment then fails to extract. Filter
                // SQLite results to names actually present in the .emlx body.
                if let mailboxUrl {
                    do {
                        // #105: the savability keys ARE the validated names
                        // (== attachmentNames), so one .emlx parse yields both
                        // the cross-validation set and the savable field.
                        // #183: thread the SQLite attachment_id per name so the
                        // name-free part-dir probe can rescue degraded-disk-name
                        // false negatives; #238: a negative verdict carries a
                        // reason (not_downloaded vs not_extractable).
                        var partIds = [String: String]()
                        for entry in sqliteAttachments {
                            if let n = entry["name"] as? String,
                               let pid = entry["attachment_id"] as? String {
                                partIds[n] = pid
                            }
                        }
                        let detail = try EmlxParser.attachmentSavabilityDetail(
                            rowId: rowId,
                            mailboxURL: mailboxUrl,
                            partIds: partIds
                        )
                        let validated = crossValidateAttachments(
                            sqliteAttachments: sqliteAttachments,
                            realNames: Set(detail.keys),
                            savability: detail.mapValues(\.savable),
                            unsavableReasons: detail.compactMapValues { $0.reason?.rawValue }
                        )
                        // #115 observability: cross-validation silently
                        // dropping every SQLite row is the symptom users hit
                        // (list_attachments returns [] despite a visible
                        // paperclip). Surface it on stderr so a parser/name
                        // mismatch is diagnosable instead of invisible.
                        if validated.isEmpty && !sqliteAttachments.isEmpty {
                            let message = "WARN: list_attachments cross-validation dropped "
                                + "all \(sqliteAttachments.count) SQLite attachment row(s) "
                                + "for rowId=\(rowId): no SQLite name matched a .emlx-parsed "
                                + "attachment name (parsed names: "
                                + "\(Set(detail.keys).sorted())); returning []\n"
                            Diagnostics.emit(message)
                        }
                        return formatJSON(validated)
                    } catch {
                        // .emlx unreadable / parse failed — log and fall back
                        // to raw SQLite metadata (matches save_attachment's
                        // fallback pattern). Caller may still hit the same
                        // not-found error on save, but we don't degrade the
                        // pre-#24 behavior for callers whose .emlx layer is
                        // genuinely broken.
                        let message = "list_attachments emlx validation failed for "
                            + "rowId=\(rowId): \(error.localizedDescription); "
                            + "returning unvalidated SQLite metadata\n"
                        Diagnostics.emit(message)
                    }
                }
                return formatJSON(sqliteAttachments)
            }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            let attachments = try await mailController.listAttachments(id: id, mailbox: mailbox, accountName: accountName, accountId: accountId)
            return formatJSON(attachments)

        case "save_attachment":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let attachmentName = arguments["attachment_name"]?.stringValue,
                  let savePath = arguments["save_path"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, account_name, attachment_name, and save_path are required")
            }
            // Optional #101 disambiguation parameter. When provided AND non-empty,
            // the Tier 2 AppleScript fallback uses Mail.app's `(account id "<UUID>")`
            // selector — globally unique — bypassing the display_name collision
            // that produces -1728 / -1719 errors. When absent, Tier 2 falls back
            // to the legacy `account "<display_name>"` form for backward compat.
            // Tier 1 fast path is unaffected (never touches account_name).
            // (#176: not wrapped here — save_attachment feeds resolveAccountId
            // explicitly below at the Tier 2 boundary.)
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            // #272: opt-in best-effort recovery for a server-side-only attachment
            // (default off). Only consulted when BOTH tiers fail on the
            // not_downloaded / -10000 path below.
            let downloadIfMissing = arguments["download_if_missing"]?.boolValue ?? false
            let allowEmpty = arguments["allow_empty"]?.boolValue ?? false
            // #402: authorize and pin the destination before lookup or Mail work.
            // Publication is outside the extraction catch: it must never fallback.
            let destination = try AttachmentDestination(savePath: savePath)
            var localCopyConfirmedMissing = false
            var localCopyNotDownloaded = false
            var localFailure = Self.missingIndex
            if let reader = indexReader, let rowId = Int(id) {
                localFailure = "The message has no matching local mailbox row."
                var localData: Data?
                do {
                    if let mailboxUrl = try reader.mailboxURL(forMessageId: rowId) {
                        // #183: thread the Envelope Index attachment_id so the
                        // name-free part-dir probe can rescue a degraded disk
                        // filename (best-effort lookup; nil keeps prior behavior).
                        // A failed lookup is logged and only loses the rescue hint (#549).
                        let partId: String?
                        do {
                            partId = try reader.listAttachments(messageId: rowId)
                                .first { ($0["name"] as? String) == attachmentName }?["attachment_id"] as? String
                        } catch {
                            partId = nil
                            Diagnostics.emit(
                                "save_attachment: Envelope Index attachment lookup failed for rowId=\(rowId): "
                                + "\(error.localizedDescription); continuing without the part id\n")
                        }
                        localData = try EmlxParser.attachmentData(
                            rowId: rowId,
                            mailboxURL: mailboxUrl,
                            attachmentName: attachmentName,
                            partId: partId
                        )
                    }
                } catch MailSQLiteError.attachmentEmpty(let name) where allowEmpty {
                    // Only the extractor's attested empty-part result permits this.
                    localData = Data()
                    Diagnostics.emit(
                        "save_attachment: '\(name)' is an empty MIME part; writing 0 bytes "
                        + "under allow_empty (#347)\n")
                } catch {
                    if appAccess == .never {
                        // Only return the type of failure. An extractor error
                        // can carry a local path or an untrusted filename.
                        switch error {
                        case MailSQLiteError.attachmentNotDownloaded:
                            localFailure = "The attachment is not downloaded (not_downloaded)."
                        case MailSQLiteError.attachmentEmpty:
                            localFailure = "The MIME part is empty. Use allow_empty to save an attested empty part."
                        case MailSQLiteError.attachmentTooLarge:
                            localFailure = "The attachment exceeds the local extraction size limit."
                        case MailSQLiteError.attachmentNotFound:
                            localFailure = "The requested attachment is missing from the local message."
                        default:
                            localFailure = "Cannot read the local attachment. Check Full Disk Access and the local copy."
                        }
                        throw MailAccessPolicy.unavailable(invokedTool, localFailure)
                    }
                    if case MailSQLiteError.attachmentNotFound = error {
                        localCopyConfirmedMissing = true
                    }
                    // #347 — without the override an empty part behaves exactly
                    // as it did when it threw `attachmentNotFound`: no local
                    // bytes, give AppleScript its turn.
                    if case MailSQLiteError.attachmentEmpty = error {
                        localCopyConfirmedMissing = true
                    }
                    // #238: local state PROVES the part was never fetched from
                    // the server. Still give AppleScript a turn (it may trigger
                    // a fetch — unverified, #238 (a)), but remember the proof so
                    // a Tier-2 failure surfaces the actionable message instead
                    // of the opaque -10000.
                    if case MailSQLiteError.attachmentNotDownloaded = error {
                        localCopyNotDownloaded = true
                    }
                    // Log the cause so silent fallbacks are observable,
                    // then fall through to the AppleScript fallback below.
                    let message = "SQLite save_attachment fast path failed: "
                        + "\(error.localizedDescription), "
                        + "falling through to AppleScript\n"
                    Diagnostics.emit(message)
                }
                if let localData {
                    if AttachmentDestination.tier1BytesArePublishable(localData, allowEmpty: allowEmpty) {
                        return try destination.publish(localData, allowEmpty: allowEmpty)
                    }
                    if appAccess == .never {
                        throw MailAccessPolicy.unavailable(invokedTool, "The local attachment cache returned no bytes.")
                    }
                    Diagnostics.emit("SQLite save_attachment fast path read 0 bytes "
                        + "(stale cache, #314), falling through to AppleScript\n")
                }
            }
            guard appAccess == .auto else { throw MailAccessPolicy.unavailable(invokedTool, localFailure) }
            // Tier 2: AppleScript fallback. Use the #101 6-arg overload (preferring
            // account_id when provided) — when account_id is nil/empty, behavior
            // is identical to the legacy 5-arg path (display_name selector).
            // #173 → #176: normalize an email-form account_name to its account
            // UUID first — SQLite-path tools emit the AccountsMap email, which the
            // display_name selector can never match (-1728). Ambiguity throws an
            // actionable error; the upgrade is logged inside the resolver.
            let resolvedAccountId = try resolveAccountId(
                accountId: accountId, accountName: accountName, tool: invokedTool)
            do {
                return try await mailController.saveAttachment(
                    id: id,
                    mailbox: mailbox,
                    accountId: resolvedAccountId,
                    accountName: accountName,
                    attachmentName: attachmentName,
                    destination: destination,
                    allowEmpty: allowEmpty
                )
            } catch MailError.attachmentWriteUnverified(let path, let problem) {
                // #347 — the gate that never fired. #314's verifier threw the
                // generic `operationFailed`, which this `catch` (matching
                // `scriptFailed`) cannot see, so a 0-byte write propagated
                // straight past the recovery its own message recommended:
                // "try save_attachment with download_if_missing" — already on.
                //
                // No `notDownloaded` precondition here, unlike the -10000 arm
                // below: a reported-success-with-no-bytes IS the evidence that
                // the bytes are not local, so opt-in alone qualifies.
                guard shouldAttemptDownloadRetry(afterUnverifiedWrite: problem,
                                                 downloadIfMissing: downloadIfMissing) else {
                    throw MailError.attachmentWriteUnverified(path: path, problem: problem)
                }
                return try await mailController.saveAttachmentRetryingForDownload(
                    id: id,
                    mailbox: mailbox,
                    accountId: resolvedAccountId,
                    accountName: accountName,
                    attachmentName: attachmentName,
                    destination: destination,
                    allowEmpty: allowEmpty,
                    enteredAfterUnverifiedWrite: problem
                )
            } catch MailError.scriptFailed(let message, let code) {
                // #272: opt-in best-effort recovery. Local state proved the part
                // is server-side only AND both tiers failed on the generic
                // -10000 (unfetched-binary class) AND the caller asked for it —
                // nudge Mail to fetch, then poll-retry the save. Fails honestly
                // (not_downloaded) on timeout, so a non-opt-in caller and a
                // genuinely-unfetchable part behave exactly as before.
                if shouldAttemptDownloadRetry(
                    notDownloaded: localCopyNotDownloaded, scriptCode: code,
                    downloadIfMissing: downloadIfMissing) {
                    return try await mailController.saveAttachmentRetryingForDownload(
                        id: id,
                        mailbox: mailbox,
                        accountId: resolvedAccountId,
                        accountName: accountName,
                        attachmentName: attachmentName,
                        destination: destination,
                        allowEmpty: allowEmpty
                    )
                }
                // #238: local .emlx state proved the part is server-side only —
                // both tiers failing on the GENERIC AppleEvent failure (-10000,
                // the "not found"-class Mail raises for an unfetched binary)
                // means there is no local recovery path; say so instead of the
                // opaque -10000. Other codes (permissions, bad destination)
                // keep their own specific errors (#238 verify REQUIRED).
                if localCopyNotDownloaded && code == -10000 {
                    throw MailError.operationFailed(
                        MailSQLiteError.attachmentNotDownloaded(name: attachmentName)
                            .localizedDescription)
                }
                // #103: re-word the generic -10000 "AppleEvent handler failed"
                // into actionable recovery steps; any other code rethrows as-is.
                if let hint = saveAttachmentAppleEventHint(
                    code: code, accountName: accountName, rawMessage: message,
                    localCopyConfirmedMissing: localCopyConfirmedMissing) {
                    throw MailError.operationFailed(hint)
                }
                throw MailError.scriptFailed(message: message, code: code)
            }

        // VIP Tools
        case "list_vip_senders":
            if let reader = try readIndex(for: invokedTool) {
                do {
                    return formatJSON(try reader.listVIPSenders())
                } catch {
                    // #661: a list that was not read is not an empty list.
                    if appAccess == .never { throw MailAccessPolicy.unavailable(invokedTool, error.localizedDescription) }
                    Diagnostics.emit("\(invokedTool) local read failed (\(error.localizedDescription)); "
                        + "falling through to AppleScript\n")
                }
            }
            let vips = try await mailController.listVIPSenders()
            return formatJSON(vips)

        // Smart Mailbox Tools (#763): the plist store and the Envelope Index; Mail's AppleScript has no smart mailboxes.
        case "list_smart_mailboxes":
            let store = SmartMailboxStore(directory: smartMailboxDirectory ?? SmartMailboxStore.defaultDirectory)
            return formatJSON(try store.list().map(SmartMailboxJSON.listed))

        case "list_smart_mailbox_messages":
            guard let smartId = arguments["id"]?.stringValue, !smartId.isEmpty else {
                throw MailError.invalidParameter("id is required (a smart mailbox id from list_smart_mailboxes)")
            }
            let smartLimit = try SmartMailboxMessages.limit(from: arguments["limit"])
            var smartMessages = SmartMailboxMessages(
                store: SmartMailboxStore(directory: smartMailboxDirectory ?? SmartMailboxStore.defaultDirectory),
                reader: indexReader, control: mailController)
            // #777: roles from mailbox-roles.json come first; `never` does not ask Mail for the rest.
            smartMessages.appAccess = appAccess
            if let reader = indexReader {
                let roles = LocalMailboxRoles(directory: rolesDirectory, reader: reader, appAccess: appAccess)
                smartMessages.configuredRoles = { try roles.configuration() }
            }
            return formatJSON(try await smartMessages.run(id: smartId, limit: smartLimit))

        case "create_smart_mailbox", "update_smart_mailbox":
            let smartEditor = SmartMailboxEditor(
                store: SmartMailboxStore(directory: smartMailboxDirectory ?? SmartMailboxStore.defaultDirectory),
                control: smartMailboxControl ?? mailController,
                mailAppPath: smartMailboxMailAppPath ?? SmartMailboxLocalization.defaultMailAppPath)
            return formatJSON(try await smartEditor.run(update: invokedTool == "update_smart_mailbox", arguments: arguments))

        // Rule Tools
        case "list_rules":
            return try await readSetting(invokedTool) { try await mailController.listRules() }

        case "enable_rule":
            guard let name = arguments["name"]?.stringValue,
                  let enabled = arguments["enabled"]?.boolValue else {
                throw MailError.invalidParameter("name and enabled are required")
            }
            return try await mailController.enableRule(name: name, enabled: enabled)

        case "get_rule_details":
            guard let name = arguments["name"]?.stringValue else {
                throw MailError.invalidParameter("name is required")
            }
            return try await readSetting(invokedTool, name: name) { try await mailController.getRuleDetails(name: name) }

        case "create_rule":
            guard let name = arguments["name"]?.stringValue else {
                throw MailError.invalidParameter("name is required")
            }
            let conditions = arguments["conditions"]?.arrayValue?.compactMap { value -> [String: String]? in
                guard let obj = value.objectValue else { return nil }
                var dict: [String: String] = [:]
                for (k, v) in obj {
                    if let str = v.stringValue {
                        dict[k] = str
                    }
                }
                return dict
            } ?? []
            // #140 — guard each condition's qualifier against the Apple Mail
            // RuleQualifier whitelist before delegating. Conditions missing
            // qualifier (or header / expression) are filtered out downstream
            // by the builder; only present-but-non-whitelisted values throw.
            for condition in conditions {
                if let qualifier = condition["qualifier"], !ruleQualifierWhitelist.contains(qualifier) {
                    throw MailError.invalidParameter(
                        "condition qualifier must be one of: begins with value, does contain value, "
                        + "does not contain value, ends with value, equal to value, less than value, "
                        + "greater than value, none (got: \"\(qualifier)\")")
                }
            }
            let actions = arguments["actions"]?.objectValue?.reduce(into: [String: Any]()) { result, pair in
                if let str = pair.value.stringValue {
                    result[pair.key] = str
                } else if let bool = pair.value.boolValue {
                    result[pair.key] = bool
                }
            } ?? [:]
            return try await mailController.createRule(name: name, conditions: conditions, actions: actions)

        case "delete_rule":
            guard let name = arguments["name"]?.stringValue else {
                throw MailError.invalidParameter("name is required")
            }
            return try await mailController.deleteRule(name: name)

        // Mail Check & Sync Tools
        case "check_for_new_mail":
            // #191: optional account_id escape hatch (mirrors #104/#176). Resolve only
            // when a selector is supplied so the check-all path (no account) is unchanged.
            let accountName = arguments["account_name"]?.stringValue
            let rawAccountId = decodeAccountId(arguments, tool: invokedTool)
            let resolvedAccountId = hasAccountSelector(accountId: rawAccountId, accountName: accountName)
                ? try resolveAccountId(accountId: rawAccountId, accountName: accountName ?? "", tool: invokedTool)
                : nil
            return try await mailController.checkForNewMail(accountName: accountName, accountId: resolvedAccountId)

        case "synchronize_account":
            // #191: account_id is a genuine standalone escape hatch — require AT LEAST
            // ONE of account_name / account_id (not account_name unconditionally), so a
            // caller holding only a UUID (e.g. from a search_emails round-trip, or an EWS
            // account whose AccountsMap stores the UUID) can sync without a dummy name.
            let syncAccountName = arguments["account_name"]?.stringValue
            let syncRawAccountId = decodeAccountId(arguments, tool: invokedTool)
            guard hasAccountSelector(accountId: syncRawAccountId, accountName: syncAccountName) else {
                throw MailError.invalidParameter("synchronize_account requires account_name or account_id")
            }
            // Resolve an email-form account_name to the collision-free UUID selector via
            // the shared #176 chokepoint (was a bare description selector → -1728).
            let syncResolvedAccountId = try resolveAccountId(
                accountId: syncRawAccountId, accountName: syncAccountName ?? "", tool: invokedTool)
            return try await mailController.synchronizeAccount(
                accountName: syncAccountName ?? "", accountId: syncResolvedAccountId)

        // Advanced Email Tools
        case "copy_email":
            let id = try requireMessageId(arguments)
            guard let fromMailbox = arguments["from_mailbox"]?.stringValue,
                  let toMailbox = arguments["to_mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("from_mailbox, to_mailbox, and account_name are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.copyEmail(id: id, fromMailbox: fromMailbox, toMailbox: toMailbox, accountName: accountName, accountId: accountId)

        case "set_flag_color":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let colorIndex = arguments["color_index"]?.intValue else {
                throw MailError.invalidParameter("mailbox, account_name, and color_index are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.setFlagColor(id: id, mailbox: mailbox, accountId: accountId, accountName: accountName, colorIndex: colorIndex)

        case "set_background_color":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let color = arguments["color"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, account_name, and color are required")
            }
            guard backgroundColorWhitelist.contains(color) else {
                throw MailError.invalidParameter(
                    "color must be one of: blue, gray, green, none, orange, purple, red, yellow (got: \"\(color)\")")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.setBackgroundColor(id: id, mailbox: mailbox, accountId: accountId, accountName: accountName, color: color)

        case "mark_as_junk":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let isJunk = arguments["is_junk"]?.boolValue else {
                throw MailError.invalidParameter("mailbox, account_name, and is_junk are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            return try await mailController.markAsJunk(id: id, mailbox: mailbox, accountId: accountId, accountName: accountName, isJunk: isJunk)

        case "get_email_headers":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, and account_name are required")
            }
            let headers: String? = try readLocalMessage(invokedTool, id: id) { reader, rowID in
                guard let url = try reader.mailboxURL(forMessageId: rowID) else { return nil }
                return try EmlxParser.readHeaders(rowId: rowID, mailboxURL: url)
            }
            if let headers { return headers }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            return try await mailController.getEmailHeaders(id: id, mailbox: mailbox, accountName: accountName, accountId: accountId)

        case "get_email_source":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, and account_name are required")
            }
            let source: String? = try readLocalMessage(invokedTool, id: id) { reader, rowID in
                guard let url = try reader.mailboxURL(forMessageId: rowID) else { return nil }
                return try EmlxParser.readSource(rowId: rowID, mailboxURL: url)
            }
            if let source { return source }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            return try await mailController.getEmailSource(id: id, mailbox: mailbox, accountName: accountName, accountId: accountId)

        case SendDraftTool.name:
            return try await SendDraftTool.run(arguments, SendDraftTool.Environment(
                stateDirectory: directTransport.stateDirectory,
                password: directTransport.password,
                openSession: directTransport.openSession,
                localMessageID: { [self] row in try localDraftMessageID(row) },
                now: Date.init))

        case AppendDraftTool.name:
            return try await AppendDraftTool.run(arguments, AppendDraftTool.Environment(
                stateDirectory: directTransport.stateDirectory,
                password: directTransport.password,
                openSession: directTransport.openSession,
                now: Date.init,
                newID: UUID.init))

        case "redirect_email":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue,
                  let toArray = arguments["to"]?.arrayValue else {
                throw MailError.invalidParameter("mailbox, account_name, and to are required")
            }
            let accountId = try resolveAccountId(accountId: decodeAccountId(arguments, tool: invokedTool), accountName: accountName, tool: invokedTool)
            let to = toArray.compactMap { $0.stringValue }
            return try await mailController.redirectEmail(id: id, mailbox: mailbox, accountName: accountName, to: to, accountId: accountId)

        case "get_email_metadata":
            let id = try requireMessageId(arguments)
            guard let mailbox = arguments["mailbox"]?.stringValue,
                  let accountName = arguments["account_name"]?.stringValue else {
                throw MailError.invalidParameter("mailbox, and account_name are required")
            }
            let local = try readLocalMessage(invokedTool, id: id) { reader, rowID in
                try reader.getEmailMetadata(messageId: rowID)
            }
            if let local { return formatJSON(local) }
            let accountId = decodeAccountId(arguments, tool: invokedTool)
            let metadata = try await mailController.getEmailMetadata(id: id, mailbox: mailbox, accountName: accountName, accountId: accountId)
            return formatJSON(metadata)

        // Signature Tools
        case "list_signatures":
            return try await readSetting(invokedTool) { try await mailController.listSignatures() }

        case "get_signature":
            guard let name = arguments["name"]?.stringValue else {
                throw MailError.invalidParameter("name is required")
            }
            return try await readSetting(invokedTool, name: name) { try await mailController.getSignature(name: name) }

        // SMTP Server Tools
        case "list_smtp_servers":
            return try await readSetting(invokedTool) { try await mailController.listSMTPServers() }

        // Special Mailboxes
        case "get_special_mailboxes":
            // #179: optional account selector → per-account special-mailbox real names.
            let rawAccountId = decodeAccountId(arguments, tool: invokedTool)
            let accountName = arguments["account_name"]?.stringValue
            let explicitAccountId = !(rawAccountId ?? "").isEmpty
            let hasSelector = explicitAccountId || !(accountName ?? "").isEmpty
            // Only resolve when a selector was actually supplied — the no-selector
            // path must stay byte-unchanged (no resolver step / side effects). When a
            // selector is present, resolve an email-form account_name to its UUID via
            // the shared chokepoint so matching uses the collision-free `account id`
            // selector, not the description namespace (same as the write tools, #176).
            let resolvedAccountId = hasSelector
                ? try resolveAccountId(accountId: rawAccountId, accountName: accountName ?? "", tool: invokedTool)
                : nil
            // The no-match/ambiguity hint must name the selector the builder matched
            // on, not a co-supplied one (#179 verify R4, findings 2/5): when an
            // explicit account_id is given the builder matches the UUID, so suppress
            // account_name in the hint; otherwise reference the account_name the user
            // typed (preserving the email→UUID non-laundering fix).
            let hintAccountName = specialMailboxesHintAccountName(explicitAccountId: explicitAccountId, accountName: accountName)
            if let local = try localRoles.getSpecialMailboxes(accountId: resolvedAccountId) { return formatJSON(local) }
            var mailboxes = try await mailController.getSpecialMailboxes(accountId: resolvedAccountId, accountName: hintAccountName)
            // #376: `<type>_path` comes from Envelope Index candidates (the same
            // representation `search_emails`'s `mailbox` field carries) and is
            // returned only when Mail's own mailbox and container objects confirm
            // the candidate. Names never prove a role (#345's sibling join let two
            // ordinary folders corroborate each other). Fail-open at every step:
            // no index (EWS / missing FDA), no candidate, or an unconfirmed or
            // unverifiable one OMITS the key while the leaf stays present.
            if hasSelector, let reader = indexReader,
               let matchedId = mailboxes["account_id"] as? String, !matchedId.isEmpty {
                do {
                    let mailboxRows = try reader.listMailboxes(accountId: matchedId)
                    let mailboxEntries: [(path: String, components: [String])] = mailboxRows.compactMap { row in
                        guard let path = row["name"] as? String else { return nil }
                        return (path, (row["path_components"] as? [String]) ?? [path])
                    }
                    let leaves = perAccountSpecialMailboxes.compactMap { special -> (key: String, leaf: String)? in
                        guard let leaf = mailboxes[special.key] as? String else { return nil }
                        return (special.key, leaf)
                    }
                    let candidates = specialMailboxPathCandidates(leaves: leaves, mailboxes: mailboxEntries)
                    if !candidates.isEmpty {
                        let proof = try await mailController.confirmSpecialMailboxPaths(accountId: matchedId, candidates: candidates)
                        for (key, path) in confirmedSpecialMailboxPaths(candidates: candidates, proof: proof) {
                            mailboxes[key + "_path"] = path
                        }
                        if proof.results.contains(where: { !$0.available }) {
                            Diagnostics.emit("Some special-mailbox path candidates could not be verified; only native-confirmed paths are returned\n")
                        }
                    }
                } catch {
                    // Either step can fail: reading the index's mailboxes, or the proof.
                    Diagnostics.emit("Special-mailbox paths unavailable (index read or native verification failed: \(error.localizedDescription)); returning leaf names only\n")
                }
            }
            return formatJSON(mailboxes)

        // Address Tools
        case "extract_name_from_address":
            guard let address = arguments["address"]?.stringValue else {
                throw MailError.invalidParameter("address is required")
            }
            return try LocalAddressParser.parse(address).name

        case "extract_address":
            guard let address = arguments["address"]?.stringValue else {
                throw MailError.invalidParameter("address is required")
            }
            return try LocalAddressParser.parse(address).address

        // Application Tools
        case "get_mail_app_info":
            return try await readSetting(invokedTool) { try await mailController.getMailAppInfo() }

        case "open_mailto":
            guard let url = arguments["url"]?.stringValue else {
                throw MailError.invalidParameter("url is required")
            }
            return try await mailController.openMailtoURL(url: url)

        // Import Tools
        case "import_mailbox":
            guard let path = arguments["path"]?.stringValue else {
                throw MailError.invalidParameter("path is required")
            }
            return try await mailController.importMailbox(path: path)

        // Batch Tools
        case "export_emails_markdown", "batch_export_emails_markdown":
            // #233: one dual-name case label — the canonical name and the
            // deprecated alias can never diverge in behavior. Old-name calls
            // get a one-line stderr deprecation warn; the result is identical.
            if name == "export_emails_markdown" {
                Diagnostics.emit(exportAliasDeprecationWarning())
            }
            guard let idsArray = arguments["ids"]?.arrayValue else {
                throw MailError.invalidParameter("ids array is required")
            }
            let exportIds = idsArray.compactMap { $0.stringValue }
            guard !exportIds.isEmpty else {
                throw MailError.invalidParameter("ids must be a non-empty array of message id strings")
            }
            guard exportIds.count <= 2000 else {
                throw MailError.invalidParameter("Batch size exceeds maximum of 2000 items")
            }
            guard let outputDir = arguments["output_dir"]?.stringValue else {
                throw MailError.invalidParameter("output_dir is required")
            }
            let exportOpts = try Self.exportOptions(from: arguments)
            let refreshIdentity = try parseRefreshIdentityOption(exportOpts["refresh_identity"])
            if refreshIdentity && appAccess == .never {
                throw MailAccessPolicy.disabled(invokedTool)
            }
            guard let exportReader = indexReader else {
                throw MailError.invalidParameter("batch_export_emails_markdown (alias: export_emails_markdown) requires the SQLite envelope index, which is unavailable. " + FullDiskAccessHelp.unavailableSuffix())
            }
            let exportMailbox = arguments["mailbox"]?.stringValue ?? ""
            let exportFallbackDirection = (exportMailbox.range(of: "sent", options: .caseInsensitive) != nil
                || exportMailbox.contains("寄件")) ? "sent" : "received"
            let includeAttachments = exportOpts["include_attachments"]?.boolValue ?? false
            // #283: opt-in — keep header-only (partial-.emlx, body absent)
            // emails OUT of the corpus (status "header_only", not written)
            // instead of the default annotate-and-write.
            let skipPartial = exportOpts["skip_partial"]?.boolValue ?? false
            let skipDrafts = try parseSkipDraftsOption(exportOpts["skip_drafts"])
            let filenameStyle = try parseExportFilenameStyle(exportOpts["filename_style"])
            let filenameTemplate = exportOpts["filename_template"]?.stringValue
            var filenameOverrides: [String: String] = [:]
            if let fmap = exportOpts["filenames"]?.objectValue {
                for (k, v) in fmap { if let s = v.stringValue { filenameOverrides[k] = s } }
            }
            var extraFrontmatter: [(String, String)] = []
            if let extra = exportOpts["extra_frontmatter"]?.objectValue {
                for (k, v) in extra { if let s = v.stringValue { extraFrontmatter.append((k, s)) } }
            }
            // #197: validate output_dir. Default = anywhere under $HOME except the
            // home-relative denylist (~/Library, ~/.ssh, dotfiles, ~/bin, …). A
            // deployment can set CHE_MAIL_EXPORT_ALLOWED_ROOTS (`:`-separated
            // absolute paths) to opt into a strict allowlist — those roots then
            // REPLACE home as the allowed set (deny-by-default).
            let exportAllowedRoots = AllowedRootsValidator.environmentRoots
            let validatedDir: URL
            do {
                validatedDir = try AllowedRootsValidator().validate(outputDir, allowedRoots: exportAllowedRoots)
            } catch {
                throw Self.exportPolicyRejection(parameter: "output_dir", reason: error)
            }
            // #177: optional dedup skip-set — a file (validated read-only under the
            // SAME allowed-roots policy as output_dir) listing already-archived
            // RFC 5322 Message-IDs, one per line; blank lines and `#` comments
            // ignored. Missing/unreadable → empty set (a first-ever archive has no
            // index yet); out-of-roots → write-safety error. The file is parsed only
            // as a Message-ID list and never echoed back.
            var skipMessageIds: Set<String> = []
            if let skipPath = arguments["skip_message_ids_path"]?.stringValue, !skipPath.isEmpty {
                let validatedSkip: URL
                do {
                    validatedSkip = try AllowedRootsValidator().validate(skipPath, allowedRoots: exportAllowedRoots)
                } catch {
                    throw Self.exportPolicyRejection(parameter: "skip_message_ids_path", reason: error)
                }
                // Read only a regular file ≤64MB (stat BEFORE open: a FIFO would
                // hang `String(contentsOf:)`, a huge file would OOM — neither is a
                // legit archive index). Any miss → empty skip-set + stderr note.
                let skipContents: String? = {
                    let fm = FileManager.default
                    guard let attrs = try? fm.attributesOfItem(atPath: validatedSkip.path),
                          (attrs[.type] as? FileAttributeType) == .typeRegular,
                          (attrs[.size] as? Int ?? Int.max) <= 64 * 1024 * 1024 else {
                        return nil
                    }
                    return try? String(contentsOf: validatedSkip, encoding: .utf8)
                }()
                if let contents = skipContents {
                    skipMessageIds = Self.parseSkipMessageIds(contents)
                } else {
                    Diagnostics.emit((
                        "export_emails_markdown: skip_message_ids_path not a readable regular file ≤64MB — "
                        + "treating as empty skip-set (#177)\n"))
                }
            }
            try Task.checkCancellation()
            let identityLookup: AccountIdentityLookup
            if appAccess == .never {
                identityLookup = .unavailable("Mail access disabled")
            } else if refreshIdentity {
                identityLookup = await accountIdentityCache.get(forceRefresh: true)
            } else {
                identityLookup = await accountIdentityCache.cachedLookup()
            }
            try Task.checkCancellation()
            let fallbackAccounts = identityLookup.snapshot == nil ? exportReader.listAccounts() : []
            let exportIdentity = ExportAccountIdentity(lookup: identityLookup, sqliteAccounts: fallbackAccounts)
            var exportManifest = try ExportEmailsMarkdown.run(
                ids: exportIds, outputDir: validatedDir,
                ownAddresses: exportIdentity.ownAddresses, fallbackDirection: exportFallbackDirection,
                includeAttachments: includeAttachments, filenameTemplate: filenameTemplate,
                filenameOverrides: filenameOverrides, extraFrontmatter: extraFrontmatter,
                filenameStyle: filenameStyle,
                identityResolvable: { id in
                    guard exportIdentity.complete else { return false }
                    // Fail CLOSED: anything we cannot resolve to a known
                    // address-bearing account is "cannot tell" → disclosed,
                    // never silently resolved to `received` (#351).
                    guard let rowId = Int(id) else { return false }
                    let url: String?
                    do { url = try exportReader.mailboxURL(forMessageId: rowId) } catch {
                        // Still "cannot tell" (#549): logged, never a silent nil.
                        Diagnostics.emit("SQLite batch_export identity lookup failed for rowId=\(rowId): "
                            + "\(error.localizedDescription); reporting the direction as not inferred\n")
                        return false
                    }
                    guard let url, let mailbox = MailboxURL.decode(url) else { return false }
                    // Hex case carries no meaning in a UUID, and the rest of
                    // the reader already folds it (#343 verify) — a store that
                    // reports one case in the account map and the other in the
                    // mailbox URL would otherwise look unresolvable.
                    return exportIdentity.canClassifyNonMatch(accountID: mailbox.accountUUID)
                },
                authoritativeIdentityEvidence: exportIdentity.authoritativePositiveEvidence,
                fetch: { id in
                    guard let rowId = Int(id) else {
                        throw MailError.invalidParameter("id '\(id)' is not a numeric rowId")
                    }
                    guard let mailboxUrl = try exportReader.mailboxURL(forMessageId: rowId) else {
                        throw MailError.invalidParameter("rowId \(rowId) is not in the envelope index")
                    }
                    return try EmlxParser.readEmail(rowId: rowId, mailboxURL: mailboxUrl, format: "text")
                },
                attachmentNamesFor: { id in
                    guard let rowId = Int(id),
                          let mailboxUrl = try exportReader.mailboxURL(forMessageId: rowId) else { return [] }
                    return Array(try EmlxParser.attachmentNames(rowId: rowId, mailboxURL: mailboxUrl))
                },
                attachmentData: { id, name in
                    guard let rowId = Int(id),
                          let mailboxUrl = try exportReader.mailboxURL(forMessageId: rowId) else {
                        throw MailError.invalidParameter("rowId not resolvable for attachment '\(name)'")
                    }
                    // #200: extract bytes only — ExportEmailsMarkdown owns the
                    // race-free write via RaceFreeFileWriter.
                    return try EmlxParser.attachmentData(rowId: rowId, mailboxURL: mailboxUrl, attachmentName: name)
                },
                skipMessageIds: skipMessageIds,
                skipPartial: skipPartial,
                skipDrafts: skipDrafts,
                draftStatusFor: { id in
                    guard let rowId = Int(id) else { throw MailError.invalidParameter("id is not a numeric rowId") }
                    return try exportReader.messageIsDraft(messageId: rowId)
                })
            exportIdentity.annotate(&exportManifest)
            return formatJSON(exportManifest.jsonObject)

        case "get_emails_batch":
            guard let emailsArray = arguments["emails"]?.arrayValue else {
                throw MailError.invalidParameter("emails array is required")
            }
            guard emailsArray.count <= 50 else {
                throw MailError.invalidParameter("Batch size exceeds maximum of 50 items")
            }
            let format = arguments["format"]?.stringValue ?? "html"
            var results: [[String: Any]] = []
            for emailVal in emailsArray {
                guard let obj = emailVal.objectValue,
                      let id = obj["id"]?.stringValue,
                      let mailbox = obj["mailbox"]?.stringValue,
                      let accountName = obj["account_name"]?.stringValue else {
                    results.append(["error": "Missing required fields (id, mailbox, account_name)"])
                    continue
                }
                // The id is checked first, under either policy: it would otherwise reach a Mail
                // script as an object reference.
                guard Int(id) != nil else {
                    results.append(["id": id, "error": "id must be a numeric message id"])
                    continue
                }
                // #180: per-item account_id (UUID) threads into the AppleScript
                // fallback so a Gmail / ambiguous display_name resolves via the
                // `account id` selector. Empty/absent → resolveAccountRef falls
                // back to account_name. SQLite fast path is account-agnostic.
                // Uses decodeAccountId (not raw obj["account_id"]) so a non-string
                // per-item account_id emits the same stderr warning as the single
                // tools (verify #192 LOW: warning parity) — `obj` is the per-item
                // [String: Value] dict, the shape decodeAccountId expects.
                let accountId = decodeAccountId(obj, tool: invokedTool)
                do {
                    let content: EmailContent? = try readLocalMessage(invokedTool, id: id, perItem: true) { reader, rowID in
                        guard let url = try reader.mailboxURL(forMessageId: rowID) else { return nil }
                        return try EmlxParser.readEmail(rowId: rowID, mailboxURL: url, format: format)
                    }
                    if let content {
                        var entry = Self.emailResultObject(id: id, content: content)
                        // #274: the batch never requests a download for a partial body.
                        if Self.partialBodyNotDownloaded(content: content, format: format) {
                            entry["body_downloaded"] = false
                        }
                        results.append(entry)
                        continue
                    }
                    let email = try await mailController.getEmail(id: id, mailbox: mailbox, accountName: accountName, accountId: accountId, format: format)
                    results.append(email)
                } catch {
                    results.append(["id": id, "error": error.localizedDescription])
                }
            }
            return formatJSON(results)

        case "list_attachments_batch":
            guard let emailsArray = arguments["emails"]?.arrayValue else {
                throw MailError.invalidParameter("emails array is required")
            }
            guard emailsArray.count <= 50 else {
                throw MailError.invalidParameter("Batch size exceeds maximum of 50 items")
            }
            var results: [[String: Any]] = []
            for emailVal in emailsArray {
                guard let obj = emailVal.objectValue,
                      let id = obj["id"]?.stringValue,
                      let mailbox = obj["mailbox"]?.stringValue,
                      let accountName = obj["account_name"]?.stringValue else {
                    results.append(["error": "Missing required fields (id, mailbox, account_name)"])
                    continue
                }
                // The id is checked first, under either policy: it would otherwise reach a Mail
                // script as an object reference.
                guard Int(id) != nil else {
                    results.append(["id": id, "error": "id must be a numeric message id"])
                    continue
                }
                // #180: per-item account_id (UUID) threads into the AppleScript
                // fallback so a Gmail / ambiguous display_name resolves via the
                // `account id` selector. Empty/absent → resolveAccountRef falls
                // back to account_name. SQLite fast path is account-agnostic.
                // Uses decodeAccountId (not raw obj["account_id"]) so a non-string
                // per-item account_id emits the same stderr warning as the single
                // tools (verify #192 LOW: warning parity) — `obj` is the per-item
                // [String: Value] dict, the shape decodeAccountId expects.
                let accountId = decodeAccountId(obj, tool: invokedTool)
                do {
                    if let (rowId, sqliteAttachments, mailboxUrl) = try indexAttachmentRows(
                        invokedTool, id: id, perItem: true) {
                        var attachments = sqliteAttachments
                        if let mailboxUrl {
                            do {
                                // #105: one .emlx parse → cross-validation set
                                // (savability.keys) + the per-row `savable` field.
                                let savability = try EmlxParser.attachmentSavability(
                                    rowId: rowId,
                                    mailboxURL: mailboxUrl
                                )
                                attachments = crossValidateAttachments(
                                    sqliteAttachments: sqliteAttachments,
                                    realNames: Set(savability.keys),
                                    savability: savability
                                )
                                // #115 observability — see the single-message
                                // `list_attachments` path for rationale.
                                if attachments.isEmpty && !sqliteAttachments.isEmpty {
                                    let message = "WARN: list_attachments_batch cross-validation "
                                        + "dropped all \(sqliteAttachments.count) SQLite "
                                        + "attachment row(s) for rowId=\(rowId): no SQLite name "
                                        + "matched a .emlx-parsed attachment name (parsed names: "
                                        + "\(Set(savability.keys).sorted())); returning [] "
                                        + "for this item\n"
                                    Diagnostics.emit(message)
                                }
                            } catch {
                                let message = "list_attachments_batch emlx validation failed for "
                                    + "rowId=\(rowId): \(error.localizedDescription); "
                                    + "returning unvalidated SQLite metadata for this item\n"
                                Diagnostics.emit(message)
                            }
                        }
                        results.append(["id": id, "mailbox": mailbox, "account_name": accountName, "attachments": attachments])
                        continue
                    }
                    let attachments = try await mailController.listAttachments(id: id, mailbox: mailbox, accountName: accountName, accountId: accountId)
                    results.append(["id": id, "mailbox": mailbox, "account_name": accountName, "attachments": attachments])
                } catch {
                    results.append(["id": id, "error": error.localizedDescription])
                }
            }
            return formatJSON(results)

        default:
            throw MailError.invalidParameter("Unknown tool: \(name)")
        }
    }

    // MARK: - Helpers

    /// Format a `SearchResult` as a JSON-serializable dictionary for the
    /// `search_emails` tool response. `internal` (not `private`) so tests
    /// can directly assert the contract — particularly that `account_id`
    /// is exposed when present (#101: documented disambiguation discovery
    /// path; LLM agents read `account_id` from search results and pass
    /// it through to `save_attachment` / other AppleScript-routed tools).
    ///
    /// `account_id` is **conditionally** included — when SearchResult's
    /// `accountId` is `nil` or empty (e.g., corrupted mailbox URL upstream),
    /// the key is omitted entirely rather than emitting JSON-null. Callers
    /// can use `if "account_id" in result` to detect presence cleanly.
    static func formatSearchResultForJSON(_ r: SearchResult) -> [String: Any] {
        var dict: [String: Any] = [
            "id": String(r.id),
            "is_draft": r.isDraft.map { $0 as Any } ?? NSNull(),
            "subject": r.subject,
            "sender": r.senderAddress.isEmpty ? r.senderName : "\(r.senderName) <\(r.senderAddress)>",
            "date_received": ISO8601DateFormatter().string(from: r.dateReceived),
            "account_name": r.accountName,
            "mailbox": r.mailboxPath,
            "to": r.toRecipients,
            "cc": r.ccRecipients
        ]
        if let aid = r.accountId, !aid.isEmpty {
            dict["account_id"] = aid
        }
        return dict
    }

    /// The export's `opts` object. A misplaced flag or a non-object opts used to
    /// be ignored, which exported drafts the caller meant to skip; an explicit
    /// null still means absent, as elsewhere (#374 verify).
    static func exportOptions(from arguments: [String: Value]) throws -> [String: Value] {
        if arguments["skip_drafts"] != nil {
            throw MailError.invalidParameter("skip_drafts belongs inside opts: pass opts.skip_drafts")
        }
        guard let raw = arguments["opts"], !raw.isNull else { return [:] }
        guard let opts = raw.objectValue else { throw MailError.invalidParameter("opts must be an object") }
        return opts
    }

    /// #682: `include_message_id` — absent or null is false; present and not a boolean is a parameter
    /// error (the schema is a published contract, not runtime enforcement); true needs row objects,
    /// which `ids` and `count` do not have.
    static func parseIncludeMessageId(_ value: Value?, projection: String) throws -> Bool {
        // `Value.boolValue` here coerces the string "true"; `requireBool` is the strict reader (#35).
        let flag = try requireBool(value.map { ["include_message_id": $0] } ?? [:], key: "include_message_id", default: false)
        if flag, projection == "ids" || projection == "count" {
            throw MailError.invalidParameter(
                "include_message_id applies to projection 'full' or 'summary'; '\(projection)' returns no row objects")
        }
        return flag
    }

    /// #682: adds `message_id` to a row only when its value was read (a string, `""` for no
    /// header); an unreadable row keeps every other field and gets no key.
    static func applyMessageIDs(
        _ rows: [[String: Any]], outcomes: [MessageIDLookup.Outcome]
    ) -> [[String: Any]] {
        // Indexed, not zipped: a count mismatch must never drop a row.
        rows.enumerated().map { index, row in
            guard index < outcomes.count, case .value(let id) = outcomes[index] else { return row }
            var withID = row
            withID["message_id"] = id
            return withID
        }
    }

    /// #682: the stderr line for a call whose rows were not all readable: a fixed reason per kind
    /// and a count, never header text. nil when every row was read.
    static func messageIDUnreadableLine(
        counts: [MessageIDLookup.Unreadable: Int], total: Int
    ) -> String? {
        guard !counts.isEmpty else { return nil }
        let reasons = counts.sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.value) x \($0.key.rawValue)" }.joined(separator: "; ")
        let missing = counts.values.reduce(0, +)
        return "search_emails include_message_id: \(missing) of \(total) row(s) have no message_id (\(reasons)); the rows are still returned\n"
    }

    /// The Message-ID of a local message row, for `send_draft`'s `draft_id` (#742):
    /// read from its .emlx, as `get_email` reports it. Nil when it has none.
    private func localDraftMessageID(_ row: Int) throws -> String? {
        guard let reader = indexReader else {
            throw SendDraftRefusal(description: "the local mail index is not readable (Full Disk Access), so draft_id cannot be looked up; use subject_match, or grant Full Disk Access. Nothing was submitted")
        }
        guard let mailboxURL = try reader.mailboxURL(forMessageId: row),
              let resolved = EmlxParser.resolveEmlxPathDetailed(rowId: row, mailboxURL: mailboxURL) else {
            throw SendDraftRefusal(description: "no local message with id \(row) was found; nothing was submitted")
        }
        let value = try EmlxParser.readMessageID(atPath: resolved.path)
        guard !value.isEmpty else { return nil }
        // The server's envelope reports `<local@domain>`; compare in that form.
        return SwiftMailSession.canonicalMessageID(value) ?? value
    }

    private func withMessageIDs(_ rows: [[String: Any]], for results: [SearchResult]) -> [[String: Any]] {
        let lookup = messageIDLookupFactory?() ?? MessageIDLookup()
        let outcomes = lookup.outcomes(for: results)
        if let line = Self.messageIDUnreadableLine(counts: outcomes.unreadableCounts, total: results.count) {
            Diagnostics.emit(line)
        }
        return Self.applyMessageIDs(rows, outcomes: outcomes.rows)
    }

    /// #177: the triage (`summary`) projection JSON — exactly `id/date/sender/
    /// subject/mailbox/is_draft` (no recipient list, no account fields). `date` carries the
    /// same ISO 8601 value as `full`'s `date_received`.
    static func formatSummaryResultForJSON(_ r: SearchResult) -> [String: Any] {
        [
            "id": String(r.id),
            "is_draft": r.isDraft.map { $0 as Any } ?? NSNull(),
            "date": ISO8601DateFormatter().string(from: r.dateReceived),
            "sender": r.senderAddress.isEmpty ? r.senderName : "\(r.senderName) <\(r.senderAddress)>",
            "subject": r.subject,
            "mailbox": r.mailboxPath,
        ]
    }

    private static func parseDate(_ string: String) -> Date? {
        // Try ISO 8601 with time
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        if let date = isoFormatter.date(from: string) { return date }
        // Try date-only (YYYY-MM-DD) in local timezone
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.timeZone = .current
        return dateFormatter.date(from: string)
    }

    /// #276 verify R4 (Codex R3 blocking 2) — update_draft selector
    /// validation at the HANDLER boundary, presence-first: a key that is
    /// PRESENT with a non-string value is a parameter error, never silently
    /// treated as absent (the MCP inputSchema is a published contract, not a
    /// runtime enforcement — type confusion like `draft_id: 123` +
    /// `subject_match: "X"` must not slip past the mutual-exclusion gate and
    /// run the mutation). Order: type → value → XOR on key presence. Pure
    /// static so it is unit-testable.
    static func validateUpdateDraftSelectors(
        _ arguments: [String: Value]
    ) throws -> (draftId: String?, subjectMatch: String?) {
        // Verify R6 (Codex): account scoping fields get the same
        // presence-first TYPE validation — `account_name: 123` silently
        // becoming nil would EXPAND a mutation's scope to all accounts
        // instead of erroring.
        if arguments["account_name"] != nil, arguments["account_name"]?.stringValue == nil {
            throw MailError.invalidParameter("account_name must be a string")
        }
        if arguments["account_id"] != nil, arguments["account_id"]?.stringValue == nil {
            throw MailError.invalidParameter("account_id must be a string (Mail account UUID)")
        }
        let draftIdProvided = (arguments["draft_id"] != nil)
        let subjectMatchProvided = (arguments["subject_match"] != nil)
        if draftIdProvided, arguments["draft_id"]?.stringValue == nil {
            throw MailError.invalidParameter("draft_id must be a string (numeric message id)")
        }
        if subjectMatchProvided, arguments["subject_match"]?.stringValue == nil {
            throw MailError.invalidParameter("subject_match must be a string (exact subject)")
        }
        let draftId = arguments["draft_id"]?.stringValue
        let subjectMatch = arguments["subject_match"]?.stringValue
        if let sm = subjectMatch, sm.isEmpty {
            throw MailError.invalidParameter(
                "subject_match must be non-empty (exact subject equality); "
                + "to target an empty-subject draft, use draft_id from list_drafts")
        }
        if let did = draftId, !isASCIIDigits(did) {
            throw MailError.invalidParameter(
                "draft_id must be a non-empty ASCII-numeric message id (from list_drafts); got '\(did)'")
        }
        guard draftIdProvided != subjectMatchProvided else {
            throw MailError.invalidParameter(
                "update_draft requires exactly one of draft_id or subject_match (got "
                + (draftIdProvided ? "both" : "neither") + ")")
        }
        return (draftId, subjectMatch)
    }

    /// The `get_email` Tier-1 result object. Extracted (#299) so the header-only
    /// degradation path can reuse the exact same shape the success path emits —
    /// two hand-built copies would drift.
    static func emailResultObject(id: String, content: EmailContent) -> [String: Any] {
        var result: [String: Any] = [
            "id": id,
            "subject": content.subject,
            "sender": content.sender,
            "date": content.date,
            "to": content.toRecipients,
            "cc": content.ccRecipients,
            "message_id": content.messageId
        ]
        if let text = content.textBody { result["text_body"] = text }
        if let html = content.htmlBody { result["html_body"] = html }
        if let source = content.rawSource { result["source"] = String(data: source, encoding: .utf8) ?? "" }
        return result
    }

    /// Actionable hint when a message cannot be addressed for the AppleScript
    /// fallback (#299). The causes are genuinely different and need different
    /// fixes, so a single generic sentence would misdirect: the index may be
    /// unavailable entirely (a Full Disk Access problem), the rowId may not be
    /// in it, or the entry may exist but not yield a usable account+mailbox
    /// (a non-UUID authority, an ambiguous `%2F` name, a local On-My-Mac
    /// mailbox with no account). Pure so each branch is unit-testable.
    static func unaddressableMessageHint(id: String, indexAvailable: Bool, rowIdIndexed: Bool) -> String {
        if !indexAvailable {
            return "Cannot address message \(id): the Envelope Index is unavailable, so "
                + "`mailbox` and `account_name` cannot be resolved automatically. Supply them "
                + "explicitly, or grant Full Disk Access (see check_fda) to enable id-only "
                + "addressing (#299)."
        }
        if !rowIdIndexed {
            return "Cannot address message \(id): that id is not in the Envelope Index "
                + "(is it a rowId from this Mail store, not a Message-ID?). Supply `mailbox` "
                + "plus `account_name` (or `account_id`) to address it explicitly (#299)."
        }
        return "Cannot address message \(id): its Envelope Index entry does not yield a usable "
            + "account + mailbox pair (a local On-My-Mac mailbox has no account, and a mailbox "
            + "name containing a literal '/' is ambiguous once decoded). Supply `mailbox` plus "
            + "`account_name` (or `account_id`) explicitly (#299)."
    }

    /// #274 — true when the parsed content came from a `.partial.emlx` AND the
    /// body the caller asked for is absent: "not downloaded", not "empty
    /// message". Pure so the routing contract is unit-testable.
    ///
    /// - `text`: the text body is nil/empty.
    /// - `source`: a partial file's source is header-only by definition —
    ///   always incomplete for a caller who asked for the full RFC 822.
    /// - `html` (default): neither an html nor a text body was parsed.
    static func partialBodyNotDownloaded(content: EmailContent, format: String) -> Bool {
        guard content.fromPartialEmlx else { return false }
        switch format {
        case "text":
            return (content.textBody ?? "").isEmpty
        case "source":
            return true
        default:
            return (content.htmlBody ?? "").isEmpty && (content.textBody ?? "").isEmpty
        }
    }

    /// #274 verify R1 (Codex) — format-aware "is the body STILL absent" check
    /// for the AppleScript fallback result of the partial-`.emlx` route. A
    /// bare `isEmpty` is only right for the body-only formats: a header-only
    /// SOURCE is non-empty yet body-less, so the annotation would be silently
    /// skipped — the exact header-only case #274 exists to surface (and the
    /// fast path itself already judges a non-empty partial source incomplete).
    ///
    /// - `text` / `html`: the `content` string IS the body — empty ⇒ missing.
    /// - `source`: complete only when an RFC 822 header/body separator exists
    ///   AND carries non-whitespace body bytes after it.
    static func fallbackBodyStillMissing(_ content: String, format: String) -> Bool {
        switch format {
        case "source":
            // Pick the EARLIEST separator, not CRLF-preferred (verify R2,
            // Codex): a mixed-newline source (LF top headers + a trailing
            // CRLF-CRLF later in the body) would otherwise match the LATE
            // CRLF pair, see nothing after it, and wrongly annotate a
            // message that HAS a body.
            let separators = [
                content.range(of: "\r\n\r\n"),
                content.range(of: "\n\n"),
            ].compactMap { $0 }
            guard let sep = separators.min(by: { $0.lowerBound < $1.lowerBound }) else {
                return true
            }
            return content[sep.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return content.isEmpty
        }
    }

    /// Wrap a result array in the truncation envelope (#204) so callers can
    /// detect when more rows matched than were returned instead of silently
    /// losing them. `truncated` is definitive on the SQLite fast path (limit+1
    /// fetch) and best-effort (`returned == limit`) on the AppleScript fallback.
    static func resultEnvelope(results: [[String: Any]], limit: Int, truncated: Bool) -> [String: Any] {
        [
            "results": results,
            "returned": results.count,
            "limit": limit,
            "truncated": truncated,
        ]
    }

    /// Validate + normalize the #208 `search_emails` `projection` / `dedup` params.
    /// Pure (no I/O) so the spec's normative "reject invalid combinations" contract
    /// (unknown enum value, or `dedup: logical` with `projection: full`) is
    /// unit-testable. Returns the validated projection + a `dedup` bool.
    static func validateSearchProjection(projection: String, dedup dedupStr: String) throws -> (projection: String, dedup: Bool) {
        // #177: `summary` joins ids/count/full. Like ids/count it requires the
        // SQLite index and supports `dedup: logical` (it performs no recipient
        // subquery, so the full-row-dedup ambiguity that bars `full` doesn't apply).
        guard ["full", "ids", "summary", "count"].contains(projection) else {
            throw MailError.invalidParameter("projection must be 'full', 'ids', 'summary', or 'count'")
        }
        guard ["none", "logical"].contains(dedupStr) else {
            throw MailError.invalidParameter("dedup must be 'none' or 'logical'")
        }
        let dedup = dedupStr == "logical"
        if dedup && projection == "full" {
            throw MailError.invalidParameter("dedup 'logical' is only supported with projection 'ids', 'summary', or 'count' (full-row dedup is not implemented)")
        }
        return (projection, dedup)
    }

    /// `resolveAccountIdForTool` over this server's account lookup (#633). A server
    /// built with `accountMapping` answers from it, so a handler test reads only what
    /// it supplied. Without one this is the plain call: AccountsMap.plist, read each time.
    private func resolveAccountId(accountId: String?, accountName: String, tool: String) throws -> String? {
        guard let accountMapping else {
            return try resolveAccountIdForTool(accountId: accountId, accountName: accountName, tool: tool)
        }
        return try resolveAccountIdForTool(accountId: accountId, accountName: accountName, tool: tool,
                                           uuidsForEmail: { AccountMapper.uuids(forEmail: $0, in: accountMapping) })
    }

    /// The direct-write path `create_draft` uses (#654). Without `accountMapping` this is the
    /// plain path: on each call the account gate reads AccountsMap.plist, and the signature gate
    /// reads it too unless iCloud-synced signatures exist (then the list is unknown). With one, the account gate
    /// answers from the mapping alone, and the signature gate reads the list as unreadable (the
    /// mapping holds none), so `mail_default` takes the GUI path. Internal for the tests.
    func directDraftPath() -> DirectDraftPath {
        var path = DirectDraftPath(controller: mailController, reader: indexReader)
        guard let accountMapping else { return path }
        path.accountUUIDs = { AccountMapper.uuids(forEmail: $0, in: accountMapping) }
        path.accountSignatureIDs = { _ in nil }
        return path
    }

    /// The one answer a caller gets for an export path the policy refuses (#625,
    /// as #576 did for `save_attachment`). The reason, which can hold the resolved
    /// path, goes to stderr only: resolution runs before the check, so echoing it
    /// would tell a caller with no more than MCP tools where a symlink points or
    /// whether a protected folder exists. The kinds of refusal read the same for
    /// the same reason.
    private static func exportPolicyRejection(parameter: String, reason: Error) -> MailError {
        Diagnostics.emit("markdown export: \(parameter) refused: \(reason)\n")
        return .invalidParameter("\(parameter) rejected by write-safety check: outside the permitted export policy. "
            + "Use a path within CHE_MAIL_EXPORT_ALLOWED_ROOTS (default: home excluding sensitive paths).")
    }

    /// #177: parse a `skip_message_ids_path` file body into the dedup Message-ID
    /// set. Pure (no I/O) so the CRLF/line-ending handling is unit-testable.
    /// Splits on LF, CR and CRLF only (a CRLF file is a single `\r\n` grapheme, so
    /// a bare `split("\n")` mis-parses the whole file as one entry, and the split
    /// here is scalar based). Not on `.newlines`: U+000B, U+000C, U+0085, U+2028
    /// and U+2029 can sit inside a stored Message-ID since #555, and an entry must
    /// stay equal to it (#613). Trims the set `RFC822Parser` trims, and ignores
    /// blank lines and `#` comments. Matching is exact on the trimmed full
    /// Message-ID string.
    static func parseSkipMessageIds(_ contents: String) -> Set<String> {
        var set: Set<String> = []
        for line in contents.components(separatedBy: CharacterSet(charactersIn: "\r\n")) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            set.insert(trimmed)
        }
        return set
    }

    private func formatJSON(_ value: Any) -> String {
        do {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
            return String(data: data, encoding: .utf8) ?? "[]"
        } catch {
            return String(describing: value)
        }
    }
}

// MARK: - Value Extensions

extension Value {
    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var intValue: Int? {
        if case .int(let i) = self { return i }
        if case .string(let s) = self { return Int(s) }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        if case .string(let s) = self { return s == "true" }
        return nil
    }

    var arrayValue: [Value]? {
        if case .array(let arr) = self { return arr }
        return nil
    }

    var objectValue: [String: Value]? {
        if case .object(let obj) = self { return obj }
        return nil
    }
}

/// #304 — `plain` is the only format a composing tool acts on.
///
/// `markdown` / `html` are still PARSED so they can be refused by name: the
/// message says what was removed and what to do instead, which a generic
/// "unknown value" error cannot. The wording comes from `ComposeRefusal` so the
/// boundary and the pre-flight check can never drift apart. Any other value is
/// an ordinary validation error naming the one permitted value.
func parseBodyFormat(_ raw: String?) throws -> BodyFormat {
    guard let format = BodyFormat(rawValueOrNil: raw) else {
        throw MailError.invalidParameter(
            "format must be \"plain\" — the only supported body format (got: \(raw ?? "nil"))")
    }
    guard format == .plain else {
        throw MailError.invalidParameter(ComposeRefusal.richTextFormat(format).message)
    }
    return format
}

/// Unlike the legacy optional Bool helper, an explicit null is not an opt-out.
func parseSkipDraftsOption(_ value: Value?) throws -> Bool {
    try parseOptionalBoolean(value, name: "opts.skip_drafts")
}

func parseExportFilenameStyle(_ value: Value?) throws -> ExportFilenameStyle {
    guard let value else { return .default }
    if case .string(let raw) = value, let style = ExportFilenameStyle(rawValue: raw) {
        return style
    }
    throw MailError.invalidParameter("opts.filename_style must be default or archive-mail")
}

func parseRefreshIdentityOption(_ value: Value?) throws -> Bool {
    try parseOptionalBoolean(value, name: "opts.refresh_identity")
}

private func parseOptionalBoolean(_ value: Value?, name: String) throws -> Bool {
    guard let value else { return false }
    if case .bool(let flag) = value { return flag }
    throw MailError.invalidParameter("\(name) must be a boolean (true/false)")
}

/// Issue #35: type-strict bool extraction. Returns the bool when key is present
/// and is a real boolean; returns `defaultValue` when key is missing or null;
/// **throws** `MailError.invalidParameter` when key is present but wrong type
/// (e.g. caller sent string `"true"` instead of bool `true`).
///
/// The previous pattern `arguments[key]?.boolValue ?? false` silently coerced
/// non-bool inputs to default, which for `save_as_draft` meant the user wanted
/// "save for review" but got "send now" — irreversible.
func requireBool(_ arguments: [String: Value], key: String, default defaultValue: Bool) throws -> Bool {
    guard let value = arguments[key] else { return defaultValue }
    if case .null = value { return defaultValue }
    // Strict type check: .boolValue on Value coerces some non-bool inputs
    // (per #35 anti-pattern). Use case-pattern matching to require an actual
    // Bool literal in the JSON.
    if case .bool(let bool) = value {
        return bool
    }
    throw MailError.invalidParameter("'\(key)' must be a boolean (true/false), got: \(typeName(of: value))")
}

/// #674: type-strict optional string. Returns nil only when the key is
/// missing; **throws** when it is present with any value that is not a string.
/// `arguments[key]?.stringValue` returns nil for both cases, which turned "a
/// body of the wrong type" into "no body".
///
/// An explicit null is refused too, unlike `requireBool` and
/// `optionalStringArray`, which read null as the default: here "no value"
/// selects a different action (a forward that is sent without a note), so the
/// only way to ask for it is to leave the key out (maintainer's decision on
/// #674).
func optionalString(_ arguments: [String: Value], key: String) throws -> String? {
    guard let value = arguments[key] else { return nil }
    guard case .string(let string) = value else {
        throw MailError.invalidParameter("'\(key)' must be a string, got: \(typeName(of: value))")
    }
    return string
}

/// Issue #35: type-strict optional string-array extraction. Returns nil when
/// key is missing or null; **throws** when key is present but not an array of
/// strings. The previous pattern `arguments[key]?.arrayValue?.compactMap` would
/// silently drop entries that weren't strings (e.g. caller sent a string
/// instead of an array → silent nil → recipient missing CC).
func optionalStringArray(_ arguments: [String: Value], key: String) throws -> [String]? {
    guard let value = arguments[key] else { return nil }
    if case .null = value { return nil }
    // Strict type check via case-pattern (Value's accessors are lenient).
    guard case .array(let array) = value else {
        throw MailError.invalidParameter("'\(key)' must be an array of strings, got: \(typeName(of: value))")
    }
    var result: [String] = []
    for (idx, element) in array.enumerated() {
        guard case .string(let str) = element else {
            throw MailError.invalidParameter("'\(key)[\(idx)]' must be a string, got: \(typeName(of: element))")
        }
        result.append(str)
    }
    return result
}

/// Helper for diagnostic error messages: human-readable type name for a Value.
func typeName(of value: Value) -> String {
    switch value {
    case .null: return "null"
    case .bool: return "boolean"
    case .int: return "integer"
    case .double: return "number"
    case .string: return "string"
    case .array: return "array"
    case .object: return "object"
    }
}

/// Issue #50: validate that `arguments["id"]` is present, a string, and parses as Int.
/// Returns the validated id as `String` to preserve the existing JSON Schema (`id: string`).
/// Throws `MailError.invalidParameter` for missing, non-string, or non-numeric input.
///
/// Without this validation, a malicious / hallucinated MCP caller could pass
/// `id = "123 whose subject is \"x\" or true ..."` which AppleScript interpolates
/// into `whose id is 123 whose subject is "x" or true ...` — `or true` short-circuits
/// the predicate and returns the wrong message. See #50 diagnosis.
func requireMessageId(_ arguments: [String: Value]) throws -> String {
    guard let raw = arguments["id"]?.stringValue else {
        throw MailError.invalidParameter("id is required and must be a numeric message id")
    }
    guard !raw.isEmpty else {
        throw MailError.invalidParameter("id must be a non-empty numeric message id (got empty string)")
    }
    guard Int(raw) != nil else {
        throw MailError.invalidParameter("id must be a numeric message id (got: '\(raw)')")
    }
    return raw
}

/// Decode the optional `account_id` argument shared by every account-referencing
/// tool. When the key is present but the value is neither a string nor JSON
/// `null` (e.g. a lenient client serialized a UUID-shaped value as an int), emit
/// an actionable stderr warning and fall back to `nil` — without the warning the
/// handler would silently degrade to the `account_name` (display_name) path and
/// re-surface the #101 collision the caller was trying to escape (#111).
///
/// Absent key and explicit JSON `null` both return `nil` with no warning — both
/// legitimately mean "no account_id supplied".
func decodeAccountId(_ arguments: [String: Value], tool: String) -> String? {
    guard let raw = arguments["account_id"] else { return nil }
    if let value = raw.stringValue { return value }
    if raw.isNull { return nil }
    let warning = "WARN: \(tool) received non-string account_id "
        + "(got: \(typeName(of: raw))); ignoring — falling back to the account_name "
        + "(display_name) path, which may surface the #101 collision behavior.\n"
    Diagnostics.emit(warning)
    return nil
}

/// Why a read-tool SQLite + .emlx fast path fell through to the AppleScript
/// fallback. Used by `fastPathFallthroughLog` (#100).
enum FastPathFallthrough {
    /// `EnvelopeIndexReader.mailboxURL(forMessageId:)` returned `nil` — the
    /// rowId is absent from the Envelope Index, or the account has no local
    /// `.emlx` store (legitimate for EWS/Exchange, see #9). Not an error.
    case rowIdNotIndexed
    /// The Envelope Index lookup or the `.emlx` parse threw; carries the
    /// thrown error's `localizedDescription`.
    case error(String)
    /// #274 — the store only holds a `.partial.emlx` and the requested body
    /// is absent: Mail has not downloaded the message body yet. Not an
    /// error — the AppleScript fallback's `content`/`source` read doubles
    /// as the fetch nudge the direct file read cannot perform.
    case partialBodyNotDownloaded
}

/// Build the stderr diagnostic line for a read-tool SQLite fast-path
/// fall-through, so the drop to AppleScript is never silent
/// (`r-must-direct-db.md` "logged fallback" rule, #100 — completes the #69
/// observability work for the previously-unlogged `nil`-return branch).
///
/// Pure (returns the string; the side-effecting write lives in
/// `logFastPathFallthrough`) so the message contract is unit-testable.
///
/// - The `.error` case is byte-identical to the pre-#100 inline `catch`-branch
///   messages — `tool="get_email"` / `perItem=false` and
///   `tool="get_emails_batch"` / `perItem=true` reproduce them exactly.
/// - The `.rowIdNotIndexed` case is deliberately worded as a neutral "miss",
///   NOT a "failure": it fires legitimately for every EWS/Exchange account on
///   every call, and must not read as an error in those setups (#9).
func fastPathFallthroughLog(tool: String, rowId: Int, reason: FastPathFallthrough,
                            perItem: Bool = false) -> String {
    let suffix = perItem ? " for this item" : ""
    switch reason {
    case .rowIdNotIndexed:
        return "SQLite \(tool) fast path miss for rowId=\(rowId): "
            + "rowId not resolvable via Envelope Index (absent, or no local "
            + ".emlx — e.g. EWS/Exchange); falling through to AppleScript\(suffix)\n"
    case .error(let detail):
        return "SQLite \(tool) fast path failed for rowId=\(rowId): "
            + "\(detail); falling through to AppleScript\(suffix)\n"
    case .partialBodyNotDownloaded:
        return "SQLite \(tool) fast path hit a partial .emlx for rowId=\(rowId): "
            + "body not downloaded yet (#274); falling through to AppleScript "
            + "to nudge Mail to fetch it\(suffix)\n"
    }
}

/// Write a `fastPathFallthroughLog` line to stderr. Thin side-effecting wrapper
/// — call this at the fast-path fall-through sites (#100).
func logFastPathFallthrough(tool: String, rowId: Int, reason: FastPathFallthrough,
                            perItem: Bool = false) {
    let line = fastPathFallthroughLog(tool: tool, rowId: rowId, reason: reason, perItem: perItem)
    Diagnostics.emit(line)
}

/// Re-word a `save_attachment` Tier-2 AppleScript failure into an actionable
/// error, when (and only when) the AppleScript error code is `-10000`
/// (`errAEEventFailed` — Mail.app's `save attachment` handler raised an
/// internal exception). The raw message ("Mail got an error: AppleEvent
/// handler failed") gives the caller nothing to act on (#103).
///
/// - Parameter localCopyConfirmedMissing: `true` when the Tier-1 SQLite +
///   `.emlx` fast path already threw `MailSQLiteError.attachmentNotFound` for
///   this call — i.e. the MCP itself *proved*, from local `.emlx` state, that
///   the attachment binary is absent locally (no inline copy, no externalised
///   copy). When `true` the message states the cause definitively; when
///   `false` it is hedged ("usually means"), since `-10000` is a generic
///   AppleEvent error and the cause was not independently confirmed.
/// - Returns: an actionable, recovery-oriented message for code `-10000`;
///   `nil` for any other code — the caller then rethrows the original error
///   unchanged. Pure (no I/O) so the message contract is unit-testable.
func saveAttachmentAppleEventHint(code: Int, accountName: String, rawMessage: String,
                                  localCopyConfirmedMissing: Bool) -> String? {
    switch code {
    case -10000:
        let cause: String
        if localCopyConfirmedMissing {
            cause = "The SQLite + .emlx fast path already confirmed the attachment's "
                + "binary is absent from the local Mail store (no inline copy in the "
                + ".emlx, no externalised copy in the Attachments cache), so Mail.app "
                + "had to re-fetch it from the IMAP server — and that fetch failed."
        } else {
            cause = "For save_attachment this usually means the attachment's binary is "
                + "not in the local Mail cache and Mail.app could not re-fetch it from "
                + "the IMAP server."
        }
        return """
        save_attachment failed: Mail.app's save-attachment handler raised an error \
        (-10000, AppleEvent handler failed — "\(rawMessage)"). \(cause) Recovery options:
        (1) Re-fetch the message: call the synchronize_account MCP tool for \
        "\(accountName)" (or in Mail.app: Mailbox menu → Take All Accounts Online, then \
        Synchronize "\(accountName)"), then retry save_attachment.
        (2) In Mail.app: select the affected mailbox, then Mailbox menu → Rebuild.
        (3) Manual fallback: open the message in Mail.app and use the attachment's \
        "Save Attachment…" / drag-out, which forces Mail.app to fetch the binary.
        If the local copy IS present, check free space in the server's temporary \
        directory, where Mail saves into a private stage first (#402).
        """
    case -1719, -1728:
        // #173 + verify PR #187 findings 1/3/4: BOTH codes are overloaded —
        // -1719 fires for any zero-match `first … whose` filter (a stale
        // message rowId is the most common producer), and -1728 fires for any
        // failed NAMED access (a missing nested chain segment post-#174, a
        // stale account UUID, or the account-description namespace mismatch).
        // A single asserted cause per code misdirects recovery, so the hint
        // discriminates on the failing object class named in the raw
        // AppleScript message instead. Precedence message → mailbox → account
        // matches AppleScript's innermost-failure reporting: "Can't get
        // message 1 of mailbox …" names the message as the failing object
        // even though the text also mentions mailbox/account. The class names
        // inside the error text stay English even under a localized macOS
        // (they quote the AppleScript expression); an unrecognized message
        // falls through to a hedged combined hint.
        let lower = rawMessage.lowercased()
        let focus: String
        if lower.contains("message") {
            focus = """
            The failing reference is the MESSAGE lookup — the mailbox and account \
            resolved, but no message with the given id exists there. The id from \
            search_emails may be stale (message deleted, moved, or re-indexed since \
            the search). Re-run search_emails and retry with the fresh id and its \
            accompanying mailbox/account fields.
            """
        } else if lower.contains("mailbox") {
            focus = """
            The failing reference is the MAILBOX lookup. Nested Gmail paths like \
            [Gmail]/全部郵件 ARE supported (#174) — use the mailbox value verbatim \
            from search_emails / list_emails output (it reflects the on-disk \
            hierarchy), make sure it is paired with the SAME message's account, and \
            compare against the account's real names via list_mailboxes.
            """
        } else if lower.contains("account") {
            focus = """
            The failing reference is the ACCOUNT selector. Either account_name does \
            not match Mail's AppleScript account name (the account description shown \
            in Mail settings, e.g. "Google" — often NOT the email address that \
            SQLite-path tools like search_emails report), or the account UUID is \
            stale (account removed/re-added in Mail). Check list_accounts.
            """
        } else {
            focus = """
            One of the account / mailbox / message / attachment references could not \
            be resolved — the raw message above names the failing object. Check each \
            against list_accounts / list_mailboxes / a fresh search_emails run.
            """
        }
        return """
        save_attachment failed: Mail.app could not resolve a reference \
        (\(code) — "\(rawMessage)"). \(focus) \
        Passing account_id (the UUID from search_emails results or the id field in \
        list_accounts) rules out account-name namespace mismatches.
        """
    default:
        return nil
    }
}

/// Normalize `save_attachment`'s account parameters before the Tier 2
/// AppleScript fallback across all AppleScript-routed tools (#173 →
/// generalized in #176).
///
/// SQLite-path tools (`search_emails` / `list_attachments` / …) emit the
/// AccountsMap **email** as `account_name`, but Mail's AppleScript
/// `account "<name>"` selector matches the account DESCRIPTION — feeding the
/// email back fails with -1728. When the caller did not supply `account_id`
/// and the `accountName` looks like an email, resolve it to a UUID via
/// `AccountMapper.uuids(forEmail:)`:
///
/// - non-empty `accountId` → return it unchanged (byte-identical to pre-#176;
///   protects the #104 sweep's exact-string contract)
/// - `accountName` without `@` → return nil (legacy display_name path, unchanged)
/// - exactly one match → return that UUID (upgrade to the `account id` path),
///   logged to stderr per the logged-decision discipline (verify PR #187 #13)
/// - multiple matches → throw an actionable error listing every candidate —
///   the same address can front different accounts (iCloud catch-all vs Google
///   in #173's report); auto-picking would silently target the wrong one
///
/// #176: lifted out of the save_attachment-only layer into a shared helper
/// threaded by every AppleScript-routed handler that takes an `account_name`.
/// The pure ref-builders (`resolveAccountRef`/`resolveMailboxRef`/`resolveMsgRef`)
/// stay untouched — normalization happens at the handler layer.
///
/// - Parameters:
///   - tool: tool name for the stderr upgrade log (default "" → "save_attachment").
///   - uuidsForEmail: Injectable lookup for tests; defaults to `AccountMapper.uuids(forEmail:)`.
func resolveAccountIdForTool(
    accountId: String?,
    accountName: String,
    tool: String = "",
    uuidsForEmail: (String) -> [String] = { AccountMapper.uuids(forEmail: $0) }
) throws -> String? {
    if let aid = accountId, !aid.isEmpty { return aid }
    guard accountName.contains("@") else { return nil }
    let matches = uuidsForEmail(accountName)
    switch matches.count {
    case 0:
        return nil
    case 1:
        // Logged-decision discipline: the silent email→UUID upgrade changes
        // which selector the AppleScript path uses — make it observable for
        // every threaded tool (centralized here, #176).
        let label = tool.isEmpty ? "save_attachment" : tool
        let message = "\(label): account_name \"\(accountName)\" auto-upgraded to "
            + "(account id \"\(matches[0])\") via AccountsMap reverse lookup (#176)\n"
        Diagnostics.emit(message)
        return matches[0]
    default:
        // Name the tool (verify PR #190 finding) so the error is distinguishable
        // across the 14 callers, not identical text regardless of which fired.
        let label = tool.isEmpty ? "save_attachment" : tool
        throw MailError.invalidParameter(
            "\(label): account_name \"\(accountName)\" matches multiple Mail accounts: "
            + matches.joined(separator: ", ")
            + ". Pass account_id explicitly to select one — use list_accounts "
            + "to see which UUID belongs to which account."
        )
    }
}

/// #477 — `create_draft` without `transport`: Markdown and HTML are accepted only when the
/// experimental direct write is enabled, which alone writes them; otherwise, and for any
/// other value, the same answer as `parseBodyFormatArgument`.
func parseCreateDraftBodyFormat(_ raw: Value?, directEnabled: Bool) throws -> BodyFormat {
    guard directEnabled, let raw, raw != .null else { return try parseBodyFormatArgument(raw) }
    // The empty string is plain, as on every Mail-backed path.
    guard let text = raw.stringValue, let format = BodyFormat(rawValueOrNil: text) else {
        throw MailError.invalidParameter(
            "format must be \"plain\", \"markdown\" or \"html\" when the experimental direct write is enabled "
                + "(got: \(raw.stringValue ?? "a value that is not a string"))")
    }
    return format
}

func parseBodyFormatArgument(_ raw: Value?) throws -> BodyFormat {
    guard let raw = raw else { return .plain }
    if case .null = raw { return .plain }
    guard let str = raw.stringValue else {
        throw MailError.invalidParameter("format must be a string (\"plain\")")
    }
    return try parseBodyFormat(str)
}

/// Cross-validate SQLite attachment metadata against actual .emlx contents.
/// Shared between `list_attachments` (single-message) and `list_attachments_batch`
/// handlers — both must apply identical filtering semantics to keep the response
/// shape consistent. Extracted from inline closures so test code can drive the
/// filter directly without spinning up the full MCP server (issue #28).
///
/// Filter rule: keep only SQLite entries whose `name` field appears in the
/// `realNames` set parsed from the .emlx body. Entries without a `name` field
/// (or non-String name) are dropped — this matches the original closure's
/// `guard let name = entry["name"] as? String else { return false }`.
///
/// Issue #24 background: SQLite caches attachment metadata even after Mail.app
/// strips the binary on Sent / IMAP lazy-load, leaving stale entries that
/// `save_attachment` then fails to extract. This filter returns only entries
/// the parser confirms are actually present.
func crossValidateAttachments(
    sqliteAttachments: [[String: Any]],
    realNames: Set<String>,
    savability: [String: Bool] = [:],
    unsavableReasons: [String: String] = [:]
) -> [[String: Any]] {
    /// Stamp the savability contract onto one entry (#105 / #238). Absent from
    /// `savability` → the field is OMITTED, meaning "unknown"; callers must not
    /// read an absent `savable` as `false`.
    func stamped(_ entry: [String: Any], _ name: String) -> [String: Any] {
        var out = entry
        if let savable = savability[name] {
            out["savable"] = savable
            // #238: when not savable, say WHY — "not_downloaded" (open the
            // message in Mail to fetch it) vs "not_extractable".
            if !savable, let reason = unsavableReasons[name] {
                out["savable_reason"] = reason
            }
        }
        return out
    }

    // SQLite rows that the .emlx confirms. A row the .emlx does not contain is
    // stale cache, not an attachment — Mail keeps rows after stripping the
    // binary on Sent / IMAP lazy-load (#24), and reporting those made
    // save_attachment fail on names this tool had just advertised.
    var results: [[String: Any]] = []
    var seen = Set<String>()
    for entry in sqliteAttachments {
        guard let name = entry["name"] as? String, realNames.contains(name) else { continue }
        guard seen.insert(name).inserted else { continue }
        results.append(stamped(entry, name))
    }

    // #365 — and everything the .emlx has that SQLite never indexed.
    //
    // The set used to be seeded ONLY from SQLite, with the .emlx as a filter, so
    // the result was `SQLite ∩ emlx`. Apple Mail writes no `attachments` rows
    // for messages it composed and sent itself, so for outgoing mail the left
    // side is empty and the intersection is empty regardless of what is on
    // disk — measured: 3 of 4 messages in one archive run, hiding 5 attachments
    // (~427 KB), silently. `save_attachment` succeeded on the very same tuple,
    // because retrieval parses the `.emlx` and never consults SQLite:
    // enumeration was SQLite-gated, retrieval was not.
    //
    // These entries deliberately carry NO `attachment_id`: there is no SQLite
    // row to take one from, and inventing one would send save_attachment's
    // name-free part-dir probe (#183) after a directory that does not exist.
    // Sorted because `Set` iteration order is not stable across runs.
    for name in realNames.subtracting(seen).sorted() {
        results.append(stamped(["name": name], name))
    }
    return results
}

/// #233 — single-line stderr deprecation warning emitted when the batch-export
/// tool is invoked under its deprecated pre-rename name. Pure (testable);
/// exactly one trailing newline so it stays a single stderr line.
func exportAliasDeprecationWarning() -> String {
    return "export_emails_markdown is DEPRECATED (renamed in #233) — call "
        + "batch_export_emails_markdown instead; the old name will not be removed before v3.0\n"
}
