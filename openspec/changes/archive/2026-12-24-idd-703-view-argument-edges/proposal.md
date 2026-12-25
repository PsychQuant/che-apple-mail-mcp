## Why

#651 的兩輪驗證留下幾列沒有處理（#703）：`/archive-mail-view` 的第二個 token 是空字串時，`archive_dir` 變成空字串；資料檔以文字模式讀入，引號內的 CR 會被改成 LF；規格把快速路徑的分隔符寫成「ASCII whitespace」，把停止寫成「no file written」，兩句都比實際做的寬。

## What Changes

- 有第二個 token 而它是空字串或只有空白時，recipe 回 `empty-archive-dir`，Step 1 停止並報 `bad-arguments`。
- recipe 多一個純函式 `view_arguments`，直接給出 `thread_query` 與 `archive_dir`（沒有第二個 token 才用預設目錄，第三個以後忽略）；命令列輸出多這兩個欄位，`tokens` 與 `error` 保留。沒有 token 時 `error` 是 `missing-thread-query`。
- 資料檔以 `newline=""` 讀入。
- 規格寫明快速路徑只依空格、tab、CR、LF 切開，以及停止時不寫的是歸檔檔案與索引。Example 表補上全形空白一列，`key ""` 一列改為 `empty-archive-dir`。

## Non-Goals

- 只有 U+200B 或 U+FEFF 的第一個 token 要不要停止：需要先定義拒絕的字元集合，留給維護者。
- 不新增 status，不改 Step 2 到 Step 6。

ASSUMPTION: `key ""` 選擇停止，不選預設目錄。停止不讀不寫任何歸檔，也與第一個 token 為空時的處理相同；改用預設目錄則可能在使用者沒指名的歸檔裡搬移 legacy 索引並寫出視圖。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `archive-mail-view-arguments`: 第一條 requirement 的空的第二個 token、分隔符、行尾與停止時不寫什麼

## Impact

- Affected specs: archive-mail-view-arguments
- Affected code:
  - Modified: plugin/commands/archive-mail-view.md, plugin/tests/test-command-placeholders.py, plugin/tests/test-archive-mail-recipes.py
