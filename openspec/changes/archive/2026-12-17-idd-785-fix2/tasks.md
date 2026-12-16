## 1. 測試先行（RED）

- [x] 1.1 對照表換掉 `svg` 那一列並加上四列。驗證：實作前失敗。
- [x] 1.2 寄件帳號無效而且 HTML 沒有可見文字時，回報的是寄件帳號。

## 2. 實作（GREEN）

- [x] 2.1 The plain-text alternative leaves out comments and hidden elements — 拿掉自閉合特例；標籤名稱的結尾；`<body>` 結束 `head` 的隱藏；檢查順序。
