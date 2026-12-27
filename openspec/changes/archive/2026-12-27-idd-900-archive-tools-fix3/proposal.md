## Summary

修正歸檔工具第三輪審查找到的缺陷。

## Motivation

PR #885 的第三輪審查：計畫的最後一次核對離第一次寫檔還有一段時間，也沒有重看被略過的目標列了哪些信；目的地的上層路徑被檔案擋住時，根目標已經寫入才失敗。

## Proposed Solution

- 最後一次核對移到日誌寫好之後、第一個歸檔檔案之前：重讀登錄表、快照，並重新檢查每一封要寫的信。不符就撤掉這個工作，什麼都沒寫。
- 路徑的上層不是資料夾，或檔案會占用 `threads.json`，在寫入前拒絕。
- 計畫過期後對新計畫再預覽一次；refinement 用去重之前的聯集。

## Impact

- Affected specs: archive-mail-tree-scope
- Affected code: Sources/ArchiveTree、plugin/commands/archive-mail-tree.md
