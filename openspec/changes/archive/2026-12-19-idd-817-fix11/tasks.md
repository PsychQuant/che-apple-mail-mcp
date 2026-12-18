## 1. 家目錄與 capture（The binary checks every install with --check-installs）

- [x] 1.1 （The binary checks every install with --check-installs）`homeFolder()` 以第一個位元組判斷；capture 以 `openat` 的結果決定要刪的檔；`run(captureBase:)`；註解與 spec 寫明 `posix_spawn` 中斷不了

## 2. 指令（The plugin command renders the binary's install check）

- [x] 2.1 （The plugin command renders the binary's install check）`HOME` 不是絕對路徑時不執行；`binary-missing` 依安裝給復原步驟

## 3. Example 的測試

- [x] 3.1 Example「An extension entry resolving outside the extensions folder is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.2 Example「A relative home runs nothing」的測試，在 plugin/tests/test-check-tcc-command.py
