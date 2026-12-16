## 1. 測試先行（RED）

- [x] 1.1 對照表加上第 1 輪 verify 的反例列。驗證：實作前這些列失敗。
- [x] 1.2 `spec-example: imap-mime-drafts / Bodies without visible text` 的測試。

## 2. 實作（GREEN）

- [x] 2.1 The plain-text alternative leaves out comments and hidden elements — `title` 讀到自己的結束標籤；結束標籤共用引號感知的掃描；隱藏狀態改成堆疊；`svg`／`math` 裡自閉合的原始文字元素沒有內容。
