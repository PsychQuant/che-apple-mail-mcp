## Summary

修正 #817 第 4 輪 verify（第二次 `/idd-all` run 的第 2 輪）找到的問題：每次執行前在子程序裡重新解析安裝位置並比對檔案，supervisor 的訊號與結果分開，報告的值逐項檢查。

## Motivation

第 4 輪 verify 判 FAIL：1 項 Blocking、10 項 In-scope fix。Blocking 是 identity 比對會跟著 symlink：二進位檔被搬到 extension 外面、原位置留下 symlink 時，四個欄位仍一樣，報告就會執行 extension 外面的檔案。其餘是取消時的競賽、報告的值、搜尋中斷、輸出的格式、mtime 精度、逾時與結束碼混在一起，以及 `needs-update` 的說法。

## Proposed Solution

- 每次執行前，在 fork 出來的子程序裡、exec 之前，用同樣的規則重新解析安裝位置；路徑相同、`lstat` 的 device、inode、大小、精確的修改與變更時間都相同才執行。
- fork 與建立 process group 的期間擋住 INT、TERM、HUP；父子兩邊都設定 group；子程序的失敗經 close-on-exec 的 pipe 回報。
- 逾時與結束碼分開；已回收的 leader 不再用 PID 送訊號。
- 報告只接受允許的狀態與代碼組合，每列一次、在自己的段落；印出 `result:` 行給表格用，原始輸出加前綴，控制字元轉義。
- 解析不了的項目回報後繼續看其他項目；先確認資料夾在 extensions 資料夾底下才讀 manifest。
- `needs-update` 的說法分開 Claude Code 的版本釘選與 Claude Desktop 另外安裝的 `.mcpb`。

## Non-Goals

- 最後一次檢查到 exec 之間仍有極短的時間差；macOS 不能執行已開啟的 file descriptor，複製出來執行又會讓 TCC 判定的對象變成另一個路徑。
- `ulimit -f 64` 不改：在 macOS 的 `/bin/sh` 量到單位是 1024 bytes（`ulimit -f 1` 寫入 2000 bytes 時，檔案停在 1024 bytes），也就是 64 KiB；加了 48 KiB 與 80 KiB 的測試釘住。

## Impact

- Affected specs: `permission-check`（修改 1 條 requirement）
- Affected code: `plugin/commands/check-tcc.md`、`plugin/tests/test-check-tcc-command.py`、`README.md`、`plugin/CHANGELOG.md`
