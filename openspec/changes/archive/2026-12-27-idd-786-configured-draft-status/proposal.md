## Why

用 `mailbox-roles.json` 指定草稿匣之後，`list_drafts` 回傳該信箱所有未刪除的列，沒有說明哪些不是草稿（#786）。設定指到的信箱裡有其他信時，結果會被當成草稿清單使用。

## What Changes

- 設定角色的 `list_drafts` 每一列多一個 `is_draft`：`true`、`false`，或無法確認時為 `null`，與 `list_emails` 同一個判定。
- 不因為這個值省略任何一列。
- 工具說明與 README 寫明：這是該信箱的全部未刪除信件，不是已核實的草稿清單。

## Decisions

不採用「只回傳是草稿的列」。同步下來的草稿可能沒有任何草稿證據（type 0、沒有草稿 flag）；信箱名稱在已知清單內時狀態是 `null`，不在清單內（例如越南文的草稿匣名稱）時是 `false`。只要依狀態過濾，就會漏掉這種草稿，而漏掉的列呼叫端看不到。標示出來，呼叫端可以自己排除。

## Non-Goals

- 不改變草稿狀態的判定規則與草稿匣名稱清單（`per-message-draft-status`）。
- 未設定角色時，`list_drafts` 照舊問 Mail，列的內容不變。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `local-mail-readers`: 設定角色的草稿清單的內容與 `is_draft`。

## Impact

- `Sources/MailSQLite/SmartMailboxIndex.swift`、`Sources/CheAppleMailMCP/LocalMailboxRoles.swift`、`Server.swift` 的工具說明、`mcpb/manifest.json`、兩份 README 與測試。
- 只增加一個欄位，既有欄位與列的順序不變。
