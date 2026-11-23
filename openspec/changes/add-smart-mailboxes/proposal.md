## Why

使用者在 Mail 裡用智慧型信箱整理信件，但這個 MCP 完全看不到它們：Envelope Index 沒有智慧型信箱的資料列，`list_mailboxes` 不會列出，AppleScript 字典裡也沒有智慧型信箱的物件，所以沒有工具能列出、查看或設定（#763）。

## What Changes

- 新增 `list_smart_mailboxes`：直接讀 `~/Library/Mail/V*/MailData/SyncedSmartMailboxes.plist`，列出每個智慧型信箱的 ID、名稱、條件的組合方式（全部／任一項）、兩個納入選項（已傳送、垃圾桶）與條件清單。
- 新增 `list_smart_mailbox_messages`：列出某個智慧型信箱裡的信。條件都能翻成 Envelope Index 查詢時，由 SQLite 求值；有任何條件翻不出來時，改由 Mail 求值（在側邊欄選中該智慧型信箱、讀 message viewer 的 `visible messages`）。結果標明用了哪一條路與原因。
- 新增 `create_smart_mailbox` 與 `update_smart_mailbox`：模擬在 Mail.app 裡編輯，不必先結束 Mail。條件與比較方式用名稱選，名稱在執行時取自 Mail 自己的 `SmartMailboxCriterionView.loctable`。按「好」之前先比對選到的值，按完之後讀回 plist 驗證。修改採整組取代。
- 第一版支援 9 種條件：寄件人、任一收件人、標題、整份郵件、收件日期、最近一次檢視的日期、旗標、已讀／未讀、包含附件。其餘條件在新增與修改時具名拒絕。
- `.claude/rules/r-must-direct-db.md`：把 `list_smart_mailboxes` 加進 R 清單；把 `list_smart_mailbox_messages` 的 Mail 求值後備路徑列為 sanctioned exception。

## Capabilities

### New Capabilities

- `smart-mailboxes`: 智慧型信箱的列出、列出其中的信、新增與修改，包括條件的資料模型、支援的條件封閉清單、介面語言判斷、寫入前比對與寫入後讀回驗證。

### Modified Capabilities

(none)

## Impact

- Affected specs: `smart-mailboxes`（新增）
- Affected code:
  - `Sources/MailSQLite/SmartMailboxStore.swift`（新增：plist 讀取與條件模型）
  - `Sources/MailSQLite/SmartMailboxQuery.swift`（新增：條件翻成 Envelope Index 查詢）
  - `Sources/CheAppleMailMCP/SmartMailboxLocalization.swift`（新增：讀 Mail 的 loctable、判斷介面語言）
  - `Sources/CheAppleMailMCP/AppleScript/SmartMailboxScriptBuilder.swift`（新增：System Events 操作編輯視窗與側邊欄）
  - `Sources/CheAppleMailMCP/Server.swift`（四個工具的定義與 dispatch）
  - `Sources/CheAppleMailMCP/ToolAccess.swift`（存取等級）
  - `README.md`（工具表與 Performance & Storage 表）
  - `.claude/rules/r-must-direct-db.md`
  - `Tests/MailSQLiteTests/`、`Tests/CheAppleMailMCPTests/`（新增測試）
- 權限：讀取需要 Full Disk Access（與其他 SQLite 讀取相同）；寫入與 Mail 求值後備需要 Accessibility 與 Automation。
- 使用者可見的副作用：寫入會把 Mail 帶到前景並開啟編輯視窗；修改會同步到同一 iCloud 帳號的其他裝置。
