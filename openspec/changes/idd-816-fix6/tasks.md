## 1. 測試（先紅）

- [ ] 1.1 加入 `spec-example: live-check-record / a misquoted copy stops the inference`、`the page command refuses an unregistered subject`，release 測試檢查分支，caveat 檢查的函式測試。驗證：實作前失敗

## 2. 實作

- [ ] 2.1 共用 checker 不從有問題的 header 推斷（Requirement: The checker compares by Unicode scalars and keeps every copy's rules）。驗證：1.1 的 checker 測試全綠
- [ ] 2.2 `record` flush（Requirement: A completed run is recorded with LiveChecksTool record）；caveat 檢查函式（Requirement: Every registered subject has a row）；release 測試（Requirement: The open-issue check runs before a release）。驗證：1.1 全綠，`swift test` 全綠
