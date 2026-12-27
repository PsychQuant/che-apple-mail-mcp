## Summary

歸檔登錄表與分派的兩支助手由 Python 改成 Swift，成為伺服器執行檔的 `--archive-registry` 與 `--archive-distribution`；外掛經 `mail-tool.sh` 呼叫它們。

## Motivation

#900：這個 repo 的 Python 全部改成 Swift。這兩支會寫使用者的歸檔資料夾，而且 Python 版的行為隨版本不同：#884 第二輪審查有幾項缺陷出在各版 Python 判斷讀不到的資料夾時做法不一。

## Proposed Solution

- 模組 `Sources/ArchiveTree`。每一次詢問檔案系統都看錯誤碼，「不在」與「無法判斷」分開。
- 鍵、檔名與 Message-ID 逐位元組比較，不用 Swift 預設的等價比較：兩個只差重音寫法的 Message-ID 是兩封信。
- 日誌與 index 的寫法與 Python 版逐位元組相同，所以 Python 版停在半路的工作可以由新版接手。
- 指令檔預先核准的範圍：`/archive-mail-registry` 由任何 `python3` 程式縮小成這兩個工具，另外兩個指令各加上自己用到的工具。

與 Python 版的差別：

1. index 有無法編碼的鍵時一律是 `index-bad-entry`；重複的那一種以前是 `index-not-json`。
2. 錯誤訊息的文字不同；代碼、欄位與結束碼相同。參數寫錯的結束碼是 64，以前是 2。
3. 管道不會被打開等待，階段暫存區與日誌也一樣。

## Non-Goals

- 指令檔裡的 Python recipe 與它們的測試（同一張 issue 的後續 PR）。

## Impact

- Affected specs: archive-mail-tree-scope
- Affected code: Sources/ArchiveTree、Sources/CheAppleMailMCP（RunMode、main、OwnGrants）、plugin/commands/archive-mail.md、archive-mail-tree.md、archive-mail-registry.md
