## Summary

修正歸檔工具第五輪審查找到的缺陷。

## Motivation

PR #885 的第五輪審查：目的地只在加入每個檔案時檢查。複製要花幾分鐘，期間被占用的位置要到根目標寫入之後才發現，工作停在一半，也擋住下一次執行。

## Proposed Solution

- 全部複製完、日誌記成 prepared 之前，把每個目的地再檢查一次。
- 檔名超過磁碟上限時在寫入前拒絕。
- 被略過的目標的 `threads.json` 也不能變成資料夾。
- 指向輸出資料夾之外的連結，即使那裡看不到，也回報 `index-path-outside`。
- 搜尋期間登錄表改了，就從快照重來。

## Impact

- Affected specs: archive-mail-tree-scope
- Affected code: Sources/ArchiveTree、plugin/commands/archive-mail-tree.md
