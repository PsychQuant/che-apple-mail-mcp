## Why

一封信會走哪一條寫信路徑，取決於伺服器二進位檔拿到的三項授權：Full Disk Access、Automation（Mail）、Accessibility。現在這三項只能用 `check_fda`、`check_automation`、`check_accessibility` 三個工具分開查，沒有一個地方回答「這個安裝有哪些授權、所以我的草稿會走哪條路」；Claude Code 的 `~/bin/CheAppleMailMCP` 與 Claude Desktop 的 `.mcpb` 是兩個各自授權的二進位檔，也沒有東西同時看兩個（#817）。

## What Changes

- 二進位檔新增旗標 `--print-tcc-path`：印出執行中二進位檔的路徑、三項授權在這次執行裡的狀態、每一項狀態由 macOS 對誰判定，以及因此可用的三條寫信路徑（直接寫入草稿、GUI 寫信、`open_mailto`）。只呼叫既有的三個不跳視窗的 probe，不開設定面板、不啟動 Mail，結束碼 0。
- 新增 plugin 指令 `/che-apple-mail-mcp:check-tcc`：找出兩個安裝、先讀 `--version`，不比 6.0.0 新的二進位檔不執行旗標；其餘以關閉的 stdin 與時間上限執行旗標，整理成一張表，每個狀態附下一步，並說明這是誰的狀態。

## Non-Goals

- 不判定 macOS 實際檢查的「負責程序」是哪一個（che-ical-mcp #343 的做法）；報告只說明每項授權的判定對象是什麼性質，並指向透過執行中伺服器呼叫的 `check_*` 工具。
- 不讀伺服器的環境變數（`CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`、`CHE_MAIL_APP_ACCESS`）：旗標的環境不是伺服器的環境，報告只寫明這些條件。
- 不探測 System Events 的 Automation：它通常沒有在執行，會讓 GUI 寫信永遠是「無法判定」；路徑對照沿用 `compose-wrapper-free.md` 的 TCC ladder。
- 不改 `AccessibilityStatus` 的指引文字；那是 #481（直接寫入草稿成為預設）的範圍。

ASSUMPTION: 旗標名稱與指令名稱照 issue 指定的模型（che-ical-mcp 的 `--print-tcc-path` 與 `/check-tcc`），不另取名字。

## Capabilities

### New Capabilities

- `permission-check`: 二進位檔的合併授權報告（`--print-tcc-path`）與找出兩個安裝並執行它的 plugin 指令。

### Modified Capabilities

(none)

## Impact

- Affected specs: `permission-check`（新）
- Affected code: `Sources/CheAppleMailMCP/RunMode.swift`、`Sources/CheAppleMailMCP/main.swift`、`Sources/CheAppleMailMCP/PermissionReport.swift`（新）、`Tests/CheAppleMailMCPTests/RunModeTests.swift`、`Tests/CheAppleMailMCPTests/PermissionReportTests.swift`（新）、`plugin/commands/check-tcc.md`（新）、`plugin/tests/test-check-tcc-command.py`（新）、`README.md`、`CHANGELOG.md`、`plugin/CHANGELOG.md`
