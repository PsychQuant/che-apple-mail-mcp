## Summary

#477 verify 第 4 輪的修正：還原後的錯誤不再說沒有建立草稿（Blocking），以及 8 個 in-scope 項目。

## Motivation

維護者 2026-12-19 在 #477 選了 A（沿用 IMAP renderer）：「修那句措辭與 8 項、驗一輪，乾淨就合併結案」（https://github.com/PsychQuant/che-apple-mail-mcp/issues/477#issuecomment-7862236735）。第 4 輪報告：https://github.com/PsychQuant/che-apple-mail-mcp/issues/477#issuecomment-7854420733。

## Proposed Solution

- rich 呼叫的錯誤依三個階段措辭：沒有寫入、寫入失敗已還原（沒有要求上傳）、上傳請求失敗後還原（不宣稱沒有草稿）。
- 條件 1 保留 renderer 自己的原因（過大的內文說出上限），計時代碼仍是 `format`。
- 直接寫入開啟時，非字串的 `format` 也列出三個值；空字串與省略一樣是 `plain`，與其他 Mail 路徑一致，寫進規格。
- 直接寫入關閉時，`eligibility` 不渲染內文。
- `create_draft` 說明寫出 rich 內文上限與連結的 scheme。
- CHANGELOG：CR 規則以渲染後的部分描述；renderer 已由維護者選定。
- 測試：過大的 HTML、渲染原因先於 Bcc、上傳請求之前的寫入失敗，三者都走整條路徑。

## Non-Goals

- 區塊 Markdown（#842）。
- 伺服器 dispatch 的測試與 MIME 邊界碰撞檢查（第 4 輪列為 Follow-up）。
- 不改凍結段與 `ensureRead`。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/Server.swift`, `CHANGELOG.md`, `mcpb/manifest.json`, tests
