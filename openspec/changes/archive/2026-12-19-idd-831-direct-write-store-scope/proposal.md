## Summary

把維護者 2026-12-19 決定的範圍寫進直接寫入的規格，並補上 #476 審查留下的三個讀回缺口與 `Draft` 收件人排序（#831）。

## Motivation

#476 合併時，維護者決定直接寫入只防 Mail 自己的 store 形狀與過不了閘門的 store；帶有 Mail schema 沒有的 trigger 或衝突子句的 store 不在範圍內。規格還沒寫這句，之後的審查會繼續追這類 store。另外讀回比對有三個缺口：`NULL` 被讀成 0、比對不是交易的最後一步、只比位址列的 ID。

## Proposed Solution

- 規格：寫入範圍句，並列出兩個已知限制（NOCASE 唯一鍵配 binary `address` 欄、`INSERT OR ABORT` 蓋過 trigger 內的衝突子句）。
- 讀回比對移到 `COMMIT` 前的最後一步，檢查 `type`／`position` 是整數，並 join `addresses` 比對位址（依欄位 collation）與名字（逐位元組）。
- `Draft` 的收件人一律 To 在前、Cc 在後（各自保留順序）。
- 三處情境措辭：Bcc 情境的「沒有寫入」指直接寫入那一次；兩個條件順序的情境寫明前面的條件通過。

## Non-Goals

- 不處理範圍外的 store 形狀。
- 不改凍結段與 `ensureRead`。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `CHANGELOG.md`, `Tests/MailSQLiteTests/DraftStoreWriterRecipientTests.swift`
