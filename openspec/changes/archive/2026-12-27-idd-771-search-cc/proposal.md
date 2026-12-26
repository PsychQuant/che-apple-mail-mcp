## Summary

`search_emails` 的 `full` 列帶 `cc`，格式與 `to` 相同（#771）。

## Motivation

`field: "recipient"` 會比對 To 與 Cc，回傳的列卻只有 `to`，看不出符合的位址是不是在 Cc，只好對每個位址另外查一次再合併。

## Proposed Solution

- `SearchResult.ccRecipients` 從 `recipients` 表的 `type = 1` 讀取，`formatSearchResultForJSON` 多一個 `cc` 鍵。
- 沒有 Cc 時是空陣列。AppleScript 備援的列照舊沒有 `to`，也沒有 `cc`，代表不知道。
- 不加 Bcc：2026-12-18 讀取時，Mail 的 `recipients` 表沒有 To 與 Cc 以外的列（#476）。

## Non-Goals

- `ids`、`summary`、`count` 不變，仍不讀收件人。
- 不改 plugin。`/archive-mail` 的收件人條件同時讀 `to` 與 `cc`，在列沒有 `cc` 時等於只看 To；PR #877 改成只讀 `to`，要先於這個變更出貨，否則條件會開始比對 Cc。

## Impact

- Affected specs: `sqlite-query-engine`
- Affected code: `Sources/MailSQLite/SearchResult.swift`, `Sources/MailSQLite/EnvelopeIndexReader.swift`, `Sources/CheAppleMailMCP/Server.swift`
