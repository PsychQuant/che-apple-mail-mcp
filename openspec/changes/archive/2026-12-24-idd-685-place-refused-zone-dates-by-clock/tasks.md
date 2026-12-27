## 1. 測試先行（RED）

- [x] 1.1 `ArchiveThreadOrderTests`：`thread order with refused zones` 第 2、3 列兩種輸入順序與檔名決勝；`shapes placed by their written day and clock`、`values that sort last`、`the unreadable list follows the order` 三個 `spec-example`；回信排在原信之後；每封信只算一次位置。驗證：位置與計算次數的測試在實作前失敗，只補斷言的列（決勝、清單順序、排最後的值）在實作前已通過。
- [x] 1.2 `ArchiveThreadOrderSopTests`：rebuild 與 view 的規則、例外與起迄來源。驗證：實作前失敗。

## 2. 實作（GREEN）

- [x] 2.1 A date whose zone cannot be read is placed by its day：日期 recipe 的 `_loose_day_and_clock`、`_thread_position`、`thread_order`、`thread_bounds`。驗證：1.1 通過，`to_ymd` 的既有測試維持綠。
- [x] 2.2 `archive-mail-rebuild-threads.md` 與 `archive-mail-view.md` 的說明。驗證：1.2 通過。
