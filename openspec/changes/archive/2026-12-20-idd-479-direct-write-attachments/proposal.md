## Why

A draft with a file whose name is not ASCII cannot be created by any path today: the direct write refuses every attachment, and the GUI path refuses the name. The caller creates the draft without the file and a person drags it in, which is easy to forget (#479, #220).

## What Changes

- The opt-in direct write of `create_draft` writes attachments into the message file, in the layout Mail was observed to write for its own draft (live observation of 2026-12-19, #479).
- The files are checked and read by the code of the explicit IMAP draft path, with its limits, and the folders macOS protects are refused as well.
- Attachments go with plain, Markdown and HTML bodies and with replies.

## Non-Goals

- Mail's own copy of each file under its `Attachments` directory. Whether Mail needs it was not observed; #480 holds the check.
- `multipart/mixed`, which the issue guessed: Mail writes `multipart/related`.
- `update_draft`, `compose_email`, `reply_email` and `forward_email`.
- A live run. No live test is allowed in this run.

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `message-composition`: attachments on the direct write

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftAttachment.swift` (new), `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/Server.swift`
