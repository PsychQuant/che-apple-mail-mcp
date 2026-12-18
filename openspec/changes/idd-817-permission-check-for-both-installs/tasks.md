## 1. 二進位檔

- [x] 1.1 [P] The binary prints a combined permission report：`RunMode` 新增 `printTCCPath`，`--print-tcc-path` 優先於 `--setup`、`--check-fda`、`--version`，直接傳輸指令維持原本的完整參數規則；`main.swift` 呼叫三個既有 probe、印出報告、結束碼 0。驗證：`RunModeTests` 的 `testPrintTCCPathWinsOverSetup`（spec-example: permission-check / Flag wins over setup）與 `testDirectTransportCommandKeepsItsRuleWithPrintTCCPath`（spec-example: permission-check / Direct-transport command keeps its rule）通過。
- [x] 1.2 [P] The report maps each grant to a state and each compose path to its availability：新增 `PermissionReport`（純函式），三項授權各對應 granted／not granted／cannot tell，三條路徑依規則算出 available／not available／cannot tell 並列出相關授權，另寫明旗標看不到的伺服器條件。驗證：`PermissionReportTests` 的 `testAllPathsAvailable`、`testAccessibilityDenied`、`testMailNotRunning`、`testDenialOutranksCannotTell` 通過（各帶對應的 spec-example 標記：All paths available、Accessibility denied、Mail not running、Denial outranks cannot tell）。
- [x] 1.3 [after: 1.2] The report says whose states it shows：報告寫明每項授權的判定對象（Full Disk Access 與 Accessibility 是負責這次執行的程序、Automation 是這個二進位檔自己）以及透過執行中伺服器呼叫的三個 `check_*` 工具。驗證：`PermissionReportTests.testReportNamesTheCheckTools`（spec-example: permission-check / Report names the check tools）通過。
- [x] 1.4 [after: 1.1, 1.3] 實際執行一次：`swift build` 之後執行建出的二進位檔加 `--print-tcc-path`，確認印出報告、結束碼 0、沒有跳出授權視窗或設定面板、沒有啟動 Mail。驗證：指令輸出與結束碼（家目錄路徑遮蔽後）記進 Implementation Complete。

## 2. Plugin 指令

- [x] 2.1 The plugin command checks both installs without running an old binary's server：新增 `plugin/commands/check-tcc.md`，其中標記的 locate-and-run bash 區塊找出兩個安裝、先讀 `--version`（關閉 stdin、有時間上限），不比 6.0.0 新或讀不到版本的不執行旗標並說明要更新，其餘執行 `--print-tcc-path`；之後的說明把結果整理成一張表、每個狀態附下一步、說明是誰的狀態。驗證：`plugin/tests/test-check-tcc-command.py` 的 `test_both_installs_reported`（spec-example: permission-check / Both installs reported）、`test_old_binary_is_not_run`（spec-example: permission-check / 6.0.0 is not run）、`test_empty_home`（spec-example: permission-check / Empty home）通過；表格與下一步文字以內容審查確認。

## 3. 文件

- [x] 3.1 [P] README 的 onboarding 段落介紹 `--print-tcc-path` 與 `/che-apple-mail-mcp:check-tcc`，伺服器與 plugin 的 CHANGELOG 在 `[Unreleased]` 各加一條。驗證：內容審查；`swift test` 的 `ManifestVersionTests` 仍通過（plugin CHANGELOG 最新的已發布版本段沒有變）。
