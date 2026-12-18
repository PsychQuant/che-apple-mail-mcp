## Summary

這個 run 的第 2 輪修正：spawn 前的再確認也檢查執行用的路徑名本身；再確認移出鎖外；結束狀態取自 `waitid`；指令的掃描、JSON 驗證與表格顯示更嚴格。

## Motivation

verify 報告 https://github.com/PsychQuant/che-apple-mail-mcp/issues/817#issuecomment-7845864890：`server` 在開啟後、讀二進位檔身分前被換成 symlink 時，描述元仍給出舊身分，而 `posix_spawn` 依路徑會執行另一個檔案（Blocking）。另有 10 項：外層 alarm 會被持有鎖的再確認卡住、指令接受任何 JSON、teardown 的 `pkill` 太寬、掃描用了有緩衝的 `read`、capture 清理會中斷、表格裡的 Markdown 或 HTML 會生效、限制還原的測試不完整、fixture 路徑沒加引號、過時的註解、`waitid` 觀察到的結果被丟掉。

## Proposed Solution

- `stillTheSame` 另檢查 `realpath(path) == path` 且依路徑讀到的身分等於找到的身分；加一個測試 hook 在 `server` 開啟後換掉它。
- 再確認移到鎖外，鎖內只剩期限檢查與 `posix_spawn`。
- 結束狀態取自 `waitid` 的觀察；capture 的每個移除各自嘗試。
- 指令：`sysread`；只接受帶齊 `capability`、`installs`、`search_failures` 的 JSON；檔案系統字串放進行內程式碼並跳脫 `|`。
- 測試：錨定的 `pkill`、放寬上限的還原、引號、註解。

## Non-Goals

- 不關閉最後一次確認到 `posix_spawn` 之間的空窗。
- 不改 `AccessibilityStatus`（#481）。

## Impact

- Affected specs: permission-check
- Affected code: Sources/CheAppleMailMCP/InstallCheck/InstallLocator.swift、InstallSupervisor.swift、InstallCapability.swift、plugin/commands/check-tcc.md、Tests/CheAppleMailMCPTests/InstallCheckTests.swift
