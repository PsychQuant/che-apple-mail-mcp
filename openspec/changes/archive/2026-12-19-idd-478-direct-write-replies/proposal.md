## Summary

直接寫入的 `create_draft` 可以建立串在原討論串裡的回覆草稿：帶 `In-Reply-To`／`References`，預設附上原信引用（#478）。

## Motivation

`create_draft` 建的回覆不在原討論串裡，也沒有原信（#510、#478 的 2026-11-09 案例）；`reply_email` 有這兩樣，但不能指定寄件帳號。直接寫入自己組 MIME 與資料列，可以照 Mail 的做法寫出回覆草稿。

## Proposed Solution

- 依據是 2026-12-19 的實機觀察（https://github.com/PsychQuant/che-apple-mail-mcp/issues/478#issuecomment-7862356102）：回覆草稿有自己的對話、`root_status` 0、一列 `message_references`、`subject_prefix` 為 `Re: `，以及 Mail 的引用標記。
- 參數沿用 `reply_to_message_id`（原本只給 IMAP），另加 `include_original`，預設 true。
- 原信用 Message-ID 在本機索引裡找，只讀 Path 0。
- 引用的是跳脫過的純文字。
- 直接寫入沒建成時失敗並說明原因，不走 GUI。
- 前三項與較長討論串的寫法是無人值守時取的預設，記在 https://github.com/PsychQuant/che-apple-mail-mcp/issues/478#issuecomment-7868675230，等維護者決定。

## Non-Goals

- 不加入原信的對話（觀察推翻了 issue 原本的寫法）。
- 不推斷收件人，不做 `reply_all`，不補 `Re: `；不改 `reply_email`、`transport: "imap"`、`update_draft`。
- 不做實機測試（#480）。

## Impact

- Affected specs: `message-composition`, `compose-timing`
- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/MailSQLite/EmailContent.swift`, `Sources/MailSQLite/EnvelopeIndexReader.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/Server.swift`, `.claude/rules/`, `plugin/rules/compose-wrapper-free.md`, `README.md`, `CHANGELOG.md`, `mcpb/manifest.json`, tests
