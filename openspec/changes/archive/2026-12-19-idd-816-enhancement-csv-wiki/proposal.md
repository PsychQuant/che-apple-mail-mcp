## Why

實機（live）驗證的結果散在一張張 issue 裡：25 張開著的 issue 貼了 `blocked-on-setup`，6.0.0 發版前 IMAP 寫入與 direct-transport 工具有沒有實機跑過，要從 #742、#790 拼湊。維護者決定（#816 的兩則 Decision）以 repo 裡一份 CSV 為唯一來源，格式採用 PsychQuantAgent/claude-code-logos 的 `live-checks` plugin 定義的共用格式（capability `live-check-record`，f24cb45）。

## What Changes

- 新增 `docs/live-checks.csv`：共用的十個欄位，加上本專案的 `tool`、`variant`（subject 欄）與 `account_type`。一開始每個 subject 一列 `not run`（共用格式第一版不含 backfill，claude-code-logos#58）。
- 新增 Swift library target `LiveChecks`：RFC 4180 讀取、紀錄檢查（header、欄位格式、`not run` 規則、同一時刻、`@`）、依時刻取每個 subject 的最新一列、產生頁面，以及本專案的清單（subject 欄、build component、作業系統、難度、路徑、variant、帳號類型）。
- 新增 executable target `LiveChecksTool`：`page` 寫出 `docs/live-checks.md`；`open-issues` 用 `gh` 確認每個最新一列不是 `passed` 的 subject，它的 tracking issue 是開著的。
- `scripts/release.sh` 在打 tag 之前跑 `open-issues`。
- 每個最新一列不是 `passed` 的工具，在登記的 description 結尾加一句 caveat；`mcpb/manifest.json` 的 `tools[]` 隨之重新產生。
- guard test 檢查共用 skill 列的五件事，期望的 subject 來自 `MailToolRoute`，不從紀錄本身推。
- `.claude/rules/deferred-live-verification.md` 改指向這份紀錄與它的 guard。

## Non-Goals

- 不 backfill：舊 issue 上的實機結果留在 issue 上（claude-code-logos#58）。
- 不在這次跑任何實機檢查：`passed`／`failed` 的列需要維護者貼出的公開證據留言，而且會動到維護者的信箱。
- 不發布到 GitHub wiki：頁面產生在 `docs/`，要不要發布是維護者的決定。
- 不寫「寫入一列」的 script：寫列的人照共用 skill 的 checklist 寫，guard 擋格式錯的列。
- 不把 open-issue 檢查放進 `.github/workflows`：它需要網路與 `gh` 認證，放在 release 前跑。

## Capabilities

### New Capabilities

- `live-check-record`: 本 repo 的實機驗證紀錄、它的 guard test、由它產生的頁面，以及工具 description 的 caveat。

### Modified Capabilities

(none)

## Impact

- Affected specs: `live-check-record`（新）
- Affected code: `Package.swift`、`Sources/LiveChecks/`、`Sources/LiveChecksTool/`、`Sources/CheAppleMailMCP/LiveCheckCaveat.swift`、`Sources/CheAppleMailMCP/Server.swift`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`、`docs/live-checks.csv`、`docs/live-checks.md`、`mcpb/manifest.json`、`scripts/release.sh`、`.claude/rules/deferred-live-verification.md`
