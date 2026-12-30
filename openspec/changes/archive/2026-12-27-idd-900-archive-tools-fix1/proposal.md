## Summary

修正歸檔工具 Swift 版第一輪審查找到的缺陷，並補上整棵樹執行的四處規則。

## Motivation

PR #885 的審查：登錄檔是斷掉的連結時，`match` 回答沒有登錄，歸檔就繞過整棵樹的去重；讀不到的設定檔與 index 沒有列在 `list`；搜尋期間修好的目標沒有搜尋過，卻被當成已涵蓋。

## Proposed Solution

- `match` 只有在登錄檔那個名字什麼都沒有時才回答沒有登錄。
- `list`、`validate` 與快照都檢查檔案能不能讀、index 的資料夾能不能列出。
- 日誌讀得回與 index 一樣深的內容；同一批裡只差大小寫或重音寫法的檔名拒絕；附件的另一種連結寫法也包含分行的參照。
- 指令檔：plan 略過的目標與快照不同時重來；還沒有 plan 時怎麼報告；帶 filter 時根目標的中轉不算另一個目的地；`/archive-mail-tree` 不收旗標（#665），規格原本寫的是照常預覽。

## Impact

- Affected specs: archive-mail-tree-scope
- Affected code: Sources/ArchiveTree、plugin/commands/archive-mail-tree.md、archive-mail-registry.md
