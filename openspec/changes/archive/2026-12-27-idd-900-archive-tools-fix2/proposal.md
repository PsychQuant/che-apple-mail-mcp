## Summary

修正歸檔工具第二輪審查找到的缺陷。

## Motivation

PR #885 的第二輪審查：複製附件可能花數分鐘，這段期間被略過的目標修好，計畫沒有過期，同一封信可能再歸檔一次；同一批的兩個路徑相撞時，工作停在半路、續跑也過不去；去重的掃描會把別的目標的附件當成已歸檔的信。

## Proposed Solution

- 複製完、寫第一個歸檔檔案之前，再核對一次快照。
- 目的地已經有東西，或一個路徑同時是檔案與資料夾，在寫入前就拒絕。
- 去重掃描排除的資料夾看檔案實際的位置，適用所有目標與連結。
- 日誌讀得了 Python 版寫的更深的內容；附件連結的兩種漏網寫法；`ı` 與 `i` 是兩個檔名；`stage_root` 可以是相對路徑，不能含控制字元。

## Impact

- Affected specs: archive-mail-tree-scope
- Affected code: Sources/ArchiveTree、plugin/commands/archive-mail-tree.md
