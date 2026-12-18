## 1. 執行前的證據（The binary checks every install with --check-installs）

- [x] 1.1 （The binary checks every install with --check-installs）InstallCapability：編進標記字串，以 fstat 確認是找到的那個檔後掃描；沒有標記回報 needs-update、讀不了回報 not-run
- [x] 1.2 DeclaredVersion：manifest 的值照原樣、sidecar 只去頭尾空白與一個 v，整個檔讀完；只用來顯示
- [x] 1.3 執行中的二進位檔只有在啟動時讀到的身分與找到的相同時才在程序內回報，否則 changed
- [x] 1.4 報告解析：代碼還原成 probe，狀態與路徑必須與決策表一致，unknown 代碼要是標準寫法；版本取自報告第一行
- [x] 1.5 `realpath` 成功而 `stat` 失敗算搜尋失敗

## 2. 監督程式

- [x] 2.1 收子程序前先收回 group 號；waitid 失去子程序時不送訊號、回報失敗
- [x] 2.2 沒有子程序在啟動時，五個訊號直接以 130 結束；啟動中收到的等 group 公開後處理；其他訊號維持預設
- [x] 2.3 身分檢查之後再看期限，過期就不啟動
- [x] 2.4 輸出改用已 unlink、父程序持有的描述元；設不了上限就不執行；保留更嚴的上限

## 3. Plugin 指令與文件（The plugin command renders the binary's install check）

- [x] 3.1 （The plugin command renders the binary's install check）指令以 grep -F 找標記，找到才執行；不用版本檔
- [x] 3.2 檔案系統來的字串照 JSON 寫法顯示並跳脫表格符號；Desktop 沒找到的判斷；改正第 44 行的過度宣稱
- [x] 3.3 README.md、CHANGELOG.md、plugin/CHANGELOG.md、plugin/README.md 改寫

## 4. Example 的測試

- [x] 4.1 Example「A newer declaration beside a binary without the marker is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.2 Example「A binary with the marker is run whatever it declares」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.3 Example「A declared version is parsed strictly」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.4 Example「A new binary's report is read」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.5 Example「A path that the grants cannot give is a failed run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.6 Example「An outer alarm kills the supervised group」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.7 Example「Output past 64 KiB is cut」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.8 Example「A stricter inherited limit is kept」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.9 Example「A precheck that outlives the deadline starts nothing」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.10 Example「The capture leaves nothing on disk」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.11 Example「A replaced running binary is reported as changed」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.12 Example「The command does not run a binary without the marker」的測試，在 plugin/tests/test-check-tcc-command.py
