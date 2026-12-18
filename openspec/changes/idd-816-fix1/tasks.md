## 1. 測試（先紅）

- [ ] 1.1 `LiveChecksTests` 加入：`spec-example: live-check-record / recording a passed run replaces the placeholder`、`a malformed run writes nothing`、`scalar comparisons and separators`、`every copy of a repeated column keeps its rules`、`cell text shows as recorded in the page`，更新 `project column cells and their outcomes`、`the issues to ask about`。驗證：`swift test --filter LiveChecksTests` 在實作前失敗
- [ ] 1.2 guard 加入 `spec-example: live-check-record / unexpected rows are named by line`，並把頁面比較改成位元組、紀錄有問題就停。驗證：實作前失敗

## 2. 實作

- [ ] 2.1 checker：scalar 比對、`input_scale` 擋 U+001C–U+001F、重複欄每一份都照規則、header 有問題時不以名稱檢查本專案的欄（Requirement: The checker compares by Unicode scalars and keeps every copy's rules）。驗證：1.1 的測試全綠
- [ ] 2.2 `LiveCheckRecorder` 與 `LiveChecksTool record`（Requirement: A completed run is recorded with LiveChecksTool record）。驗證：1.1 的 recorder 測試全綠
- [ ] 2.3 難度清單 `no-account`、caveat 句子、HTML 表格頁面、`github.com/` host、guard 回報方式（Requirement: The project's lists are written once in the LiveChecks library；A tool whose latest result is not passed carries a caveat；The page is generated from the record；The open-issue check runs before a release；Every registered subject has a row）。驗證：1.1、1.2 全綠，`swift run LiveChecksTool page` 重新產生頁面，`mcpb/manifest.json` 重新產生
- [ ] 2.4 `.claude/rules/deferred-live-verification.md`：每個 subject 的第一次檢查取代 `not run` 列、每次改紀錄都重新產生頁面、`toolsWithPassedLiveResult` 兩個方向都要跟著改、用 `LiveChecksTool record` 寫列。驗證：內容檢閱
