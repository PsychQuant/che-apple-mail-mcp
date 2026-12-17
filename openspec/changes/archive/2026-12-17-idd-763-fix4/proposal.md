## Problem

#763 第四輪 verify（PR #803）回報 5 項 Blocking、12 項 In-scope fix，每一項都對應到規格的一句條文。

## Root Cause

- 列信：角色解析在快照之後又重查一次 ROWID，與最後核對的 URL 不是同一次讀取。
- 編輯器驅動：按「新增檢視視窗」前第二次檢查的結果沒有被使用；時限檢查在最後兩次讀取之前；側邊欄檢查與選取各讀一次；popup 選單項目沒有讀啟用狀態；選單關閉、checkbox 狀態與控制項現值仍有「讀不到當成沒有」的地方。
- 其他：讀回接受逾時後才回來的讀取；專用連線開不了時回一般錯誤；多個 wrapper 被合併；四個測試標記與情境不符。

## Proposed Solution

逐項修正，並把維護者同意延後的五項（#807–#811）與兩項已接受的行為寫進「本版接受的限制」。

## Non-Goals

- #804 到 #811 另案處理。
- 不新增刪除功能，不直接寫入 plist 或 Envelope Index。

## Success Criteria

- 每一項修正都有規格條文；有測試的項目，測試先失敗。
- `swift test` 兩個 bundle 全數通過；實機建立與修改各一次為 `verified: true`。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Sources/MailSQLite/SmartMailboxModel.swift`、`SmartMailboxQuery.swift`、`SmartMailboxReadback.swift`；`Sources/CheAppleMailMCP/SmartMailboxEditorDriver.swift`、`SmartMailboxMessages.swift`
