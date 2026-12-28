## 1. 檢查

- [x] 1.1 （Documented plugins are confirmed in their marketplaces）`Readme`、`Marketplace` 與 `InstallCheck.resolve`
- [x] 1.2 （Installation commands are recognized in other forms and refused）`ShellWords` 與 `InstallCommands`
- [x] 1.3 （What cannot be found out never passes）`Download` 與 `ReleaseTool check-install` 的結束碼
- [x] 1.4 （The checkout stands for its own repository only）`--checkout-repo` 與 `--checkout-manifest`；GitHub Actions 改呼叫 `ReleaseTool`
- [x] 1.5 刪除 Python 版之前，以隨機 README 比對兩版的結果

## 2. Example 的測試

- [x] 2.1 Example「A listed plugin」的測試，在 Tools/Tests/ReleaseToolsTests/InstallCheckTests.swift
- [x] 2.2 Example「A plugin that is gone」的測試，在 Tools/Tests/ReleaseToolsTests/InstallCheckTests.swift
- [x] 2.3 Example「A fenced command」的測試，在 Tools/Tests/ReleaseToolsTests/InstallCommandTests.swift
- [x] 2.4 Example「A command in the text」的測試，在 Tools/Tests/ReleaseToolsTests/InstallCommandTests.swift
- [x] 2.5 Example「The words of a command in a sentence」的測試，在 Tools/Tests/ReleaseToolsTests/InstallCommandTests.swift
- [x] 2.6 Example「The exit codes」的測試，在 Tools/Tests/ReleaseToolsTests/InstallCheckTests.swift
- [x] 2.7 Example「A network that fails」的測試，在 Tools/Tests/ReleaseToolsTests/DownloadTests.swift
- [x] 2.8 Example「A coordinated rename」的測試，在 Tools/Tests/ReleaseToolsTests/InstallCheckTests.swift
