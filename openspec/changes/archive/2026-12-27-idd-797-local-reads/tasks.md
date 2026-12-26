## 1. 測試先行

- [x] 1.1 原地改寫、改寫後把修改時間設回、替換、移除都拒絕。驗證：`LocalMailFileTests`
- [x] 1.2 無效設定的啟動不留下狀態檔。驗證：`Path0AccessCoverageTests.testTheExecutableStopsWithStatus2OnAnInvalidAccessSetting`（要在 macOS 上執行）

## 2. 實作

- [x] 2.1 `LocalMailFile.read`：讀完後重新比對
- [x] 2.2 `main.swift`：先檢查設定再寫狀態檔
- [x] 2.3 規格
