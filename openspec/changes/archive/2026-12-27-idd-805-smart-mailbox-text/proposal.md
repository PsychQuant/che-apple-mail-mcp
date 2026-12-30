## Why

存檔後的讀回用 Swift 的字串相等比對，把預組的 `é` 與 `e` 加 U+0301 視為相同；`list_smart_mailbox_messages` 用 SQLite `LIKE`，逐一比對 Unicode 純量。因此可能回報 `verified: true`，但 Mail 存下的文字符合的是另一批信（#805）。

## What Changes

- 讀回的名稱與文字值改為逐一比對 Unicode 純量，與 SQLite 的求值一致。拼法不同就是 `verified: false`。
- 兩種拼法看起來一樣，所以那一行 `diff` 把不同的字寫成 `\u{…}`，並註明是同一段文字的兩種 Unicode 拼法。
- 建立時仍以名稱找新項目，不分拼法。找到後由 `diff` 說明，不會因為拼法不同而回報 `pending`、擋住下一次同名建立。
- 規格的已知限制第 5 項移除，後面的項目往前移一號。

## Non-Goals

- 不把 SQLite 的求值改成先正規化：那會在每一列上呼叫自訂函式，而 Mail 自己如何比對沒有觀察過。
- Mail 實際如何儲存分解形式的輸入，沒有觀察過。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `smart-mailboxes`: 讀回比對文字的方式，以及已知限制的清單。

## Impact

- `Sources/MailSQLite/SmartMailboxReadback.swift` 與兩個測試檔。
