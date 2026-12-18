## Summary

#477 verify 第 3 輪的修正：rich body 先檢查大小再交給 parser（Blocking），以及幾個便宜的 in-scope 項目。

## Motivation

第 3 輪報告（https://github.com/PsychQuant/che-apple-mail-mcp/issues/477#issuecomment-7854197397）的 Blocking：任何大小的 Markdown 內文都會先整份交給 Foundation parse，只有渲染後的 HTML 有上限。

## Proposed Solution

- `renderBody`：`markdown`／`html` 內文的 UTF-8 長度超過 IMAP 草稿內文上限時，在交給任何 parser 之前就拒絕（條件 1）；Markdown parser 可注入，以便測試不會被呼叫。
- `isSevenBitSafe` 一次掃過，不複製陣列。
- 選用直接寫入時，未知的 format 錯誤列出三個值。
- 規則：Bcc 只在它是第一個不符的條件時才是回報的原因。
- 規格：Examples 移到對應的情境；區塊記號與 `7bit` 規則的措辭；新 Examples。
- 註解：兩處退回 GUI 的註解限定 `plain`。
- schema 測試釘住變數只管 Mail 路徑。

## Non-Goals

- 伺服器 dispatch 的整合測試（第 3 輪第 2 列，需要新的測試替身，留在報告）。
- MIME 邊界碰撞檢查（Follow-up）。
- 不改凍結段與 `ensureRead`；不改 renderer 的選擇；不動全域鏡像。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/Server.swift`, `.claude/rules/r-must-direct-db.md`, `CHANGELOG.md`, tests
