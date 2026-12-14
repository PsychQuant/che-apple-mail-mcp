## Context

維護者要「Path 0 優先，Path 4 補足，逐步消除對 AppleScript 和 GUI 的依賴」。以下沿用 `idd/763-smart-mailboxes` 分支的路徑定義（`7b86db9`），工具清單依據 `main` 的 `fedc831`。該分支另外四個智慧型信箱工具尚未合併，不計入本次 61 個名稱。

| 路徑 | 運作方式 | 適用範圍 |
| --- | --- | --- |
| Path 0 | 直接讀取 Envelope Index、`.emlx`、附件快取與 Mail 的 plist | 已同步至本機的資料。需要完整磁碟取用權限。只有實驗性草稿有直寫實作。 |
| Path 1 | 經 AppleScript 字典交由 Mail 處理 | Mail 才能辨識的角色、原生操作和下載。 |
| Path 2 | 操作 Mail 視窗、鍵盤或剪貼簿 | 目前的撰寫流程，需要額外權限且可能打斷使用者。 |
| Path 3 | 經 `mailto:` 開啟撰寫視窗 | 即使不需要 AppleScript，仍可能啟動郵件程式。 |
| Path 4 | 以 IMAP 或 SMTP 直接連到郵件伺服器 | 僅限已設定的帳號。完成後本機可能要等下一次同步才看得到。 |

`Server.swift` 在啟動時排入收信工作。`MailController.preflightAutomation()` 會在確認 Mail 未執行時中止。取消啟動收信可以省去預備工作，也避免 Mail 已開啟時意外收信。這和禁止工具控制 Mail 是兩個獨立保證。

## Goals / Non-Goals

**Goals**

- 讓啟動、查信、讀取附件、匯出、已設定帳號的直接傳送，可以在 AppleScript 和 GUI 呼叫次數皆為零的條件下驗證。
- 讓使用者知道本機資料是否足夠、哪些操作一定需要 Mail、何時能確認遠端完成。
- 把每項操作的必要路徑與失敗結果列入測試。新工具若尚未分類，不能繞過禁止操作 Mail 的設定。

**Non-Goals**

- 第一階段不新增對 Mail 私有資料的寫入，不變更實驗性草稿的適用條件、交易、上傳確認或復原規則。
- 不在背景下載整個信箱，不自動把本機讀取或寄件要求改送外部伺服器，不新增可由 MCP 設定憑證的途徑。
- 不用資料夾名稱推測特殊信箱，不用 `.emlx` 取代分類套用前的原生信件比對。不調整獨立的 `--setup` 操作。

## Decisions

### 每個伺服器執行個體固定一份 MailAccessPolicy

在建立 MCP 伺服器時解析一次 `CHE_MAIL_APP_ACCESS`。未設定或 `auto` 採用本機優先策略，`never` 禁止 Path 1、2、3。設定為其他值（含空字串）時，在註冊工具或連線前以具名錯誤中止，不回顯輸入值。測試可以直接注入策略。勿在共用的 `MailController.shared` 切換全域旗標，避免多個伺服器或並行請求互相影響。

維持 `ToolAccess` 的 MCP 註記。另用一份對應工具名稱的分類表，在 `executeToolCall` 進入處辨別完全依賴 Mail 的工具。在同時能直讀和使用 Mail 的工具中，於每個準備進入 Mail 的分支檢查策略。這樣能保留本機命中、逐筆錯誤和部分內文。只攔截底層腳本會漏掉 `open_mailto`，也可能在攔截前就已寫檔或碰觸剪貼簿。

### 啟動不自動收信

正式啟動預設不排程 `checkForNewMail`。保留 `initialSync` 供原有 stdio 阻塞測試明確傳入 `true`，且只有 `auto` 可以執行。單純延後到第一個讀取仍會讓搜尋觸發收信，所以將收信交由 `check_for_new_mail` 或 `synchronize_account` 明確要求。索引開啟、失敗重試、`check_fda` 強制重試與 stdio 關閉機制維持原狀。

目前版本過舊的啟動警告附帶在收信前的權限檢查內。將只讀取本機版本檔的步驟抽出，在啟動與後續原生操作前共用同一個「成功通知一次」的判斷。啟動檢查不能為了發出警告而執行 AppleScript、查詢自動化權限或阻塞 stdio。保留 `StalenessWiringGuardTests` 對實際執行檔及標準錯誤輸出的驗證。

### list_accounts 先讀本機，區分可用與完整

帳號列舉與開啟 SQLite 分開。本機讀取使用 UUID 目錄與 `AccountsMap.plist`，重用既有帳號對應規則。讀目錄失敗與成功列出零筆要能區分。測試使用指定的目錄及對應表，不接觸使用者資料。保留 UUID，不把無法解碼的 EWS 網址當電子郵件地址。

預設在本機有完整可列舉的主地址時直接回傳，遇到無法讀取目錄或有無法解析地址的帳號時，`auto` 才嘗試既有 Path 1 列舉。若失敗且已有本機清單，回傳有標示的本機結果。新選項 `include_configured: true` 明確要求 Mail 設定中的別名與啟用狀態，失敗要回報。避免每次都查 Mail，也避免把推測的啟用狀態寫成 `true`。本機資料的型別變化須寫進版本說明。

### 匯出不主動更新身分快取

兩個匯出名稱共用同一段處理。`AccountIdentityCache` 增加只讀仍有效快取的方法，未命中就使用既有 `sqlite_primary_fallback`，保留 `direction_inferred`。只有 `auto` 且明確指定 `opts.refresh_identity: true` 才走舊的更新流程，保留既有授權檢查、合併並行要求、取消、逾時與錯誤處理。只讀快取不會等候進行中的更新。採用冷快取本機推估會減少能確認的別名，使用者可在需要時更新。

### Path 4 由呼叫端明確選用

保留 `append_draft` → 取得 `message_id` → `send_draft` 的兩個獨立操作。不能把 `create_draft` 的結果自動交給 `send_draft`。前者的直寫內容帶有 Mail 的草稿標記，後者會拒絕原樣提交這種草稿。兩個工具的驗證、參數、結果與副作用也不同。只要開始寫入，結果不明時禁止改走另一條路重做。沿用既有送件紀錄、拒絕重寄與只補做寄件備份等規則。

## Implementation Contract

下表逐一對照 61 個已註冊的工具名稱。「可用」指通過策略檢查，仍受資料可用性、權限和輸入驗證限制。路徑欄只列主要資料操作與會碰到 Mail 的補充步驟。工具解析帳號參數時也可能讀取本機對應表。

| 工具 | 第一階段的 `auto` | `never` |
| --- | --- | --- |
| `check_fda`, `check_automation`, `check_accessibility` | 檢查權限，不跳出授權視窗 | 可用，明確要求的狀態探測不控制 Mail |
| `get_mail_log_events` | 讀取系統事件紀錄，不能證明郵件當下狀態 | 可用 |
| `check_compose_length`, `get_email_classification_policy`, `configure_email_classification` | 本機計算或工具自己的設定 | 可用 |
| `list_accounts` | 0，資料不足或明確要求完整設定時才用 1 | 只用 0，要求完整設定時拒絕 |
| `get_account_info`, `list_mailboxes`, `list_emails`, `get_unread_count`, `list_vip_senders` | 0，保留原有 1 備援條件 | 只用 0 |
| `search_emails` | 0，只有完整結果模式原本允許 1 備援 | 只用 0 |
| `get_email`, `get_email_headers`, `get_email_source`, `get_email_metadata` | 0，本機不足時保留既有 1 備援 | 只用 0，能取得部分內容就標示 |
| `list_attachments`, `save_attachment` | 0，必要時才用 1，原有下載選項有效 | 只用 0，不請 Mail 下載 |
| `get_emails_batch`, `list_attachments_batch` | 逐筆 0，必要時 1 | 逐筆 0，保留順序和個別失敗 |
| `batch_export_emails_markdown`, `export_emails_markdown` | 0，明確更新別名才用 1 | 只用 0，拒絕要求更新別名的呼叫 |
| `append_draft`, `send_draft` | 4，使用本機 `draft_id` 時另用 0 查 Message-ID | 同左，不需要 Mail |
| `extract_address`, `extract_name_from_address` | 1，後續改用本機字串解析 | 拒絕 |
| `list_rules`, `get_rule_details`, `list_signatures`, `get_signature`, `list_smtp_servers`, `get_mail_app_info` | 1，後續逐欄驗證本機資料來源 | 拒絕 |
| `list_drafts`, `get_special_mailboxes` | 1 辨識角色，特殊匣路徑另用 0 找候選，再以 1 核實 | 拒絕 |
| `classify_emails`, `apply_email_classification` | 0 定位，1 讀取原文與執行搬移 | 建立計畫或寫入稽核前拒絕 |
| `mark_read`, `flag_email`, `set_flag_color`, `set_background_color`, `mark_as_junk` | 1 | 拒絕 |
| `move_email`, `copy_email`, `delete_email` | 1 | 拒絕 |
| `create_mailbox`, `delete_mailbox`, `import_mailbox` | 1 | 拒絕 |
| `create_rule`, `delete_rule`, `enable_rule` | 1 | 拒絕 |
| `check_for_new_mail`, `synchronize_account` | 明確要求才用 1 | 拒絕 |
| `open_mailto` | 3 | 拒絕 |
| `compose_email`, `update_draft` | 原有撰寫流程，含 3、2 與 Mail 操作 | 拒絕 |
| `create_draft` | 實驗性直寫需 1 辨識、0 寫入、1 觸發與 0 回讀，其他依原有 GUI 規則 | 寫入前拒絕，即使已開啟實驗選項 |
| `reply_email`, `forward_email`, `redirect_email` | 1，視操作需要搭配 2 | 拒絕 |

第一階段 `never` 下有 26 個名稱可使用，包含一個匯出別名和七個診斷、計算或政策工具。其餘 35 個名稱在執行前拒絕。這些數字用於核對本次盤點，不代表 Path 0 命中率。

- 維持工具名稱、MCP 註記與一般成功結果。命令列只讀取啟動設定，操作策略不能透過工具參數覆寫。未知工具仍回報未知工具。
- 必須操作 Mail 的呼叫回 `MAIL_APP_DISABLED` 和工具名。本機未命中且需要被禁止的備援時回 `LOCAL_DATA_UNAVAILABLE`、工具名及能判定的原因，不能說成查無郵件。原有參數錯誤、本機檔案寫入錯誤、查詢確定無結果、權限提示與可用的部分資料各自保留。
- `list_accounts` 回傳陣列。本機列保留 `id`、`uuid`、`name`、`display_name`、`user_name`、`email_addresses`，`enabled` 以 JSON `null` 表示未知，另含 `account_source: "local"` 及 `identity_complete: false`。原生列保留既有內容與布林值，標明 `account_source: "mail"`。不得用未知地址或同名帳號推測唯一身分。
- 本機缺少完整內文時，單封 `get_email` 可以回傳原來的部分結果，加上 `body_downloaded: false`、`nudge_delivered: false`。批次沿用原有每筆資料格式。禁止備援時不能印出即將改走 AppleScript 的錯誤訊息。
- 採用暫存目錄、合成資料庫、測試用腳本與開啟網址的替身，記錄並驗證零次控制 Mail 的呼叫。透過既有直接傳送替身檢查拒絕、未確認和已提交的情況，不需要讀取真實密碼或寄信。

## Risks / Trade-offs

- 本機索引可能落後。文件與工具說明要寫明資料時間取決於 Mail 上次同步，尤其在 Path 4 剛寫入之後。本機暫時查不到不能據此重寄或重建。
- 目錄可能殘留已移除的帳號。列出的主地址只供識別本機資料，不能用來授權傳送。需要已啟用狀態或別名時指定 `include_configured`。
- 第一次匯出缺少完整別名時，不能把未比對到的寄件人當成確定的外部寄件人。沿用既有推估標記與 `refresh_identity`。
- `never` 可能擋下既有外掛的特殊信箱或分類步驟。說明文件要列出限制，不能把「單一工具可用」說成整套歸檔流程都可用。

## Migration Plan

1. **本次**先交付策略、啟動、本機帳號和匯出。用合成資料驗證完整工具清單與兩種模式，再執行 `make test`。需要相容路徑時從 `never` 改回 `auto` 並重啟 MCP。若要恢復舊版的自動收信和身分更新，回到前一版程式即可，沒有資料格式遷移。
2. **下一批讀取**先把兩個地址解析工具改為純 Swift，測試顯示名稱、引號、註解與無效輸入。再比較規則、簽名、SMTP 設定的本機資料與 Mail 回覆，缺漏欄位逐項標示。整合 #763 時納入智慧型信箱查詢，尚未核實的角色不得依名稱判斷。
3. **下一批寫入**先研究 `mark_read`。比對 Mail 自己對測試信件所做的改動、同步佇列與遠端旗標。依序驗證離線重連、重啟、同時修改、上傳失敗和還原。不能證明一致時維持 Path 1，另以已設定帳號研究 Path 4。每個動作分開判定，不把已讀的結果套到旗標或搬移。
4. **伺服器操作**延續 #729。先證明帳號、信箱、UIDVALIDITY、UID 與目標信件能唯一對應，禁止直接將本機 row ID 當作 IMAP UID。確認回讀和結果不明時的處理後，再分別評估搬移、複製及刪除。只在動作開始前選路，不能用逾時當成改走另一條寫入的依據。
5. **撰寫**延續 #473 和 #756 的分支成果。每項變化都要核對可編輯性、收件人、附件、遠端副本和復原。需要寄出時維持寫草稿與提交分開，不把本機草稿標記直接移除後寄出。後續實測只用維護者自己的測試信件和位址。
