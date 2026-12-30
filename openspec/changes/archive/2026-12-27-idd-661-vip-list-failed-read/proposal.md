## Summary

VIP 清單讀取失敗時說明原因並改問 Mail，不再回空清單（#661）。

## Motivation

`listVIPSenders()` 在檔案不存在、讀不到或解析失敗時都回 `[]`，也不留紀錄，看起來像沒有 VIP 寄件人，備援也不會執行。規格另有兩句與程式不符：「不得使用 AppleScript」以及沒有條件的第一個情境（#656 的 verify 提出）。

## Proposed Solution

- `listVIPSenders()` 改為會丟出錯誤，原因分成四種：不存在、讀不到、不是 property list、內容不是字典的陣列。空陣列只代表讀到了而且沒有人。
- `auto` 用 `Diagnostics.emit` 記下原因再問 Mail；`never` 回 `LOCAL_DATA_UNAVAILABLE` 和原因。
- 測試用的路徑指到不存在的檔案時同樣是讀取失敗，不另設例外。

## Non-Goals

- 不改「索引打不開就不讀清單」的門檻（#789）。
- 不改兩條路徑回傳形狀的差異（#662）。

## Impact

- Affected specs: `sqlite-query-engine`
- Affected code: `Sources/MailSQLite/EnvelopeIndexReader.swift`, `Sources/CheAppleMailMCP/Server.swift`
