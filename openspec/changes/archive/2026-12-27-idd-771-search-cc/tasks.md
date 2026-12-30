## 1. 測試先行

- [x] 1.1 `full` 列的 To 與 Cc 各自照記錄的順序，沒有 Cc 時是空陣列，`summary` 不讀收件人。驗證：`SearchRecipientsTests`
- [x] 1.2 JSON 帶 `cc`。驗證：`SearchEmailsJsonFormatTests`（要在 macOS 上執行）

## 2. 實作

- [x] 2.1 `SearchResult.ccRecipients` 與 `searchPage`
- [x] 2.2 `formatSearchResultForJSON` 的 `cc` 鍵、README 與規格
