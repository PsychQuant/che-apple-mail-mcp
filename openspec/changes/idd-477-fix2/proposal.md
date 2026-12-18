## Summary

#477 verify 第 2 輪的修正：規則裡的 Bcc 退回敘述、`plain` 的編碼措辭、只渲染一次、說明與錯誤訊息的措辭，以及更貼近行為的測試。

## Motivation

第 2 輪報告（https://github.com/PsychQuant/che-apple-mail-mcp/issues/477#issuecomment-7854070959）有 1 個 Blocking：`r-must-direct-db.md` 仍說帶 Bcc 的呼叫走 GUI 路徑，沒有限定 `plain`。另有 7 個 In-scope fix。

## Proposed Solution

- 規則：Bcc 那句限定 `plain`，rich 呼叫以 Bcc 原因失敗。
- 規格：`plain` 的版面不變、編碼依新規則；說明寫明 IMAP 不受變數影響、Mail 路徑含明寫的 `transport: "mail"`；條件 1 的錯誤說明 IMAP 用同一個 renderer；新增 Examples。
- 程式：rich body 在一次 attempt 只渲染一次（eligibility 接受渲染結果）；`richFormatRefusal` 依原因措辭；說明文字。
- 測試：真的讓上傳請求失敗的 rich 測試；`plain` 帶 NUL；區塊記號保留為文字；渲染後超過上限；說明的警語；條件 1 的錯誤。

## Non-Goals

- MIME 邊界與內容的碰撞檢查（第 2 輪列為 Follow-up）。
- 不改凍結段與 `ensureRead`；不改 renderer 的選擇。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/Server.swift`, `.claude/rules/r-must-direct-db.md`, `CHANGELOG.md`, `mcpb/manifest.json`, tests
