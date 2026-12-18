## Summary

第 8 輪修正：Desktop 與 `~/bin` 的安裝改以描述元一路往下讀身分、不跟隨 symlink；監督程式的輪詢、訊號註冊、spawn 前的再確認與期限都收進同一把鎖；指令的標記掃描改為讀開啟的檔案並有位元組上限。

## Motivation

verify 報告 https://github.com/PsychQuant/che-apple-mail-mcp/issues/817#issuecomment-7842853012：`realpath` 與 `lstat` 是兩次分開的路徑查找，中間的資料夾在兩次之間被換成 symlink，會把 extension 裡的路徑配上外面檔案的身分（Blocking）。另有 12 項：指令的 512 MB 上限只是事前的大小檢查、失去子程序的轉換不在鎖內、訊號在 dispatch source 註冊前就被忽略、期限沒有在 spawn 前再檢查、capture 檔刪除失敗沒有處理、`readdir` 出錯丟掉已讀到的項目、掃描可多讀一個 chunk，以及幾項測試與文件。

## Proposed Solution

- extension 資料夾以 `O_NOFOLLOW` 開啟，`server` 以 `openat(..., O_NOFOLLOW)` 開啟，二進位檔以 `fstatat(..., AT_SYMLINK_NOFOLLOW)` 讀身分；`server` 或二進位檔是 symlink 就不執行。`~/bin` 同樣以資料夾描述元讀。
- 輪詢在鎖內；失去子程序時在同一段收回 group。dispatch source 註冊完成後才忽略訊號。身分再確認與期限在鎖內、緊接 `posix_spawn` 之前。capture 檔 unlink 或資料夾 rmdir 失敗就不執行。
- 掃描每次只讀剩下的額度；`readdir` 出錯時仍檢查已讀到的項目。
- 指令改用 perl 掃描開啟的檔案，最多 512 MB、30 秒、跨讀取邊界；`[not-determined]` 先在失敗的伺服器上確認。
- 測試：setup 失敗就 throw；fixture 只有一個 sleeper，teardown 以唯一命令列收掉；讀取狀態時換檔；alarm 先等 helper 就緒；繼承的 alarm 另測。

## Non-Goals

- 不關閉身分檢查到 `posix_spawn`、`realpath` 到開啟資料夾、exec 到第一次讀取身分之間的空窗。
- 不改 `AccessibilityStatus`（#481）。

## Impact

- Affected specs: permission-check
- Affected code: Sources/CheAppleMailMCP/InstallCheck/InstallLocator.swift、InstallSupervisor.swift、InstallCapability.swift、plugin/commands/check-tcc.md、plugin/tests/test-check-tcc-command.py、Tests/CheAppleMailMCPTests/InstallCheckTests.swift
