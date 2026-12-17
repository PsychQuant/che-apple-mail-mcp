import Foundation

/// One decision per server. A request can ask for a more complete read,
/// but cannot authorize application access the host disabled.
enum MailAccessPolicy: String, Sendable {
    case auto, never

    static let key = "CHE_MAIL_APP_ACCESS"

    struct InvalidSetting: LocalizedError {
        var errorDescription: String? { "\(MailAccessPolicy.key) must be either auto or never." }
    }

    static func configured() throws -> Self {
        guard let raw = getenv(key) else { return .auto }
        guard let value = String(validatingCString: raw), let policy = Self(rawValue: value) else {
            throw InvalidSetting()
        }
        return policy
    }

    func checkTool(_ name: String, registered: @autoclosure () -> Bool) throws {
        guard self == .never else { return }
        switch MailToolRoute.byName[name] {
        case .independent, .localFirst, .direct:
            return
        case nil where !registered():
            throw MailError.invalidParameter("Unknown tool: \(name)")
        case .requiresMail, .mailOrIMAP, nil:
            // A newly registered tool must opt in to running without Mail.
            throw Self.disabled(name)
        }
    }

    static func disabled(_ name: String) -> MailError {
        .operationFailed("MAIL_APP_DISABLED: \(name) requires application access. \(key)=never prevents that operation.")
    }

    static func unavailable(_ name: String, _ reason: String) -> MailError {
        .operationFailed("LOCAL_DATA_UNAVAILABLE: \(name): \(reason) No Mail fallback was attempted (\(key)=never).")
    }
}

/// ToolAccess describes the effects of a call. This table describes its
/// dependency on Mail, which is independent of whether the call is read-only.
enum MailToolRoute: CaseIterable {
    case independent, localFirst, direct, mailOrIMAP, requiresMail

    var names: [String] {
        switch self {
        case .independent:
            return ["check_accessibility", "check_automation", "check_fda", "check_compose_length",
                    "get_mail_log_events", "get_email_classification_policy", "configure_email_classification",
                    "extract_address", "extract_name_from_address"]
        case .localFirst:
            return ["list_accounts", "get_account_info", "list_mailboxes", "list_emails", "get_unread_count",
                    "list_vip_senders", "search_emails", "get_email", "get_email_headers", "get_email_source",
                    "get_email_metadata", "list_attachments", "save_attachment", "get_emails_batch",
                    "list_attachments_batch", "batch_export_emails_markdown", "export_emails_markdown",
                    "list_rules", "get_rule_details", "list_signatures", "get_signature", "list_smtp_servers",
                    "get_mail_app_info", "list_drafts", "get_special_mailboxes",
                    "list_smart_mailboxes", "list_smart_mailbox_messages"]
        case .direct:
            return [AppendDraftTool.name, SendDraftTool.name]
        case .mailOrIMAP:
            return ["mark_read", "flag_email", "copy_email", "move_email", "delete_email", "create_draft"]
        case .requiresMail:
            return ["classify_emails", "apply_email_classification", "set_flag_color",
                    "set_background_color", "mark_as_junk", "create_mailbox", "delete_mailbox", "import_mailbox",
                    "create_rule", "delete_rule", "enable_rule", "check_for_new_mail", "synchronize_account",
                    "open_mailto", "compose_email", "update_draft", "reply_email",
                    "forward_email", "redirect_email",
                    // #763: both drive Mail's own editor; there is no other way to write a smart mailbox.
                    "create_smart_mailbox", "update_smart_mailbox"]
        }
    }

    static let byName = Dictionary(uniqueKeysWithValues: allCases.flatMap { route in
        route.names.map { ($0, route) }
    })
}
