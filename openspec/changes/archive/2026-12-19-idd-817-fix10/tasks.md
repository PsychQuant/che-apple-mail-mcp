## 1. 路徑檢查與家目錄（The binary checks every install with --check-installs）

- [x] 1.1 （The binary checks every install with --check-installs）`stillTheSame` 以 `O_NOFOLLOW_ANY` 開啟執行用的路徑並以 `fstat` 比對身分
- [x] 1.2 `InstallCheck.homeFolder()`：`$HOME` 為絕對路徑時用它，子程序的 `HOME` 也用它
- [x] 1.3 capture 不持鎖、以資料夾描述元建立與刪除、只刪自己建立的檔；期限與 `waitid` 觀察同時取樣

## 2. 指令、文件與測試（The plugin command renders the binary's install check）

- [x] 2.1 （The plugin command renders the binary's install check）表格字串連同 JSON 引號放進行內程式碼；CHANGELOG 措辭
- [x] 2.2 測試：`isDirectlyInside`、JSON 解碼值、權限與 64 KiB 測試的前提

## 3. Example 的測試

- [x] 3.1 Example「A server folder replaced by a link to the moved original is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.2 Example「The home is the one the wrapper uses」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.3 Example「Paths are compared as bytes」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
