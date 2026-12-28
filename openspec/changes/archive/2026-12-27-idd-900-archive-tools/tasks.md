## 1. 工具

- [x] 1.1 （The archive helpers are tools of the server binary）`Sources/ArchiveTree` 與執行檔的兩個旗標
- [x] 1.2 （An unreadable target is left out together with its mail、The executor refuses a plan whose skipped targets changed、One unreadable target does not hide the others）行為不變，規格改寫工具的名稱
- [x] 1.3 三個指令改呼叫 `mail-tool.sh`，預先核准的範圍跟著改
- [x] 1.4 刪除 Python 版之前，以隨機的登錄表、計畫與分派工作比對兩版，包括兩版互相接手中斷的工作

## 2. Example 的測試

- [x] 2.1 Example「planned actions with target A skipped」的測試，在 Tests/ArchiveTreeTests/RegistryTests.swift
