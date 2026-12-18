## 1. 共用格式的檢查（LiveChecks library）

- [x] 1.1 `LiveChecksTests` 加入測試（先紅）：`spec-example: live-check-record / the shared example record has no problem`、`header rows of the shared spec`、`cell formats of the shared spec`、`not run and tie problems of the shared spec`、`a problem after a quoted line break names the physical line`、`a header problem does not stop the cell checks`、`the latest row is chosen by instant`；共用 plugin 的 example.csv 放進測試 fixture。驗證：`swift test --filter LiveChecksTests` 在實作前失敗
- [x] 1.2 `Sources/LiveChecks/`：RFC 4180 讀取（保留每列起始的實體行號）、header 與欄位格式檢查、`not run` 規則、同一時刻、`@`、依時刻取最新一列，行為對照共用 spec。驗證：1.1 的測試全綠（Requirement: The record follows the shared live-check format）

## 2. 本專案的清單與紀錄

- [x] 2.1 測試（先紅）：`spec-example: live-check-record / project column cells and their outcomes`、`the expected subjects of three tools`。驗證：實作前失敗
- [x] 2.2 `MailLiveCheckProject`（subject 欄、`account_type`、header 順序、build component、作業系統、難度、路徑、variant、帳號類型）與 `account_type`／`variant` 的檢查；server 端 `LiveCheckSubjects.expected` 由 `MailToolRoute` 產生。驗證：2.1 的測試全綠（Requirement: The project's lists are written once in the LiveChecks library）
- [x] 2.3 開一張 tracking issue 給 `not run` 列（`imap` variant 的 `create_draft`、`move_email`、`copy_email`、`delete_email` 用 #790），寫出 `docs/live-checks.csv`，每個 expected subject 一列 `not run`。驗證：3.1 的 `the record covers exactly the expected subjects` 測試（Requirement: Every registered subject has a row）

## 3. caveat、頁面與 guard

- [ ] 3.1 測試（先紅）：`spec-example: live-check-record / the record covers exactly the expected subjects`、`every caveated tool ends with the caveat`、`a non-passed latest row needs its issue`、`the page first line and the comparison`、`a pipe in a cell is escaped in the page`。驗證：實作前失敗
- [ ] 3.2 `LiveCheckCaveat`：`caveatedTools` 與 `defineTools()` 在 description 結尾加 caveat；`REGENERATE_MCPB_MANIFEST=1` 重新產生 `mcpb/manifest.json` 的 `tools[]`。驗證：3.1 的 caveat 測試與 `ManifestToolsSetEqualityTests` 全綠（Requirement: A tool whose latest result is not passed carries a caveat）
- [ ] 3.3 頁面產生器與 `LiveChecksTool page`，寫出 `docs/live-checks.md`。驗證：3.1 的頁面測試全綠（Requirement: The page is generated from the record）

## 4. release 前的 open-issue 檢查

- [ ] 4.1 測試（先紅）：`spec-example: live-check-record / the issues to ask about`、`release.sh runs the check before tagging`。驗證：實作前失敗
- [ ] 4.2 `LiveChecksTool open-issues`（`gh issue view` 每個要問的 issue，不是開著就 exit 1 並列出），`scripts/release.sh` 在打 tag 前跑它。驗證：4.1 的測試全綠，並實際跑一次 `swift run LiveChecksTool open-issues` 回 0（Requirement: The open-issue check runs before a release）
- [ ] 4.3 `.claude/rules/deferred-live-verification.md` 指向這份紀錄與 guard。驗證：內容檢閱
