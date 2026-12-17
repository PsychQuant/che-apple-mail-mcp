import Foundation
import MailSQLite

/// add-smart-mailboxes (#763): what `SmartMailboxScriptBuilder.editorScript` reports.
///
/// The script returns one JSON object with exactly nine keys. Anything else is malformed
/// output, and malformed output means the outcome is unknown: the script may have pressed
/// the editor's default button before its output went wrong.
struct SmartMailboxEditorScriptResult: Equatable {
    var failed: Bool
    var message: String
    var errorNumber: Int
    var stage: String
    var confirmed: Bool
    var panelLeftOpen: Bool
    var selectionRestored: Bool
    var uiRestored: Bool
    /// Statements the script did again because a reference into the editor did not resolve.
    var panelRetries: Int = 0

    /// The stage during which the script presses the editor's default button. A failure in
    /// this stage can precede the press or follow it, so it is not reported as "nothing was
    /// changed" and not as "the button was pressed" either.
    static let confirmStage = "confirm"

    static let unknownOutcome = "Whether the smart mailbox was created or changed is unknown: check list_smart_mailboxes. "
        + "If Mail's smart mailbox editor is still open, cancel it in Mail. Not retrying."

    static func malformed(_ why: String) -> MailError {
        .operationFailed("The smart mailbox editor script returned malformed output (\(why)). " + unknownOutcome)
    }

    private static let keys: Set<String> = [
        "version", "status", "message", "error_number", "stage", "confirmed", "panel_left_open",
        "selection_restored", "ui_restored", "panel_retries",
    ]

    private static func isBool(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func isInteger(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, !isBool(number) else { return false }
        return number.doubleValue == number.doubleValue.rounded() && abs(number.doubleValue) < 1e15
    }

    /// Strict: exactly the ten keys, each of its type, version 1, a known status. A status
    /// of "ok" without `confirmed` is malformed too: the script only ends "ok" after the
    /// editor closed on its default button.
    static func parse(_ raw: String) throws -> SmartMailboxEditorScriptResult {
        guard let object = decodeUniqueMemberJSON(Data(raw.utf8)) as? [String: Any] else {
            throw malformed("not a JSON object")
        }
        guard Set(object.keys) == keys else { throw malformed("unexpected keys") }
        guard isInteger(object["version"]), (object["version"] as? Int) == 1,
              let status = object["status"] as? String,
              let message = object["message"] as? String,
              isInteger(object["error_number"]), let number = object["error_number"] as? Int,
              let stage = object["stage"] as? String,
              isBool(object["confirmed"]), let confirmed = object["confirmed"] as? Bool,
              isBool(object["panel_left_open"]), let panelLeftOpen = object["panel_left_open"] as? Bool,
              isBool(object["selection_restored"]), let selectionRestored = object["selection_restored"] as? Bool,
              isBool(object["ui_restored"]), let uiRestored = object["ui_restored"] as? Bool,
              isInteger(object["panel_retries"]), let panelRetries = object["panel_retries"] as? Int, panelRetries >= 0 else {
            throw malformed("a value has the wrong type")
        }
        let failed: Bool
        switch status {
        case "ok": failed = false
        case "error": failed = true
        default: throw malformed("unknown status \(status)")
        }
        guard failed || confirmed else { throw malformed("status ok without a confirmed editor") }
        return SmartMailboxEditorScriptResult(failed: failed, message: message, errorNumber: number, stage: stage,
                                              confirmed: confirmed, panelLeftOpen: panelLeftOpen,
                                              selectionRestored: selectionRestored, uiRestored: uiRestored,
                                              panelRetries: panelRetries)
    }

    /// System Events' assistive-access denial. (-1719 is AppleScript's generic invalid
    /// index, raised for any missing element, so it is not one.)
    static let accessibilityErrorNumbers: Set<Int> = [-25211]

    /// What the script left behind, as plain statements after the script's own message.
    var aftermath: String {
        var parts = ["(stage: \(stage))."]
        if panelLeftOpen {
            parts.append("Mail's smart mailbox editor is still open; cancel it in Mail.")
        }
        if stage == Self.confirmStage {
            parts.append("The editor's default button may have been pressed before this failure, so check "
                + "list_smart_mailboxes for whether the smart mailbox was created or changed.")
        } else if !panelLeftOpen {
            parts.append("No smart mailbox was created or changed.")
        }
        if !selectionRestored {
            parts.append("The sidebar selection was not restored (selection_restored: false).")
        }
        if !uiRestored {
            parts.append("Mail's window was not fully restored: a Smart Mailboxes section this tool expanded "
                + "or a viewer window it opened may be left as it is (ui_restored: false).")
        }
        return parts.joined(separator: " ")
    }

    /// The error for a script that failed without confirming the editor.
    var failure: Error {
        for code in [SmartMailboxToolError.uiNotFound, SmartMailboxToolError.uiMismatch,
                     SmartMailboxToolError.mailNotFrontmost, SmartMailboxToolError.mailBusy] where message.hasPrefix(code + ": ") {
            return SmartMailboxToolError(code: code, detail: String(message.dropFirst(code.count + 2)) + " " + aftermath)
        }
        let localization = SmartMailboxLocalizationError(detail: "").code
        if message.hasPrefix(localization + ": ") {
            return SmartMailboxLocalizationError(detail: String(message.dropFirst(localization.count + 2)) + " " + aftermath)
        }
        if Self.accessibilityErrorNumbers.contains(errorNumber) {
            return SmartMailboxToolError(
                code: SmartMailboxToolError.accessibilityRequired,
                detail: "System Events refused GUI scripting (\(errorNumber): \(message)); see check_accessibility. " + aftermath)
        }
        // scriptFailed renders the Automation guidance for -1743.
        return MailError.scriptFailed(message: "smart mailbox editor script failed: \(message) " + aftermath, code: errorNumber)
    }
}
