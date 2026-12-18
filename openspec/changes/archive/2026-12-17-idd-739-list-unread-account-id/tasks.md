## 1. 測試先行（RED）

- [x] 1.1 `Tests/MailSQLiteTests/AccountIdScopeTests.swift`，帶標記 `spec-example: sqlite-query-engine / Same display name, two accounts`。驗證：實作前編譯不過或失敗。

## 2. 實作（GREEN）

- [x] 2.1 list_emails and get_unread_count scope the local read by account_id — 讀取函式加 `accountId`，handler 傳入，拿掉繞道，改 schema 說明。

## 3. 文件

- [x] 3.1 CHANGELOG Unreleased。
