## Summary

修正歸檔工具第四輪審查找到的缺陷。

## Motivation

PR #885 的第四輪審查：第三輪的修正先把日誌記成 prepared 才做最後一次核對，在兩者之間中斷時，續跑會跳過核對而寫入過期的計畫。

## Proposed Solution

- 最後一次核對移到日誌記成 prepared 之前。核對之前中斷的工作只會被清掉，不會續跑。
- 核對也包括登錄的連結指到哪裡，以及被略過的目標列出的信有沒有增減。
- 附件不能占用 `threads.json` 的位置，也不能把它變成資料夾。

## Impact

- Affected specs: archive-mail-tree-scope
- Affected code: Sources/ArchiveTree
