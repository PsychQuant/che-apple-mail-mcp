## 1. 測試（先紅）

- [ ] 1.1 加入 `spec-example: live-check-record / the recorder works from the expected subjects`、`project cells in malformed rows are still checked`、`copies that need a run keep the run rules`、`a CRLF in a cell becomes one space`，guard 比對 `MailLiveChecks.expectedSubjects`。驗證：實作前失敗

## 2. 實作

- [ ] 2.1 `MailLiveChecks.expectedSubjects` 與 recorder（Requirement: A completed run is recorded with LiveChecksTool record）。驗證：1.1 的 recorder 與 guard 測試全綠
- [ ] 2.2 checker 的三項（Requirement: The checker compares by Unicode scalars and keeps every copy's rules）。驗證：1.1 的 checker 測試全綠
- [ ] 2.3 `page` 的鎖、CRLF（Requirement: The page is generated from the record）；規則文字。驗證：1.1 全綠，`swift test` 全綠，規則內容檢閱
