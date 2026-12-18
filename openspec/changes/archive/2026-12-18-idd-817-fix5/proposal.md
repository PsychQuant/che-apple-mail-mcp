## Summary

把 `/check-tcc` 的「找出安裝並執行」從 plugin 指令裡的 Perl 程式搬進 Swift 二進位檔，新增 `--check-installs` 旗標，輸出 JSON；plugin 指令只呼叫它並畫表。

## Motivation

#817 的 verify 跑了五輪，每一輪都在 shell／Perl 的 recipe 裡找到新的邊界情況：symlink、檢查到執行之間被換掉的檔案、沒被收掉的子程序、精度不足的時間比對。維護者決定搬進 Swift（Decision comment 7838713479）：這些在 Swift 裡可以用 unit test 釘住，而且這個生態系的新程式用 Swift 寫。`--print-tcc-path` 與它的規格不變。

## Proposed Solution

- `--check-installs` 優先於其他 onboarding 旗標。它找出 Claude Code（`~/bin/CheAppleMailMCP`，最後一段用 `lstat`，不能是 symlink）與每個 Claude Desktop extension（逐項檢查名稱、位置、manifest、二進位檔的解析位置），區分不存在與讀不到。
- 每個安裝在解析時以 `lstat` 讀取 identity（device、inode、大小、秒與奈秒的修改與變更時間），讀取失敗就是錯誤；執行前重新解析，路徑與 identity 一樣才執行。
- 執行中的二進位檔在 process 內回報自己；其他安裝各執行一次 `--version --print-tcc-path`：6.0.0 以前的版本只印版本號（它們先處理 `--version`），新版印報告。
- Supervisor 用 `posix_spawn` 與 `POSIX_SPAWN_SETPGROUP`，stdin 是 `/dev/null`，stdout 與 stderr 寫進新檔、寫入時限制 64 KiB，期限用 monotonic clock 在 spawn 前算好，leader 結束、逾時、收到 INT／TERM／HUP 時殺掉整個 group。
- 報告依 `PermissionReport` 自己能產生的狀態與代碼組合檢查；JSON 的字串跳脫控制字元與 U+0085、U+2028、U+2029。`--print-tcc-path` 的 `Binary:` 行也跳脫控制字元。
- `plugin/commands/check-tcc.md` 改成一個呼叫與畫表的規則；Perl recipe 與它的 Python 測試移除。

## Non-Goals

- 最後一次檢查到 `posix_spawn` 之間的空窗不消除：macOS 不能執行已開啟的 file descriptor，複製出來執行會讓 TCC 判定的對象變成另一個路徑。
- 用 `setsid` 脫離 process group 的程序不會被殺。
- Mail 關著的情況仍不實跑（#819）。

## Impact

- Affected specs: `permission-check`（移除 1 條、新增 3 條 requirement）
- Affected code: `Sources/CheAppleMailMCP/RunMode.swift`、`Sources/CheAppleMailMCP/main.swift`、`Sources/CheAppleMailMCP/PermissionReport.swift`、`Sources/CheAppleMailMCP/InstallCheck/`（新）、`Tests/CheAppleMailMCPTests/InstallCheckTests.swift`（新）、`Tests/CheAppleMailMCPTests/RunModeTests.swift`、`Tests/CheAppleMailMCPTests/PermissionReportTests.swift`、`plugin/commands/check-tcc.md`、`plugin/tests/test-check-tcc-command.py`、`README.md`、`CHANGELOG.md`、`plugin/CHANGELOG.md`、`plugin/README.md`
