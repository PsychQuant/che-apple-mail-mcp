## Summary

修正 #817 第 1 輪 verify 找到的問題：`/check-tcc` 的版本檢查、時間上限、Claude Desktop 安裝的辨識、權限預先核准與下一步的建議，以及報告對「誰的授權」的說法。

## Motivation

第 1 輪 verify（6 席，全部 Codex）判 FAIL：5 項 Blocking、6 項 In-scope fix。最重要的幾項：`--version` 印出新版本後失敗仍會執行 `--print-tcc-path`；時間上限是被 exec 的程式繼承的 alarm，子程序抓住輸出就能讓整段卡住；Claude Desktop 的搜尋只比對路徑字串，會執行不相干的 extension；`allowed-tools` 預先核准任何 `/bin/bash`；下一步表格在沒有確認失敗伺服器自己狀態之前，就叫使用者改系統設定。

## Proposed Solution

- 報告的每一列授權加上 probe 自己的結果代碼，Full Disk Access 與 Accessibility 的判定對象改成「通常是啟動它的 app；只有這個二進位檔是自己的負責程序時才是它」。
- 指令的 recipe 改用 Perl supervisor：子程序自成 process group、標準輸入關閉、輸出寫進檔案，到時間就殺掉整個 group。
- `--version` 要結束碼 0、恰好一行完整的 SemVer，數字部分比 6.0.0 新，才執行旗標。
- Claude Desktop 只認資料夾名稱以 `.che-apple-mail-mcp` 結尾、`manifest.json` 的 `name` 是 `che-apple-mail-mcp` 的 extension；資料夾讀不到就報 `search-failed`。
- 指令不預先核准 Bash；報告失敗時表格寫 `cannot tell`；改系統設定之前先透過失敗的伺服器呼叫 `check_*`，照那個工具的指引；分開 `no-mail-data`、`undetermined` 與 Automation 的未知狀態；保留 `available` 的兩個限制；`needs-update` 改成更新 plugin。

## Non-Goals

- 不驗證二進位檔的程式碼簽章；辨識靠 extension 資料夾與 manifest。
- 用 `setsid` 脫離 process group 的孫程序不會被殺；它不再持有我們讀的輸出，所以不會讓 recipe 卡住。
- 不決定 Claude Desktop 伺服器的負責程序是哪一個；改系統設定的建議交給伺服器自己的 `check_*` 指引。

## Impact

- Affected specs: `permission-check`（修改 2 條、新增 1 條 requirement）
- Affected code: `Sources/CheAppleMailMCP/PermissionReport.swift`、`Tests/CheAppleMailMCPTests/PermissionReportTests.swift`、`plugin/commands/check-tcc.md`、`plugin/tests/test-check-tcc-command.py`、`README.md`、`CHANGELOG.md`、`plugin/CHANGELOG.md`、`plugin/README.md`
