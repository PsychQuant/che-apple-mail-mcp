## Summary

#476 第二次 run 第 1 輪 verify 的修正：位址列先查再寫、Bcc 情境的前提、名字前後的空白、`comment` 比對失敗時的條件寫法，以及幾項規格與測試的補充。

## Motivation

第二次 run 第 1 輪報告（#476 comment 7845756891）有 1 項 MEDIUM：`insert` 先 `INSERT OR IGNORE` 再查，store 若沒有唯一鍵就會多一列同樣的位址與名字。另有 8 項 LOW：Bcc 情境沒有寫出 format 與附件的前提、名字前後的空白被讀信端丟掉、loose collation 的條件寫得太寬、括號內的換行與空引號名字沒有寫進規格、幾項測試沒有釘住錯誤或原因。

## Proposed Solution

- `insert`：先以 address 與 `comment COLLATE BINARY` 查；沒有才 `INSERT OR IGNORE`，再查一次；仍沒有就丟出 `recipient address row missing`。
- 名字開頭或結尾有空白時也寫成 quoted string。
- 規格：Bcc 情境加上 format plain 與沒有附件的前提；只有空白會從括號內去掉，換行走 GUI 路徑；條件 6 列出空引號名字；loose collation 情境寫明「store 拒絕插入、且沒有逐字相同的列」。
- 測試：沒有唯一鍵的 store 不會多一列；附件與 Bcc 同時出現時回報附件；名字結尾空白的 round trip；NOCASE store 的錯誤訊息與 GUI 路徑；括號內換行走 GUI 路徑；Bcc 測試說明 store 沒有被開啟的理由。

## Non-Goals

- `address` 欄是 binary、唯一鍵才是 NOCASE 的 schema（follow-up）。
- 不改凍結段與 `ensureRead`。

## Impact

- Affected specs: `message-composition`, `compose-timing`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/MailSQLite/DraftStoreWriter.swift`, `CHANGELOG.md`, tests
