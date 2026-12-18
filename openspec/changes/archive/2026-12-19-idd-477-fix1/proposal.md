## Summary

#477 verify 第 1 輪的修正：路由契約一致、`7bit` 判斷、還原後的錯誤措辭、不會執行的測試，以及缺少的整條路徑測試。

## Motivation

第 1 輪報告（https://github.com/PsychQuant/che-apple-mail-mcp/issues/477#issuecomment-7853919224）有 5 個 Blocking、6 個 In-scope fix。規格與規則仍承諾 rich 呼叫會退回 GUI；`textPart` 會把帶 NUL 或單獨 CR 的內容標成 `7bit`；還原後的錯誤說「沒有建立任何東西」，但還原無法證明這件事；一個新測試被寫在 helper 函式裡而沒有執行。

## Proposed Solution

- 規格：IMAP 那句不再寫成唯一；「走 GUI 路徑」的敘述以一句定義限定為 `plain` 呼叫；條件 1 與情境寫明非空 HTML；行內 Markdown 的區塊記號保留為文字；`7bit` 的條件納入 NUL、單獨 CR 與 CRLF；還原後的錯誤措辭；新增 Examples。
- 程式：`textPart` 的判斷；`richFormatRefusal` 依情況措辭；eligibility 不再渲染 `plain`；工具說明的兩處退回敘述限定為 plain，並寫明區塊記號保留為文字。
- 規則：`r-must-direct-db.md` 與兩份 `compose-wrapper-free.md` 的退回敘述限定為 plain。
- 測試：搬移解析測試；整條路徑的 Markdown 測試；Markdown 上限；NUL／CR／CRLF；plain 版面改為逐位元組比對。

## Non-Goals

- 不改 renderer 的選擇（選項 A 仍是等待維護者決定的預設）。
- 不改凍結段與 `ensureRead`。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/Server.swift`, `.claude/rules/r-must-direct-db.md`, `.claude/rules/compose-wrapper-free.md`, `plugin/rules/compose-wrapper-free.md`, `CHANGELOG.md`, `mcpb/manifest.json`, tests
