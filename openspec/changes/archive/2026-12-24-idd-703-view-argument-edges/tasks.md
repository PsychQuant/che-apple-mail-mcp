## 1. 測試先行（RED）

- [x] 1.1 View reads its arguments from ARGS_RAW only：`plugin/tests/test-command-placeholders.py` 加上空的第二個 token、兩個值與預設目錄、CR、四個分隔符、可執行 payload 的測試
- [x] 1.2 The argument guard counts backslashes：`/archive-mail` 的 guard 改用 `unescaped_arguments`，並對植入的反斜線行執行 guard 本身

## 2. 實作（GREEN）

- [x] 2.1 `plugin/commands/archive-mail-view.md` 的 recipe、規則 4、快速路徑、Usage 與狀態表
- [x] 2.2 `openspec/specs/archive-mail-view-arguments/spec.md`
