## Context

直接寫入（#472）只寫純位址的 To：`DirectDraft.eligibility` 擋下所有 cc、bcc 與帶顯示名的 To，`DraftStoreWriter.insert` 只接受 `toAddresses: [String]`，寫 `addresses(address, '')` 與 `recipients(type 0)`；`DirectDraft.buildMessage` 只寫一行 `To:`。

Mail 自己怎麼存收件人，2026-12-18 以唯讀方式讀維護者的 Envelope Index 確認（只讀 schema 與彙總，不讀內容）：

| 項目 | Mail 的存法 |
|---|---|
| `addresses` 唯一鍵 | `UNIQUE(address COLLATE NOCASE, comment COLLATE BINARY)` |
| `comment` | 解碼後的顯示名，非 ASCII 照原字存，不帶引號；沒有名字是 `''` |
| 同一位址、不同名字 | 各一列 |
| `recipients` 唯一鍵 | `UNIQUE(message, type, position)` |
| `type` | 0 = To、1 = Cc；整個 store 沒有其他值，Bcc 不在這張表 |
| `position` | To 從 0 起，Cc 接著 To 往下編；沒有 To 的信 Cc 從 0 起 |

## Goals / Non-Goals

**Goals:**

- 帶顯示名的 To、Cc，以及純位址的 Cc，可以直接寫入，列的樣子與 Mail 自己的一致。
- 適用條件維持 10 項的封閉清單。
- 純位址 To、沒有 Cc 的草稿，產出的 MIME 與現在逐字相同。

**Non-Goals:**

- Bcc（見 proposal）。
- 改動 `attemptSteps` 的凍結段、`ensureRead`、觸發 script。
- `rollback()` 刪 `addresses` 列（#628）。

## Decisions

### Recipient model carries address, display name and kind

`DraftStoreWriter.Draft` 改為帶 `recipients: [Recipient]`，`Recipient` 有 `address`、`displayName`（沒有名字是 `""`）與 `kind`（`.to`／`.cc`）。保留 `init(... toAddresses: ...)` 這個便利建構式，轉成純位址的 To，既有的測試與呼叫端不必改。

替代方案：分成 `to` 與 `cc` 兩個陣列。被否決：position 要跨兩個陣列連續編號，單一有序清單讓 writer 只有一個迴圈，不會出現兩邊各自從 0 起編的錯。

### Insert writes addresses by address and comment

`insert` 對每位收件人：`INSERT OR IGNORE INTO addresses(address, comment) VALUES (?, ?)`，再以 `address = ? AND comment = ?` 查回 ROWID（`address` 欄位本身是 NOCASE，所以大小寫不同的同一位址會用到既有那一列，與 Mail 相同）。`recipients` 依清單順序寫，`type` 由 kind 決定，`position` 是清單中的索引。呼叫端保證 To 在前、Cc 在後。

### Eligibility keeps a closed list of ten

條件 3 只剩 `bcc`；條件 5 改成顯示名含控制字元；條件 6 涵蓋 To 與 Cc，並把引號外的 ASCII 逗號（`hasUnquotedDisplayNameComma`）算進去。`Ineligible` enum 對應改名：`.ccOrBcc` → `.bcc`，`.displayName` → `.displayNameControlCharacter`。timing CSV 的 code 隨 enum 名稱改變（`String(describing:)`）。

判定方式：`parseRecipient(raw)` 取得 `(name, address)`。address 必須通過 `isSimpleAddrSpec` 且不超過 254 octets；沒有名字時，`raw` 去掉空白後必須等於 address，或是 `<address>`（parseRecipient 對解析不了的形式回傳 `(nil, 原字串)`，那個原字串不是 addr-spec，就會被條件 6 擋下）。

替代方案：在直接寫入裡把控制字元去掉、把未加引號的逗號自動加引號。被否決：GUI 路徑對同一個輸入會拒絕，兩條路徑結果不同；退回 GUI 路徑讓結果一致。

### Address headers fold one mailbox per line

新增 `addressHeader(field, mailboxes)`：每個 mailbox 由 `formatMailbox` 產生；當所有 mailbox 都不含換行、而且單行不超過 998 octets，寫成 `Field: m1, m2`（純位址 To 的情形與現在逐字相同）；否則每個 mailbox 各自一行：`Field: m1,\n m2,\n m3`。`formatMailbox` 對 ASCII 名字在結果超過 900 octets 時改用 encoded words，讓任何一行都不超過上限（encoded word 每段最多 75 字元，位址最多 254 octets）。`Cc:` 放在 `To:` 之後。

替代方案：沿用 `foldedHeaderLine`。被否決：它在空白處折行，會切進 encoded words 本身的 `\n ` 並把標頭區塊提早結束（`subjectHeader` 的註解已記下這個限制）。

### Path passes cc through before the frozen section

`DirectDraftPath.attemptSteps` 只在 `timer.mark("inserted")` 之前改：把 `to` 與 `cc` 解析成 `Recipient` 清單交給 `buildMessage` 與 `Draft`。凍結段與 `ensureRead` 不動；`DirectWriteSafetyGuardTests` 必須維持綠燈、不改凍結副本。

### Tool description names the pending live check

`create_draft` 的說明加一句：`Writing cc and display-name recipients directly is NOT YET RUN AGAINST A REAL MAIL STORE (#480).`，由測試釘住（`deferred-live-verification.md` 的 (b)）。

## Implementation Contract

- 輸入：`create_draft` 的 `to`、`cc`（字串陣列，每個是純位址、`<位址>` 或 `名字 <位址>`）。
- 行為：符合 10 項條件（spec 的 Requirement: Direct-write draft path）時直接寫入；`recipients` 列與 `addresses` 列照上表；`To:`、`Cc:` 標頭照順序；不符合時回 `notAttempted(.ineligible(...))`，GUI 路徑照舊。
- 失敗：寫入時任一步失敗照舊整筆還原；新增的 `addresses` 列在交易內，交易失敗時一起消失；交易提交後的 `rollback()` 不刪 `addresses` 列（現狀，#628）。
- 驗收：spec 的各個 Example；兩個 test bundle 0 failures；`DirectWriteSafetyGuardTests` 不改即綠。
- 範圍外：Bcc、`update_draft`、live 驗證（#480）。

## Risks / Trade-offs

- [Mail 對這樣寫入的帶名草稿的反應沒有實測] → 工具說明的但書與 #480 的 live checks；功能仍在 opt-in 旗標之後。
- [`rollback()` 留下新的帶名 `addresses` 列] → 與現在的純位址列同一類，#628 決定怎麼處理；交易內失敗不會留下。
- [timing CSV 的 code 改名（`ccOrBcc` → `bcc`、`displayName` → `displayNameControlCharacter`）] → 只影響開了 `CHE_MAIL_COMPOSE_TIMING_CSV` 的量測；CHANGELOG 記下。

## Migration Plan

無資料遷移；旗標關閉時行為不變。撤回：revert 這個 PR。

## Open Questions

- Mail 自己存的草稿裡 `Cc:` 標頭的位置（在 `To:` 前或後）沒有觀察過；#480 的 live check 可以順便比對。
