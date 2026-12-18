## Summary

第 6 輪修正：執行另一個安裝之前，改用執行檔本身的證據（編進二進位檔的能力標記），宣告的版本只用來顯示；並補齊監督程式、報告解析、指令畫表的 12 項修正。

## Motivation

verify 報告 https://github.com/PsychQuant/che-apple-mail-mcp/issues/817#issuecomment-7841625842：六席都指出宣告的版本（wrapper 的版本檔、extension 的 manifest）沒有綁在執行檔上。wrapper 分開替換二進位檔與版本檔，兩者可能一直對不上，於是一個宣告新版本、實際卻是不認得 `--version` 的舊執行檔會被執行並啟動 stdio 伺服器。另有宣告版本解析太寬、訊號處理在收子程序後仍可能送訊號、輸出改用路徑重開、報告解析接受決策表不會產生的組合等問題。

## Proposed Solution

- 新版二進位檔編進標記字串 `che-apple-mail-mcp/check-installs/1`（也印在 JSON 的 `capability`）。`--check-installs` 執行另一個安裝前，以 `fstat` 確認是找到的那個檔、再掃描這個字串；指令以 `grep -F` 找同一個字串。沒有就不執行，回報 needs-update。
- 宣告的版本只顯示，嚴格解析。
- 監督程式：收子程序前先收回 group 號；`waitid` 失去子程序時不再送訊號；沒有子程序在啟動時，訊號直接結束；身分檢查之後再看期限；輸出改用已 unlink 的描述元，設不了上限就不執行，保留更嚴的上限。
- 報告解析：代碼還原成 probe，狀態與路徑必須與決策表一致；版本取自報告第一行。
- 執行中的二進位檔只有在啟動時讀到的檔案身分與找到的相同時才在程序內回報。
- 指令：檔案系統來的字串照 JSON 寫法顯示並跳脫 `|`；Desktop 沒找到的判斷；改正過度宣稱。

## Non-Goals

- 不關閉身分檢查到 `posix_spawn` 之間的空窗（macOS 不能從描述元啟動執行檔）。
- 不改 `AccessibilityStatus`（#481）。

## Impact

- Affected specs: permission-check
- Affected code: Sources/CheAppleMailMCP/InstallCheck/*.swift、Sources/CheAppleMailMCP/main.swift、plugin/commands/check-tcc.md、plugin/tests/test-check-tcc-command.py、Tests/CheAppleMailMCPTests/InstallCheckTests.swift、Tests/CheAppleMailMCPTests/PermissionReportTests.swift、README.md、CHANGELOG.md、plugin/CHANGELOG.md、plugin/README.md
