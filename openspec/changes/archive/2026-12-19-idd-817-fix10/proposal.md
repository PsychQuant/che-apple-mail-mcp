## Summary

第 10 輪修正：spawn 前的路徑檢查改為一次 `O_NOFOLLOW_ANY` 開啟加 `fstat`；capture 的建立不再持鎖並以資料夾描述元處理；Claude Code 的安裝在 `$HOME/bin` 找；其餘小修。

## Motivation

verify 報告 https://github.com/PsychQuant/che-apple-mail-mcp/issues/817#issuecomment-7846144860：路徑檢查仍是 `realpath` 與 `lstat` 兩次查找，`server` 在兩者之間換成指向搬走原資料夾的 symlink 時，會經過 symlink 執行（Blocking）。另有 11 項 in-scope；第 13 項 Rejected 維持駁回（子程序印出的 `Binary:` 行證明不了跑的是哪個檔）。

## Proposed Solution

- `stillTheSame`：`open(path, O_NOFOLLOW_ANY)` 後 `fstat` 比對身分。
- capture：不持鎖；以資料夾描述元 `openat`／`unlinkat`，只刪自己建立的檔；訊號在建立中可能留下空資料夾，寫進 spec。
- `InstallCheck.homeFolder()`：`$HOME` 為絕對路徑時用它，否則 `NSHomeDirectory()`；子程序的 `HOME` 也用它。
- 期限與 `waitid` 觀察同時取樣；表格字串連同 JSON 引號放進行內程式碼。
- 測試：`isDirectlyInside`、JSON 解碼值、權限測試與 64 KiB 測試的前提、`homeFolder`、搬走原資料夾的 symlink；spec 與 CHANGELOG 措辭。

## Non-Goals

- 不關閉最後一次確認到 `posix_spawn` 之間的空窗。
- 不改 `AccessibilityStatus`（#481）。

## Impact

- Affected specs: permission-check
- Affected code: Sources/CheAppleMailMCP/InstallCheck/InstallLocator.swift、InstallSupervisor.swift、InstallCheck.swift、plugin/commands/check-tcc.md、Tests/CheAppleMailMCPTests/InstallCheckTests.swift、CHANGELOG.md
