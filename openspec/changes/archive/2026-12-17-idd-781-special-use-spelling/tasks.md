## 1. 測試先行（RED）

- [x] 1.1 fixture `imap_mutations.py` 加模式 `odd-case-special`（能力 `Special-Use`；信匣 INBOX、Archive、Trash、Drafts，都沒有角色標記）與 `named-trash`（沒有宣告；同一組信匣）。
- [x] 1.2 `VerifiedIMAPWireTests`：帶標記 `spec-example: verified-imap-mutations / Spelling of the capability` 的測試逐列檢查三列。驗證：實作前第一列失敗（送出 `UID MOVE 501 Trash`）。
- [x] 1.3 帶標記 `spec-example: verified-imap-mutations / Which spellings count` 的單元測試。

## 2. 實作（GREEN）

- [x] 2.1 The special-use listing is asked only when the library sends the query — `SwiftMailSession` 以三種宣告狀態取代 `isSpecialUse` 的布林值，兩個呼叫點在第三種狀態拒絕；`MailboxLookup.resolve` 把能力檢查丟出的 `SendDraftRefusal` 原樣傳出。驗證：1.2、1.3 轉綠，整套測試綠。

## 3. 文件

- [x] 3.1 `CHANGELOG.md` Unreleased。
