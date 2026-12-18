## 1. 測試（先紅）

- [x] 1.1 加入 `spec-example: live-check-record / disagreeing result copies keep each rule on its own`、`the account type is checked under a repeated result`，guard 的 passed 集合改照 expected subjects。驗證：實作前失敗

## 2. 實作

- [x] 2.1 checker 的必填規則與 `account_type`（Requirement: The checker compares by Unicode scalars and keeps every copy's rules）。驗證：1.1 全綠
- [x] 2.2 頁面文字改為「in this record」，重新產生 `docs/live-checks.md`。驗證：`swift test` 全綠（頁面以位元組比對）
