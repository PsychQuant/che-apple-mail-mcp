## 1. 以描述元讀安裝（The binary checks every install with --check-installs）

- [x] 1.1 （The binary checks every install with --check-installs）extension 資料夾、`server`、二進位檔以不跟隨 link 的描述元讀身分；`server` 或二進位檔是 symlink 不執行；`~/bin` 以資料夾描述元讀
- [x] 1.2 `readdir` 出錯仍檢查已讀到的項目；掃描每次只讀剩下的額度

## 2. 監督程式

- [x] 2.1 輪詢在鎖內，失去子程序時同一段收回 group；dispatch source 註冊完成才忽略訊號
- [x] 2.2 身分再確認與期限在鎖內、緊接 `posix_spawn` 之前；capture 檔或資料夾移除失敗就不執行

## 3. 指令與測試（The plugin command renders the binary's install check）

- [x] 3.1 （The plugin command renders the binary's install check）perl 掃描開啟的檔案，最多 512 MB、30 秒、跨讀取邊界；`[not-determined]` 先在失敗的伺服器上確認
- [x] 3.2 測試：setup 失敗 throw；fixture 單一 sleeper 與唯一命令列的 teardown；讀取狀態時換檔；alarm 等 helper 就緒；繼承的 alarm 另測

## 4. Example 的測試

- [x] 4.1 Example「An alarm kills the supervised group」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.2 Example「An inherited alarm ends the check with status 130」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.3 Example「A running binary replaced while its readings are taken is reported as changed」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.4 Example「A symlinked server folder is not run, even inside the extension」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.5 Example「The command finds the marker across a read boundary」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 4.6 Example「A binary resolving outside the extension is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
