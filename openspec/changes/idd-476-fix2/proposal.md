## Summary

#476 第一次 run 第 2 輪 verify 留下的項目：括號內有空白的位址、名字有連續空白、`comment` 的比對方式，以及幾項測試與 `encodedWords` 的記憶體用量。

## Motivation

第 2 輪報告（#476 comment 7835203508）有 2 項 MEDIUM 與 5 項 LOW 的 In-scope fix，run 因此停下。規格本來就說括號內的位址可以、位址要去掉空白，但程式擋掉了 `< addr >`；純 ASCII 名字有連續空白時照原樣寫，讀信端會把空白合併成一個，與存進 `addresses.comment` 的名字不同。

## Proposed Solution

- 沒有名字的項目，`<` 與 `>` 之間的空白不算位址的一部分。
- 名字有兩個連續空白時寫成 quoted string（規格改寫）。
- `addresses` 的查詢對 `comment` 加 `COLLATE BINARY`；store 的 `comment` 欄不是逐字比對時，寫入失敗並退回 GUI 路徑（規格加一句）。
- `encodedWords` 逐字元送進 chunk，不先建整個陣列；輸出不變。
- 測試：200／201 octets 的邊界、Bcc 呼叫的 CSV 兩列、`=?utf-8?B?QW5u?=` 的外層編碼。

## Non-Goals

- 不改凍結段、`ensureRead`、`From:` 的 `formatMailbox`。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/MailSQLite/DraftStoreWriter.swift`, `CHANGELOG.md`, tests
