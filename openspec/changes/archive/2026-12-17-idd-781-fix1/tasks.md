## 1. 測試先行（RED）

- [x] 1.1 fixture 模式 `odd-case-marked`（能力 `Special-Use`；一般清單標 Bin）。
- [x] 1.2 `spec-example: verified-imap-mutations / Spelling of the capability` 的測試逐列檢查五列，斷言拒絕原因。驗證：實作前第 1、2、4 列失敗。

## 2. 實作（GREEN）

- [x] 2.1 The special-use listing is asked only when the library sends the query — 寫法的拒絕用自己的錯誤型別；`guarded` 原樣傳出；`VerifiedIMAP.perform` 與 `lookUp` 各自轉成帶固定原因的拒絕；能力清單讀取失敗維持原本的原因。
- [x] 2.2 Trash uniqueness covers the plain and the special-use listings — 註解與 `MailboxLookup` 的決策表說明改成與規格一致。
