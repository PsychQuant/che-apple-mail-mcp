# CRUD 裡面的 R 必須要直接存取資料庫

## 規則

啟動時固定讀取一次 `CHE_MAIL_APP_ACCESS`，每個伺服器各自保存。未設定或 `auto` 先用 `D1·I1`（本機檔案），缺少資料時才依各工具原有條件使用 `D1·I2`（Mail 指令）。`never` 禁止 `D1·I2`（AppleScript）、`D1·I3`（操作視窗）和 `D1·I4`（開啟 `mailto:`）。座標的意思見 `access-routes.md`。空字串與未知值都要拒絕啟動。啟動不自動收信，`auto` 可明確呼叫 `check_for_new_mail` 或 `synchronize_account`。

每個註冊工具（包含別名）必須在 `MailToolRoute` 分類。只能由 Mail 處理的操作在 `never` 下回 `MAIL_APP_DISABLED`，不得先寫入草稿、選取視窗或建立分類計畫。混合讀取必須在每個備援點遵守策略，包含批次單項、部分內文和附件下載。若無可用資料，回 `LOCAL_DATA_UNAVAILABLE` 和原因。保留已取得的部分內容與批次中其他成功項目。不得記錄未發生的 AppleScript 備援。

任何「**讀**(R, Read)」操作 — 從 Apple Mail 抓郵件、附件、metadata、headers、search 結果、mailbox 列表等 — **必須**走 SQLite + `.emlx` 直讀路徑(`Sources/MailSQLite/`),AppleScript IPC 只能當 fallback,不可當預設。

「直接存取資料庫」= 開 `~/Library/Mail/V*/MailData/Envelope Index` (read-only SQLite) + 必要時 parse `~/Library/Mail/V*/.../*.emlx`。

## 為什麼

| 路徑 | 延遲(每筆) | 量級 |
|------|------|------|
| AppleScript IPC | ~1–2 秒 | 100s of ms 級 |
| SQLite + .emlx 直讀 | ~ms | 1000× 倍 |

讀取走 AppleScript 等於把 Mail.app 變成 read service — 每次 IPC 都要等 osascript spawn + Mail.app 排程 + AppleScript dispatch。對 batch read(歸檔、e-discovery、研究 corpus 撈)是設計級的 perf bug。

#12 (`save_attachment`) 證明過遷移可拿到 10–100× speedup。#69 補了 5 個 read tool 的 observability,讓 silent fallback 浮現。但**寫**(C/U/D — compose、mark_read、move、delete)交給 Mail(或在呼叫端明確選用時交給 IMAP 伺服器)是合理的:Mail.app 的狀態才是 source of truth,直接寫 SQLite 會造成 split-brain。

## R 涵蓋哪些 tools(必須走 SQLite + .emlx fast path)

- `list_accounts` / `get_account_info` 讀 UUID 目錄與 `AccountsMap.plist`，不依賴 SQLite 能否開啟。本機資料為 `account_source: "local"`、`enabled: null`、`identity_complete: false`。只有 `auto` 會改問 Mail，條件兩者不同：
  - `list_accounts`：目錄列舉失敗，或有帳號缺主地址。`include_configured: true` 直接要求原生結果，在 `never` 下拒絕。
  - `get_account_info`：目錄列舉失敗，或沒有帳號符合指定的名稱或 `account_id`。找到的帳號缺主地址時照樣回本機資料，不問 Mail。
- `list_mailboxes`
- `list_emails`
- `get_email` / `get_emails_batch`
- `get_email_headers` / `get_email_source` / `get_email_metadata`
- `search_emails`
- `list_attachments` / `list_attachments_batch` / `save_attachment` (read 部分)
- `get_unread_count`
- `list_vip_senders`
- `list_signatures`、`get_signature`、`list_smtp_servers`、`list_rules`、`get_rule_details` 先讀已知且可核實的本機檔案，缺少資料時只有 `auto` 才可以改用 `D1·I2`。`get_mail_app_info` 的即時欄位需要 Mail，只有本機版本資料時標為 `null`。
- `list_smart_mailboxes` 直接讀取 plist。`list_smart_mailbox_messages` 在 SQLite 查詢，遇到未知條件或角色無法確認時拒絕整份結果。只在 `auto` 下允許透過 Mail 辨識尚未指定的角色。
- `list_drafts` 與 `get_special_mailboxes` 先看 `mailbox-roles.json` 有沒有替這個帳號指定角色。設定以帳號 UUID 對照，所以呼叫要帶 `account_id`，或 `account_name` 是 `AccountsMap.plist` 裡只屬於一個帳號的地址；只給顯示名稱或查不到的地址時，即使帳號設定過角色也視為沒有指定，地址屬於多個帳號時直接回錯誤。有指定就只用索引核對並回答（標示 `source: "configured"`），核對不過即回錯誤，不改問 Mail。沒有指定時（`list_drafts` 只看 `drafts` 這個角色），只有 `auto` 可以請 Mail 辨識（原因見「例外」段，#174、#179、#186）。

## C/U/D 路徑（下列為未選用 IMAP 的 Mail 操作）

- compose / send / reply / forward / redirect
- mark_read / mark_as_junk / flag / set_flag_color / set_background_color
- move_email / copy_email / delete_email
- create/delete mailbox / rule
- check_for_new_mail / synchronize_account
- create_smart_mailbox / update_smart_mailbox(經 Mail 自己的編輯視窗,以 Accessibility 操作;絕不直接寫入 plist,#763)

### 不經 Mail 寫到伺服器的 send_draft(#742)與 append_draft(#744)不是這裡的例外

`D2·I5`（直接對伺服器）限已設定的帳號。可明確使用 `send_draft`、`append_draft` 或傳入 `transport: "imap"` 的 `create_draft`、`mark_read`、`flag_email`、`move_email`、`copy_email` 和 `delete_email`。傳入本機編號時需要 `D1·I1` 協助核對身分。這些方法都不寫入本機郵件資料。Mail 會在下次同步反映變更。路線與安全限制見 `access-routes.md` 及 `direct-transport.md`。

### C/U/D 的唯一例外:實驗性直接寫入草稿(#472,opt-in)

此例外只適用於 `auto`。直寫仍需 `D1·I2` 辨識草稿匣並觸發上傳，因此 `never` 在寫入前直接拒絕。

> 任何改動(包括加速)都不得削弱它的交易保證,見 `direct-write-transaction-safety.md`。

`create_draft` 在 `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1` 時可**直接寫入** Envelope Index + `.emlx`(`Sources/MailSQLite/DraftStoreWriter.swift`),再用 AppleScript 切換該草稿的已讀狀態,讓 Mail 自己上傳。這是本規則「不直接寫本機郵件資料」的**唯一**例外,理由是證據而非方便:

- #463 兩輪實驗:注入的草稿 Mail 不必重啟就列出、可開成可編輯撰寫視窗;同帳號一個 Mail 自己建立的 action(包括切換該草稿自身的已讀)就讓同步引擎把注入的 action 一併處理,上傳後伺服器端 `draft=1`,與 Mail 自己的草稿在列形狀與內容上無法區分(標頭與解碼後內文逐欄一致,含中文)。
- split-brain 的疑慮在這個範圍內被量測過:寫入只在單一 `BEGIN IMMEDIATE` 交易內完成(寫入鎖約 2–5 ms),`.emlx` 在交易內原子改名,絕不碰 `alleged_change_identifier`,由 Mail 自己的 trigger 維護計數。

**界線(封閉,不得依性質相似類推)**:只有這一條路徑、只在 opt-in 時、只在呼叫通過 spec〈Direct-write draft path〉列出的全部條件時（#476 起，這些條件允許 To 與 Cc 帶顯示名、允許 Cc；帶 Bcc 的呼叫不直接寫入：不是回覆的 `plain` 呼叫走 GUI 路徑，`markdown`／`html` 與回覆呼叫回失敗（Bcc 是第一個不符的條件時，回報的原因才是 Bcc）；寫入的收件人列照 Mail 自己的存法，見該 requirement；#477 起也寫 `format: markdown`／`html`，用 IMAP 草稿路徑的 renderer，這種呼叫直接寫入沒建成時回失敗、不退回 GUI 路徑；#478 起也寫回覆草稿（`reply_to_message_id`）：原信只從索引與 `.emlx` 讀，只用 `from_address` 那個帳號、不用垃圾郵件與垃圾桶裡的，同一個 Message-ID 有不同的信時拒絕，多寫 `message_references`，沒建成時同樣回失敗；#479 起也寫附件：檔案內容放進同一份 `.emlx`，只多設 `messages.flags` 的 `0x400`，不寫 `attachments` 表，也不寫 Mail 的 `Attachments/` 目錄）（`message-composition` spec：10 項適用條件與 10 項寫入前閘門兩份封閉清單，以 spec 為準，這裡不重抄）。任何其他寫入(標記、搬移、刪除、`update_draft`、`compose_email`)都不得直接寫本機郵件資料：由 Mail 執行，或在呼叫端明確選用時走上一節的 IMAP。「觸發」指上傳請求（切換該草稿的已讀狀態）成功完成。在那之前的任何失敗，包括上傳請求本身失敗，都必須精確還原；不是回覆的 `plain` 呼叫還原後退回 GUI 路徑（附件在檢查之後變了就不退回，直接回失敗，#479），`markdown`／`html`（#477）與回覆（#478）呼叫還原後回失敗；還原若因 Mail 已上傳而被拒，視為已建立、不得退回；上傳請求送出之後，還原因其他原因失敗，回報為已建立、上傳未確認，同樣不得退回；寫入本身失敗（上傳請求之前）而沒有完整還原時，任何格式都回失敗，也不得退回（#478）。上傳請求成功之後不得退回（會產生重複草稿）。殘留風險（#475 verify R3，未實測）：還原只以 `server_messages` 判斷是否已上傳；若上傳請求在切換之後才出錯，而 Mail 的上傳已在進行、尚未寫入 `server_messages`，還原仍可能放行。

## Hybrid pattern(實作慣例)

以下備援範例僅適用於 `auto`。共用處理程式必須先檢查策略，`never` 不進入備援。`Server.swift` 已有的共用處理是 `readIndex(for:)`（取得索引）、`logIndexFallback`（索引查詢失敗時記錄）與 `readLocalMessage`（單封讀取），三者都會檢查策略，新的讀取工具先用它們。下面的範例只說明形狀。

1. **嘗試 SQLite 路徑** — `if let reader = indexReader, let rowId = Int(id) { ... }`
2. **Catch 任何錯誤,寫 stderr log** — 格式參照 `Server.swift` 裡 `list_emails` 的 fast-path catch:
   ```swift
   let message = "SQLite <tool> fast path failed for rowId=\(rowId): "
       + "\(error.localizedDescription); falling through to AppleScript\n"
   Diagnostics.emit(message)
   ```
   stderr 一律走 `Diagnostics.emit`:非 throwing 的 `FileHandle.standardError.write(_:)` 在 descriptor 出錯時丟出無法捕捉的 Objective-C exception(SIGABRT,#346、#303),`NoNonThrowingStderrWriteGuardTests` 會擋下 `Sources/` 裡的這種寫法。
3. **Fall through 到 `mailController.<tool>(...)`** AppleScript 實作
4. **Init failure** 也要 log stderr;`indexReader = nil` 不可 silent。**nil 不是終態**(#537):`Server.indexReader` 是向 `IndexReaderProvider` 取用的計算屬性,每次讀取在距上次嘗試超過 30 秒時重試開啟,`check_fda` 強制重試;每次重試的結果都要有 stderr 紀錄(經 `Diagnostics.emit`),且附 `FDA probe: <結果> (errno N)`。完全相同的失敗不重複印,所以沒設定 Mail 的使用者不會每 30 秒洗一行

#### 正反例

❌ Silent fallback(違反規則):
```swift
if let reader = indexReader, let rowId = Int(id),
   let mailboxUrl = try? reader.mailboxURL(forMessageId: rowId) {
    if let result = try? EmlxParser.read(...) { return result }
}
return try await mailController.fallback(...)  // 沒 log
```

✅ Logged fallback(符合規則):
```swift
if let reader = indexReader, let rowId = Int(id) {
    do {
        if let mailboxUrl = try reader.mailboxURL(forMessageId: rowId) {
            return try EmlxParser.read(rowId: rowId, mailboxURL: mailboxUrl)
        }
    } catch {
        let message = "SQLite ... fast path failed for rowId=\(rowId): "
            + "\(error.localizedDescription); falling through to AppleScript\n"
        Diagnostics.emit(message)
    }
}
return try await mailController.fallback(...)
```

## 例外

- **EWS / Exchange accounts**:`.emlx` 不存在於 Exchange storage(server-side),AppleScript fallback 是**設計上正確**的路徑,不算違反規則。Init / per-call log 仍應產生,讓使用者能 distinguish 「EWS legitimate fallback」vs「Gmail silent failure」(見 #9, #69)。
- **`get_email_metadata`** 和其他單封讀取共用 `readLocalMessage`。本機讀取錯誤在 `auto` 下有 `D1·I2` 備援（#71），在 `never` 下直接回報。
- **`get_special_mailboxes`(特殊匣實名解析)**:特殊匣的**名稱**(unified `get name of drafts mailbox`,以及 #179 的 per-account 實名 via unified-children 反查)是 Mail AppleScript object model 的 metadata,**不存在於 Envelope Index**(SQLite 只有 message/mailbox row,沒有「drafts mailbox 的本地化顯示名」這種 app-level 語意)。因此 `mailbox-roles.json` 沒有指定角色時,`get_special_mailboxes` 的名稱解析走 **AppleScript-primary 是設計上正確**,不算違反規則 — 這也修正了一個 pre-existing 描述/實作落差(unified 模式在 #179 之前就一直是 AppleScript)。對比之下,*mailbox 清單*(`list_mailboxes`)仍可由 Envelope Index 推導,維持 SQLite-first。#179 的 per-account 名稱在沒有指定角色時不先試 SQLite,這是預期的;EWS caveat 同上。
- **`get_mail_log_events`(unified log 觀察通道,#465)**:它讀的是 Mail 自己寫進 macOS unified log 的**事件**(`/usr/bin/log show`),不是郵件**狀態**,所以不在本規則的 R 清單內,也不是 SQLite 路徑的替代品。它回答「發生了什麼、何時」(例如草稿是否被排入上傳、IMAP 回條是否出現),**不得**被當成狀態來源:要知道一封草稿現在是否存在、其 `remote_id` 是什麼,仍走 Envelope Index。日誌只保留有限時間、格式是 Apple 的私有格式,而且「沒有日誌行」不代表「沒發生」——這三點都是它不能當 truth 的理由。
- **`classify_emails`(分類讀取,#356)**:用 Envelope Index 定位信件,但信件來源**刻意**以 AppleScript 讀 Mail 的 `source`。預覽、套用前的重新讀取與最後的原生比對(`apply_email_classification` 在 move 前比對來源 bytes)必須用同一份表示;`.emlx` 與 Mail 的 `source` 不保證逐 byte 相同,用前者會讓最後的比對失敗或比對到不同的內容。這是 sanctioned exception,不算違反規則。一次最多 200 封的 AppleScript 讀取沒有量測過,工具說明請呼叫端遇到慢的來源時分小批。
- **`list_drafts` 的原生角色辨識**　未設定帳號角色時，只有 `auto` 可以詢問 Mail 的特殊匣物件。索引的信箱名稱無法證明角色，不得以 `Drafts` 等硬編碼名稱取代原生證明（#174、#186）。具名設定只供讀取。

## 違反偵測

- PR review 必查:任何新增 read tool 是否走 hybrid pattern + 有 stderr log?
- Grep 反例:`grep -rn "try? reader\." Sources/CheAppleMailMCP/` 應該回 0 hit(全部都該是 do/catch 並 log)
- stderr 只走 `Diagnostics.emit`:`NoNonThrowingStderrWriteGuardTests` 掃 `Sources/`
- README "Performance & Storage" 表格必須跟現實同步;新加 read tool 要在表上一行

## 來源

- #12 — `save_attachment` AppleScript → SQLite + .emlx migration(canonical precedent)
- #7 — `search_emails` AppleScript-multiplexed 4× → SQLite
- #69 — read tool observability parity + 此規則的成形討論
- #71 — `get_email_metadata` 的 AppleScript 備援
- #9 — EWS / Exchange caveat
- #186 — `list_drafts` 草稿匣識別是 app-level metadata → sanctioned AppleScript-primary exception(won't-implement,2026-06-14)
- #463 / #472 — 實驗性直接寫入草稿(C/U/D 唯一例外,opt-in;證據見上方例外段)

## `whose content contains` 全文掃描禁令 (#221)

任何 read 路徑（shipped code、live test、ad-hoc 驗證）**絕不可**用 `messages ... whose content contains "<x>"`。這是 O(corpus) predicate：Mail 必須把**每封信的 body 反序列化**才能比對，在大信箱（~80k）會 OOM 直接拖垮 Mail.app（#218 spike 實證）。

安全替代：
- **subject / sender 比對**（`whose subject contains ... or sender contains ...`）—— shipped `searchEmails`（`AppleScript/MailController.swift`，predicate 由 `searchEmailsWhoseSuffix` 組出）就是這樣，不碰 content。
- **scope 到特定小信箱**（如某帳號的 Drafts，~10s 封）再逐封讀 `content of m` —— 有界，可接受。
- **id-delta 清理**：要刪測試草稿用「snapshot ids before → 刪 not-in-before」，不要靠 content 比對找。
- live-test 找已存草稿的 .emlx：用 disk `grep`（檔案系統，不載入 Mail body）或 subject-match，不要 `whose content contains`。

**Regression guard**：`Tests/CheAppleMailMCPTests/NoContentContainsScanGuardTests.swift` 掃 `Sources/CheAppleMailMCP/`，任何 `whose content contains` 出現即 fail。注意這條鎖的是**「shipped read 路徑」**；`MailAppIntegrationTests.swift` 的 `content of m` 迴圈 scope 在 Drafts 小匣、有界，不在此禁令範圍（但若日後 batch 場景變大，同樣改走 subject/id 路徑）。

## 帳號寄件身分 metadata 的快取例外（#375）

Mail 已設定的 `email addresses`（含 EWS 與 configured aliases）是 app-level 設定，AccountsMap／SQLite 的單一 AccountURL 不能提供完整清單。batch export 可使用每個 server process 的原生 metadata snapshot cache：300 秒 TTL、同時更新合併成一份、60 秒失敗退避、5 秒 caller wait budget。這是帳號設定 metadata 的有限例外；郵件正文、headers、附件、搜尋仍依本規則直讀，禁止為每封信增加 Apple Event。

匯出預設不啟動也不等待更新。`auto` 只取未滿 300 秒的有效快取，缺少時立即用本機資料。只有 `opts.refresh_identity: true` 才能在 `auto` 下使用現有自動化授權更新，共用進行中的要求，不跳出新授權提示，也不將地址清單寫入磁碟。`never` 只使用本機地址，要求更新時在產生輸出前拒絕。清單必須保留 `identity_source` 與 `identity_complete`，只靠本機地址判定的方向須標示 `direction_inferred: true`。
