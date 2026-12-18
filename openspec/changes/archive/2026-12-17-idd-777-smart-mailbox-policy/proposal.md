## Summary

把 #777 的 Mail 存取策略與 `mailbox-roles.json` 設定的信箱角色，接到 #763 的智慧型信箱工具上。

## Motivation

#777 的分支在 #763 合併之前，自己帶了一份智慧型信箱的唯讀子集（`list_smart_mailboxes`、`list_smart_mailbox_messages`），其中有 #763 沒有的兩項行為：先用設定的角色、`CHE_MAIL_APP_ACCESS=never` 時不問 Mail。#763 合併進 `main` 之後，同兩個工具有了兩套實作。

## Proposed Solution

以 #763 的實作為準，移除 #777 那一份重複的工具檔，把兩項行為移植進 `SmartMailboxMessages`：

- 每個帳號需要的角色先取自 `mailbox-roles.json`，在同一次索引讀取上比對，必須恰好對到一個信箱。
- 設定沒給的角色才問 Mail；`never` 下不問，缺角色就回 `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`。
- 結果多一個 `exclusion_source`（`local`、`configured`、`mail`、`mixed`）。
- `create_smart_mailbox`、`update_smart_mailbox` 歸入需要 Mail 的工具，`never` 下回 `MAIL_APP_DISABLED`。

## Non-Goals

- 不改 #763 的求值、排除與編輯面板行為。
- #777 那一份的「讀取前後比對 mailbox 資料版本」不移植：#763 已在同一個交易裡逐列比對分類過的信箱 URL。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Sources/CheAppleMailMCP/SmartMailboxMessages.swift`、`Server.swift`、`MailAccessPolicy.swift`、`ToolAccess.swift`；移除 `SmartMailboxTools.swift`
