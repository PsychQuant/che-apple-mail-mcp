## 1. 執行中的二進位檔與路徑（The binary checks every install with --check-installs）

- [x] 1.1 （The binary checks every install with --check-installs）程序內回報後重新解析 `~/bin` 的檔案並比對身分，對不上回報 changed
- [x] 1.2 路徑以位元組比對（parentBytes、isInside、自己的路徑、precheck）；`realpath` 與項目名稱必須是合法 UTF-8
- [x] 1.3 `~/bin` 或 extensions 資料夾是解析不了的 symlink 時算搜尋失敗

## 2. 監督程式

- [x] 2.1 五個訊號由 dispatch source 送到一個序列 queue，處理時取得與監督程式共用的鎖；capture 建立、spawn 與公開、殺 group 與收回都在鎖內；處理在讀取啟動身分之前裝好
- [x] 2.2 期限先於結束判斷；標記掃描限制實際讀到的位元組；capture 描述元放到 3 以上

## 3. 解析、指令與文件（The plugin command renders the binary's install check）

- [x] 3.1 報告的段落標題只能出現一次；sidecar 去頭尾空白含 VT、FF
- [x] 3.2 （The plugin command renders the binary's install check）指令的 grep 有 512 MB 與 30 秒上限；CHANGELOG 與 plugin/CHANGELOG 補述
- [x] 3.3 （The binary prints a combined permission report）spec 情境「Unrelated flags keep the server」排除兩個新旗標

## 4. Example 的測試

- [x] 4.1 Example「A closed standard input does not take the capture」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.2 Example「A dangling search root is a search failure」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.3 Example「Paths are compared as bytes」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.4 Example「A name that is not UTF-8 is not decoded」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.5 Example「A repeated section header is a failed run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.6 Example「The marker is found across a read boundary」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.7 Example「A running binary replaced while another install runs is reported as changed」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 4.8 Example「The command passes both flags with stdin closed」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 4.9 Example「Direct-transport command keeps its rule」的測試，在 Tests/CheAppleMailMCPTests/RunModeTests.swift
