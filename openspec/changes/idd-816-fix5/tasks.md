## 1. 測試（先紅）

- [x] 1.1 加入 `spec-example: live-check-record / an unregistered subject is named by its line`、`the account type is not checked by an inferred result`、`a run fills a missing subject and the list is printed first`、`a coverage gap stops the caveat check first`，release 測試檢查失敗分支會 `die`。驗證：實作前失敗

## 2. 實作

- [x] 2.1 checker：未登記 subject 以行號回報、不推斷 result（Requirement: The checker compares by Unicode scalars and keeps every copy's rules）。驗證：1.1 的 checker 測試全綠，`page` 拒絕這樣的紀錄
- [x] 2.2 recorder 與 `LiveChecksTool record`（Requirement: A completed run is recorded with LiveChecksTool record）。驗證：1.1 的 recorder 測試全綠
- [x] 2.3 guard 的 coverage 先行（Requirement: Every registered subject has a row）、release 測試（Requirement: The open-issue check runs before a release）。驗證：1.1 全綠
- [x] 2.4 頁面導言、README 兩個執行檔的說明。驗證：內容檢閱，`swift test` 全綠
