## Why

附件已在 Mail 的本機快取，但檔名被 Mail 解壞（`?`、U+FFFD、多出空白）時，`list_attachments` 回 `not_downloaded`，`save_attachment` 也存不下來（#773）。依檔名找不到；#183 依 part 目錄找的做法要先用同一個檔名在 Envelope Index 查到 `attachment_id`，那一列的檔名也壞掉時就用不上。

## What Changes

- 依檔名與依索引都找不到時，改用附件在 MIME 結構裡的編號找目錄。
- 編號之外還要檔名對得上：目錄裡唯一的檔名必須是這個附件檔名的損壞寫法，而且不可能是別的附件的。任何一項不成立就維持原來的回答。
- 列表、批次列表、存檔與匯出用同一個判斷，也都看同一份索引內容。批次列表與匯出原本不看索引，現在會看，所以 #183 依 part 目錄的找法在這兩處也有效。索引讀不到時不用編號。
- 檔名與數量由寄件者決定，所以比對的步數只隨檔名長度成長，超過 500 個附件的信不用這個找法。

ASSUMPTION: 目錄名等於 MIME 編號，實機只看過單層編號（#183 的 `2`、`3`）。巢狀編號（`1.2`）沒有實機紀錄。假設不成立時找不到目錄或檔名對不上，回答與現在相同。

## Non-Goals

- 不從 Mail 取原始信件來補附件（#773 第二個案例的建議，要經過 Mail）。
- 不改 `list_attachments` 列出的檔名（#518）。
- 有歧義時不猜，也不改 `not_downloaded` 這個原因字串。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `emlx-parser`: 新增「Damaged attachment names in the local cache」。
- `sqlite-query-engine`: `savable` 的說明加上這個找法。

## Impact

- `Sources/MailSQLite/` 的 `AttachmentExtractor.swift`、`AttachmentPartIds.swift`、`DamagedNameMatcher.swift`、`MIMEParser.swift` 與測試；`Sources/CheAppleMailMCP/Server.swift` 的四個呼叫處。
