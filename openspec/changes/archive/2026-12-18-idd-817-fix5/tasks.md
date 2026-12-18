## 1. 二進位檔的安裝檢查（The binary checks every install with --check-installs）

- [x] 1.1 （The binary checks every install with --check-installs）在 Sources/CheAppleMailMCP/InstallCheck/ 寫 FileIdentity（lstat 身分、realpath）與 InstallLocator（~/bin 的 Claude Code、Desktop extension、宣告的版本、搜尋失敗）
- [x] 1.2 InstallSupervisor：以 posix_spawn 在新的 process group 執行、標準輸入接 /dev/null、RLIMIT_FSIZE 64 KiB、spawn 前算好單調時鐘的期限，結束、逾時與 INT/TERM/HUP 時殺掉整個 group
- [x] 1.3 InstallCheck：宣告版本的閘門、執行中的二進位檔在同一個程序裡回報自己、一次執行的分類、跳脫過的 JSON 輸出
- [x] 1.4 監督程式也處理 SIGALRM 與 SIGQUIT（外層 alarm 在 exec 之後仍在）；JSON 與報告跳脫整段 C0、C1 控制字元
- [x] 1.5 RunMode 的 .checkInstalls 優先於所有 onboarding 旗標；main 的分派；PermissionReport 的 Binary 行跳脫控制字元（The report's binary line carries no control characters）

## 2. Plugin 指令與文件（The plugin command renders the binary's install check）

- [x] 2.1 （The plugin command renders the binary's install check）plugin/commands/check-tcc.md 改為呼叫 ~/bin/CheAppleMailMCP --version --check-installs 並把 JSON 畫成表，移除 Perl 程式
- [x] 2.2 指令先看 ~/bin/.CheAppleMailMCP.version，大於 6.0.0 才執行；plugin/tests/test-check-tcc-command.py 改為測試呼叫區塊與版本閘門
- [x] 2.3 README.md、CHANGELOG.md、plugin/CHANGELOG.md、plugin/README.md 改寫成 --check-installs

## 3. Example 的測試

- [x] 3.1 Example「Check-installs wins over version」的測試，在 Tests/CheAppleMailMCPTests/RunModeTests.swift
- [x] 3.2 Example「An old binary is reported as needing an update」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.3 Example「An install declaring 6.0.0 is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.4 Example「An install without a declared version is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.5 Example「A new binary's report is read」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.6 Example「A contradictory pair is a failed run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.7 Example「A symlinked Claude Code binary is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.8 Example「A binary resolving outside the extension is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.9 Example「A lookalike extension is skipped」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.10 Example「A replaced binary is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.11 Example「An identity read failure is not a match」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.12 Example「A timeout kills the group」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.13 Example「An outer alarm kills the supervised group」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.14 Example「A helper left by an exited leader is killed」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.15 Example「Exit status 124 is an exit status」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.16 Example「Output past 64 KiB is cut」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.17 Example「An unreadable extensions folder is a search failure」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.18 Example「An unsearchable candidate folder is a search failure」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.19 Example「An empty home has no installs」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.20 Example「Line separators are escaped in the JSON」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.21 Example「The running binary reports itself in process」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.22 Example「The command does not run a binary that declares 6.0.0」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 3.23 Example「The command does not run a binary without a version file」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 3.24 Example「The command passes both flags with stdin closed」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 3.25 Example「Command does not preapprove Bash」的測試，在 plugin/tests/test-check-tcc-command.py
- [x] 3.26 Example「A newline in the binary path is escaped」的測試，在 Tests/CheAppleMailMCPTests/PermissionReportTests.swift
