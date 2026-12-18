## Summary

修正 #817 第 3 輪 verify（第二次 `/idd-all` run 的第 1 輪）找到的問題：`/check-tcc` 的 recipe 改成一支 Perl 程式，檢查過的路徑原樣拿去執行。

## Motivation

第 3 輪 verify 判 FAIL：1 項 Blocking、10 項 In-scope fix。Blocking 是 Bash 的 command substitution 會拿掉解析後路徑結尾的換行，執行的檔案可能不是通過檢查的那一個。其餘是 supervisor 的時限與取消、搜尋錯誤、manifest 的讀法、報告的完整性檢查、兩次執行之間二進位檔被換掉，以及版本閘門只看 stdout。

## Proposed Solution

- 整段 locate-and-run 改成一支 Perl 程式，路徑與狀態不經過 shell。
- 時限是硬上限：時限之後才結束的執行算逾時；kill 之後不阻塞等待；INT、TERM、HUP 會殺掉被監督的 process group。
- `readdir` 的錯誤、無法搜尋的 extensions 資料夾或項目都算 `search-failed`；後綴檢查用列出的項目名稱。
- `manifest.json` 以 non-blocking 開啟，必須是一般檔案，最多讀 64 KB。
- 報告只看 stdout，每列授權要有狀態與代碼，每列路徑要有可用性。
- 每次執行前比對二進位檔的 device、inode、大小與修改時間，變了就不執行報告。
- 版本閘門也要求 stderr 是空的；通過的版本在執行報告前印出；說明文字分開「已知舊版」與「無法確認是否支援」。

## Non-Goals

- 比對 identity 與 exec 之間仍有極短的時間差，這裡不消除；目的是發現更新造成的替換，不是防止刻意的競賽。
- Mail 關著的情況仍不實跑，見 #819。

## Impact

- Affected specs: `permission-check`（修改 1 條 requirement）
- Affected code: `plugin/commands/check-tcc.md`、`plugin/tests/test-check-tcc-command.py`、`README.md`、`plugin/CHANGELOG.md`、`plugin/README.md`
