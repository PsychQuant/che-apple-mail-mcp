## Summary

直接寫入的 `create_draft` 接受 `format: markdown`／`html`，沿用 IMAP 草稿路徑的 renderer；寫不成時直接失敗，不退回 GUI（#477）。

## Motivation

#304 拿掉 rich text，是因為當時唯一能送 rich text 的路是 AppleScript `html content` 注入。直接寫入自己組 MIME，不經注入，可以安全地把 rich text 找回來。

## Proposed Solution

- 依無人值守 run 的 Choice Default Record（#477，選項 A）：renderer 用 `IMAPMIMEDraftBody` 的行內 Markdown 與 `plainAlternative`，同一個 `create_draft` 呼叫在兩條路徑上渲染相同。這是預設，等維護者在 A／B／C 中選定；B 或 C 會換掉 renderer 的呼叫。
- `format: plain` 的 MIME 版面不變（空 `text/plain`、跳脫後的 `text/html`）。
- 適用條件第 1 條改為「rich body 渲染不出來」，編號不變。
- rich 呼叫只走直接寫入；直接寫入沒建成時回失敗類別 1，說明原因與替代做法，不呼叫 GUI。
- `create_draft` 只在 `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1` 時接受 rich format；否則照舊以名稱拒絕。

## Non-Goals

- 不救回 `9d04afd^` 的完整 renderer（選項 B／C 等維護者決定）。
- 不改 GUI 路徑、其他撰寫工具、`transport: "imap"` 的輸出。
- 不做 live 測試（#480）。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`, `Sources/CheAppleMailMCP/Server.swift`, `.claude/rules/r-must-direct-db.md`, `.claude/rules/compose-wrapper-free.md`, `plugin/rules/compose-wrapper-free.md`, `CHANGELOG.md`, `mcpb/manifest.json`, tests
