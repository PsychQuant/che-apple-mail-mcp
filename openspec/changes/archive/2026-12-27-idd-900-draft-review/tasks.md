## 1. 工具

- [x] 1.1 （The plugin runs a tool of the server binary only when the binary has it）`plugin/scripts/mail-tool.sh`
- [x] 1.2 `Sources/DraftReview` 與執行檔的 `--draft-review`；更新 change `draft-render-review`
- [x] 1.3 `/review-draft-render` 改呼叫 `mail-tool.sh`，預先核准的範圍縮小
- [x] 1.4 刪除 Python 版之前，以隨機信件比對兩版的結果

## 2. Example 的測試

- [x] 2.1 Example「No binary, or one of an earlier version」的測試，在 plugin/tests/test-mail-tool.sh
- [x] 2.2 Example「A path that is no plain file」的測試，在 plugin/tests/test-mail-tool.sh
- [x] 2.3 Example「Arguments and status」的測試，在 plugin/tests/test-mail-tool.sh
