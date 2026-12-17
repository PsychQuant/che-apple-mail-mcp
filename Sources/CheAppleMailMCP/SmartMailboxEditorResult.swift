import Foundation

/// add-smart-mailboxes (#763): what `SmartMailboxEditorDriver` did with Mail's editor.
struct SmartMailboxEditorReport {
    /// Why the run stopped; nil when it went through. Set with `confirmed` true it happened
    /// after the editor closed on its default button.
    var error: Error?
    /// Where the run was when it ended.
    var stage = ""
    /// The editor was seen to close after its default button was pressed.
    var confirmed = false
    var panelLeftOpen = false
    var selectionRestored = true
    var uiRestored = true

    /// The default button was pressed. Without `confirmed` the editor was not seen to close, so
    /// whether Mail saved is for the plist to say.
    var defaultPressed = false

    private static let panelOpenNote = "Mail's smart mailbox editor is still open; cancel it in Mail."

    /// What is still different in Mail's windows, whatever the store says.
    var leftBehind: [String] {
        var parts: [String] = []
        if panelLeftOpen { parts.append(Self.panelOpenNote) }
        if !selectionRestored {
            parts.append("The sidebar selection was not restored (selection_restored: false).")
        }
        if !uiRestored {
            parts.append("Mail's window was not fully restored: a Smart Mailboxes section this tool expanded "
                + "or a viewer window it opened may be left as it is (ui_restored: false).")
        }
        return parts
    }

    /// What the run left behind, as plain statements after the failure's own message.
    var aftermath: String {
        var parts = ["(stage: \(stage))."]
        if panelLeftOpen { parts.append(Self.panelOpenNote) }
        if defaultPressed {
            parts.append("The editor's default button had been pressed, but Mail's store did not show the change; check "
                + "list_smart_mailboxes before trying again.")
        } else if !panelLeftOpen {
            parts.append("No smart mailbox was created or changed.")
        }
        parts += leftBehind.filter { $0 != Self.panelOpenNote }
        return parts.joined(separator: " ")
    }

    /// The error to report for a run that ended without confirming the editor.
    var failure: Error {
        switch error {
        case let error as SmartMailboxToolError:
            return SmartMailboxToolError(code: error.code, detail: error.detail + " " + aftermath)
        case let error as SmartMailboxLocalizationError:
            return SmartMailboxLocalizationError(detail: error.detail + " " + aftermath)
        default:
            return MailError.operationFailed(
                "filling Mail's smart mailbox editor failed: \(error?.localizedDescription ?? "no reason was given") " + aftermath)
        }
    }
}
