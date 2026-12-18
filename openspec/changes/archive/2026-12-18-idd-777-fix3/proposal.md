## Problem

PR #813（#777）第三輪 verify 回報 1 項 Blocking、12 項 In-scope fix，其中三處是規格寫得不夠精確。

## Root Cause

- `account_id` 的本機篩選：規格只說「逐字比對」，沒有說比的是 URL 的哪一段，也沒有排除同 id 的「我的 Mac 上」信箱。
- 草稿收據：規格寫「伺服器的草稿角色」，實際上草稿匣照直接傳送的固定順序找，伺服器沒有標記時用維護者在設定檔寫的名稱。
- 純文字替代段：沒有規定未加引號的屬性值在哪裡結束、宣告不是起始標籤、`textarea` 沒有結束標籤時的範圍。

## Proposed Solution

把三處寫清楚，程式與測試同一輪修正。

## Non-Goals

- 不把純文字替代段改成完整的 HTML 解析器。

## Success Criteria

- 每一項都有規格條文與測試；`swift test` 全數通過。

## Impact

- Affected specs: `sqlite-query-engine`、`verified-imap-mutations`、`imap-mime-drafts`
- Affected code: `Sources/MailSQLite/EnvelopeIndexReader.swift`、`Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`
