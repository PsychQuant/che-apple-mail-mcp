## Summary

修正 #817 第 2 輪 verify 找到的問題：`/check-tcc` 的版本檢查、supervisor 收尾、Claude Desktop 路徑的 symlink 與幾處回報的缺口。

## Motivation

第 2 輪 verify 判 FAIL：3 項 Blocking、8 項 In-scope fix，全都在 `/check-tcc` 的 recipe。版本只驗了前 200 bytes 而且接受 `6.1.0-01`；leader 先結束時同一個 process group 的 helper 留著；Claude Desktop 的檢查會跟著 symlink 執行 extension 以外的檔案。

## Proposed Solution

- 版本：讀完整的 `--version` 輸出（最多 32 bytes、恰好一行），只接受沒有前導零的 `x.y.z`，而且比 6.0.0 新；pre-release 與 build 形式一律不接受（實際發布的二進位檔只印 `x.y.z`）。
- Supervisor：leader 結束或到時間都殺掉整個 process group；時間用 monotonic clock；輸出寫入時就限制在 64 KB；每次執行用新的輸出檔。
- Claude Desktop：用會回報錯誤的 `opendir` 列 extensions 資料夾，解析 symlink 之後，只執行實際路徑落在實際 extension 資料夾內的檔案，而那個資料夾要直接位在實際的 extensions 資料夾底下；manifest 的 `name` 用 `JSON::PP` 逐字比對。
- `~/bin/CheAppleMailMCP` 是 symlink 時不執行並回報；extensions 資料夾不存在與到不了分開回報；結束碼 0 但報告不完整算 `run-failed`；下一步表格加上 `granted`。

## Non-Goals

- 用 `setsid` 脫離 process group 的程序不會被殺；它寫的是另一個 session，我們不讀它的輸出。
- Mail 關著時的實跑不在這次範圍：這次 run 依指示不關也不開 Mail，記為沒有實跑，另開追蹤 issue。

## Impact

- Affected specs: `permission-check`（修改 1 條 requirement）
- Affected code: `plugin/commands/check-tcc.md`、`plugin/tests/test-check-tcc-command.py`、`README.md`、`plugin/CHANGELOG.md`、`plugin/README.md`
