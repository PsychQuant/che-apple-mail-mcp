## Problem

#763 第二輪 verify（PR #803）回報 17 項 Blocking、8 項 In-scope fix。第一輪修的是各列指出的單一情況，同一類的其他位置沒有一起處理，所以第二輪又找到同類的缺口。

## Root Cause

四類缺陷各自還有未處理的位置：

- plist 解析寬鬆：排除條件與 wrapper 只看 `Header`；`as? Int` 與 `as? Bool` 會互相接受 plist 的布林與數字；store 會略過讀不懂的項目與重複的 id。
- 兩次讀取之間的狀態改變：列信的分頁與計數是兩個查詢，分類只記 ROWID；建立回 pending 之後，後到的寫入會被下一次同名的建立認成自己的。
- AX 讀不到被當成沒有：面板靠識別碼尋找、「沒有 viewer」沒有實際讀到就開新視窗、控制項的 role 與標題讀不到就跳過、區段的展開狀態讀不到就當成收合。
- 規格與程式不一致：`create_smart_mailbox` 放行 `id: null`；不可求值時只報條件不報形狀；帳號清單的適用範圍沒有寫清楚；空白的文字值。

## Proposed Solution

按類別修正並寫進規格；做不到完全保證的地方（視窗是誰開的、另一個行程的寫入）在規格裡寫明限制。

## Non-Goals

- #804（排隊中被取消的呼叫）、#805（Unicode 等價性）、#806（牆上時鐘）另案處理。
- 不新增刪除功能，不直接寫入 plist 或 Envelope Index。

## Success Criteria

- 每一項修正都有規格條文，以及先在 `ac0cbb6` 上失敗的測試。
- `swift test` 兩個 bundle 全數通過；實機建立與修改各一次為 `verified: true`。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Sources/MailSQLite/SmartMailboxModel.swift`、`SmartMailboxStore.swift`、`SmartMailboxQuery.swift`；`Sources/CheAppleMailMCP/SmartMailboxEditor.swift`、`SmartMailboxEditorDriver.swift`、`SmartMailboxEditorResult.swift`、`SmartMailboxLocalization.swift`、`SmartMailboxMessages.swift`、`Server.swift`；`mcpb/manifest.json`
