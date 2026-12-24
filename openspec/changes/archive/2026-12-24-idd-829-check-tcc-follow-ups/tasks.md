## 1. 指令（The plugin command renders the binary's install check）

- [x] 1.1 （The plugin command renders the binary's install check）`SIGALRM` 還原成預設並解除封鎖；`not-run` 與它的下一步；120 秒的限制；開頭的說法

## 2. Example 的測試

- [x] 2.1 Example「A path that is not a regular file is not called missing」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 2.2 Example「An inherited SIGALRM state does not switch off the scan's limit」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 2.3 Example「The limit on the check is armed before the exec」的測試，在 plugin/tests/test-check-tcc-command.py

## 3. 實機確認

- [ ] 3.1 在 macOS 上以真的 `~/bin/CheAppleMailMCP` 跑一次 `/check-tcc`，並跑一次 plugin/tests/test-check-tcc-command.py
