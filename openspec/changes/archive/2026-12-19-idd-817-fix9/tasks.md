## 1. 再確認與監督程式（The binary checks every install with --check-installs）

- [x] 1.1 （The binary checks every install with --check-installs）`stillTheSame` 另檢查執行用的路徑名：`realpath` 等於路徑、依路徑讀到的身分相同；測試 hook `afterServerOpened`
- [x] 1.2 再確認移到鎖外，鎖內只剩期限與 `posix_spawn`；結束狀態取自 `waitid` 的觀察；capture 的每個移除各自嘗試

## 2. 指令與測試（The plugin command renders the binary's install check）

- [x] 2.1 （The plugin command renders the binary's install check）`sysread`；只接受帶齊三個欄位的 JSON；檔案系統字串放進行內程式碼
- [x] 2.2 測試：錨定的 `pkill`、引號；更正 `grep -F` 的註解

## 3. Example 的測試

- [x] 3.1 Example「A server folder replaced after it is opened is not run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
- [x] 3.2 Example「A looser limit is restored after the run」的測試，在 Tests/CheAppleMailMCPTests/InstallCheckTests.swift
