# che-apple-mail-mcp

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![macOS](https://img.shields.io/badge/macOS-26.0%2B-blue)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange.svg)](https://swift.org/)
[![MCP](https://img.shields.io/badge/MCP-Compatible-green.svg)](https://modelcontextprotocol.io/)

**最完整的 Apple Mail MCP 伺服器** - 65 個工具，SQLite 驅動的毫秒級搜尋，支援 25 萬封以上郵件。

這是給你的 Apple Mail 用的 MCP：Mail 裡設好的帳號、Mail 存在這台 Mac 上的信，以及郵件伺服器上的信匣。它不一定經過 Mail 這個 App：

| 路徑 | 用在 | 需要 |
|---|---|---|
| 直接讀 Mail 的本機資料（SQLite 與 `.emlx`） | 讀信、搜尋、匯出 | 完全磁碟取用權限；資料新舊取決於 Mail 上次同步 |
| Mail App（AppleScript、撰寫視窗） | 大部分寫入：撰寫、回覆、轉寄、搬移、標記、刪除 | Mail 開著（沒開時 `create_draft` 會自己打開它，[#887](https://github.com/PsychQuant/che-apple-mail-mcp/issues/887)）；自動化權限，撰寫另需輔助使用 |
| 直接連郵件伺服器（IMAP／SMTP） | `append_draft`、`send_draft`，以及明確選擇 IMAP 的已讀、旗標、移動、複製、移到垃圾桶、建立草稿 | `direct-transport.json` 與獨立憑證。Mail 要等下次同步才會顯示變更。 |

[English](README.md) | [繁體中文](README_zh-TW.md)

---

## 優先讀取本機郵件

MCP 啟動時不自動收信。搜尋、讀取內文與附件、匯出都優先使用這台 Mac 上的本機資料。資料只反映 Mail 上次同步的狀態。在 `auto` 模式下，可呼叫 `check_for_new_mail` 或 `synchronize_account` 請 Mail 更新。

在 MCP 用戶端的伺服器設定裡指定環境變數，重新啟動 MCP 後生效。若要完全禁止工具操作 Mail，可將以下設定併入原本的伺服器項目。

```json
{ "env": { "CHE_MAIL_APP_ACCESS": "never" } }
```

使用 MCPB 套件時，可在 **Mail application access** 填入 `never`，或保留預設的 `auto`，再重啟 MCP。若用戶端傳入空字串或未展開的變數，伺服器會停止啟動。已用本機模擬程式驗證設定傳遞，尚未實測桌面程式安裝流程。詳見[資料存取與傳送說明](mcpb/PRIVACY.md)。

| 設定 | 行為 |
| --- | --- |
| 未設定或 `auto` | 先讀本機。資料不足時，支援備援的工具可請 Mail 協助。仍可明確要求需要 Mail 的操作。 |
| `never` | 即使 Mail 已開啟，也不執行 AppleScript、不操作視窗、不開啟 `mailto:`。必須使用 Mail 的工具回報 `MAIL_APP_DISABLED`。 |
| 空字串或其他值 | 啟動失敗。請使用上述小寫值，或移除設定。 |

`never` 仍可使用下列工具，實際結果取決於本機資料、權限與直接傳送設定。

- **帳號與信箱**　`list_accounts`、`get_account_info`、`list_mailboxes`、`get_unread_count`、`list_vip_senders`
- **信件與附件**　`list_emails`、`search_emails`、`get_email`、`get_emails_batch`、`get_email_headers`、`get_email_source`、`get_email_metadata`、`list_attachments`、`list_attachments_batch`、`save_attachment`
- **匯出**　`batch_export_emails_markdown` 與舊名稱 `export_emails_markdown`
- **本機設定與地址**　`extract_address`、`extract_name_from_address`、`list_rules`、`get_rule_details`、`list_signatures`、`get_signature`、`list_smtp_servers`、`get_mail_app_info`
- **信箱角色與智慧型信箱**　`list_drafts`、`get_special_mailboxes`、`list_smart_mailboxes`、`list_smart_mailbox_messages`
- **直接傳送**　`append_draft`、`send_draft`（IMAP／SMTP，不經 Mail）
- **須明確選用 IMAP**　`mark_read`、`flag_email`、`copy_email`、`move_email`、`delete_email`、`create_draft`
- **診斷與本機設定**　`check_fda`、`check_automation`、`check_accessibility`、`get_mail_log_events`、`check_compose_length`、`get_email_classification_policy`、`configure_email_classification`

本機資料不足且無法使用 Mail 備援時會收到 `LOCAL_DATA_UNAVAILABLE`。批次會保留成功項目與原順序。若只有標頭，`get_email` 回傳 `body_downloaded: false` 和 `nudge_delivered: false`。附件尚未下載時，即使傳入 `download_if_missing: true` 也不會要求 Mail 下載。仍需透過 Mail 的操作包括套用分類、設定旗標顏色、垃圾郵件訓練、更新原有草稿及使用撰寫視窗。自動化歸檔仍須核對各步驟所需的信箱角色。

### 帳號與匯出方向

`list_accounts` 直接讀取帳號目錄與 `AccountsMap.plist`，即使 SQLite 索引暫時無法開啟也能列舉。回傳的本機資料標記為 `account_source: "local"`、`identity_complete: false`、`enabled: null`。無法辨識主要地址時使用 UUID。目錄無法讀取或有帳號缺少地址時，`auto` 才試著向 Mail 取得清單。若需要設定中的別名與啟用狀態，請在 `auto` 明確傳入 `include_configured: true`；`never` 會拒絕這個參數。成功的資料來自 `account_source: "mail"`，查詢失敗會回報錯誤。

批次匯出預設不向 Mail 更新別名。`auto` 可沿用尚未滿 300 秒的身分快取，或以 `opts.refresh_identity: true` 要求更新。`never` 只用本機地址，並在寫出檔案之前拒絕 `opts.refresh_identity: true`。匯出清單的 `identity_complete: false` 表示地址資料不完整，個別項目的 `direction_inferred: true` 表示寄收方向是推估值。

直接連伺服器仍需另外設定帳號與憑證。可先用 `append_draft` 建立純文字草稿，確認後再以回傳的 `message_id` 呼叫 `send_draft`。不會因本機讀取失敗而自動連線。若結果為 `unknown`，先查伺服器上的草稿匣或寄件備份，切勿僅因本機尚未同步就重試。

---

## 為什麼選擇 che-apple-mail-mcp？

| 功能 | 其他 MCP | che-apple-mail-mcp |
|------|----------|-------------------|
| 工具總數 | ~20 | **65** |
| 開發語言 | Python | **Swift (原生)** |
| 搜尋速度 | 秒級 (AppleScript) | **毫秒級 (SQLite)** |
| 搜尋欄位 | 主旨/寄件人 | **主旨/寄件人/收件人/日期** |
| 批次操作 | 無 | **每次最多 50 封** |
| 信箱管理 | 基本 | 完整 CRUD |
| 郵件顏色 | 無 | 7 種旗標顏色 + 背景色 |
| VIP 管理 | 無 | 有 |
| 規則管理 | 部分 | 完整 CRUD |
| 簽名檔 | 無 | 有 |
| 原始標頭/原始碼 | 無 | 有 |

---

## 快速開始

安裝 **plugin**。它把簽章過的 binary、`/archive-mail` 系列指令、安全規則、
staleness hook 當成一整包帶進來：

```bash
claude plugin marketplace add PsychQuant/che-apple-mail-mcp
claude plugin install che-apple-mail-mcp@che-apple-mail-mcp
```

接著授予權限——設定視窗會顯示即時狀態，並直接帶你到對的系統設定頁面：

```bash
~/bin/CheAppleMailMCP --setup
```

> **💡 完全取用磁碟（Full Disk Access）** 是 SQLite 快速路徑與
> `batch_export_emails_markdown` 的前提。沒授權時工具**看起來能跑但讀不到東西**，
> 很容易被誤判成 bug 而不是權限問題。macOS 不允許程式以 API 觸發 FDA 授權對話框
> ——必須手動勾選，這正是設定視窗存在的理由。

### plugin 與「只裝 MCP」的差別

單獨註冊 MCP server 是受支援的進階路徑，但它是**嚴格更小**的安裝。要選可以，
但請**知情地選**——執行期不會有任何訊號告訴你少了這些（#353）：

| plugin 提供 | 只裝 MCP |
|---|---|
| 全部 65 個 MCP 工具 | ✅ 有 |
| `/archive-mail` 與 `-migrate` / `-rebuild-threads` / `-repair-synthetic-ids` / `-view` | ❌ 整套歸檔 SOP 不存在 |
| `rules/compose-wrapper-free.md`——正式信件的 cite-block 紀律 | ❌ **影響最大**：對正式信件產生 `<blockquote type="cite">` 本文是 CRITICAL 缺陷，而這條規則正是防它的 |
| `rules/confirmation-triggers.md`、`rules/false-positive-detection.md` | ❌ 破壞性操作沒有確認紀律 |
| `hooks/session-start.sh`——staleness kill | ❌ 升級後 session 可能仍跑舊 binary |
| Developer ID **簽章 + notarized** binary | ❌ 自行編譯是 ad-hoc 簽章；macOS 26 的 TCC 無法穩定保住 FDA/Automation，症狀是「權限給了又掉」（[#211](https://github.com/PsychQuant/che-apple-mail-mcp/issues/211)）|
| Version sidecar → `--self-update` 與 #303 staleness 自檢 | ❌ 手建 binary 旁沒有 sidecar，該自檢對你**永遠靜默無效** |

<details>
<summary><strong>進階：只註冊 MCP server</strong>（開發用，或你不想裝 plugin）</summary>

```bash
git clone https://github.com/PsychQuant/che-apple-mail-mcp.git
cd che-apple-mail-mcp
swift build -c release

# --scope user     : 跨所有專案可用（存在 ~/.claude.json）
# --transport stdio: 本地 binary 執行，透過 stdin/stdout
# --               : 分隔 claude 選項和實際執行的命令
mkdir -p ~/bin
cp .build/release/CheAppleMailMCP ~/bin/
claude mcp add --scope user --transport stdio che-apple-mail-mcp -- ~/bin/CheAppleMailMCP
```

請將 binary 安裝到本機目錄如 `~/bin/`，避免雲端同步資料夾（Dropbox、iCloud、
OneDrive）——同步活動會造成 MCP 連線逾時。

自建 binary 若要跨重新編譯保住 TCC 權限，需自行用 Developer ID 簽章；否則每次
重編都得重新授權。

</details>

---

## 全部 65 個工具

### 新建郵件的簽名

compose_email、create_draft、update_draft 支援 signature 物件：`{"mode":"mail_default"}`、`{"mode":"none"}`、`{"mode":"named","name":"Professional"}`。工具在 From 之後選取 Mail 原生簽名，不手工將簽名拼進 body。**選取收據不是正文插入證據**；首次在該 Mail 設定使用時先確認草稿，再正式寄送，或選 none 並自行提供署名。交給 Mail 插入時不要再重複手寫同一份簽名。介面／名稱無法安全辨識時 explicit mode 會拒絕，不回退到已移除的 body-assignment 路徑。

<details>
<summary><b>組信預檢 (1)</b></summary>

| Tool | Description |
|------|-------------|
| `check_compose_length` | 不存取 Mail 的精確 URL／body 編碼長度；fits 不是完整資格保證 |

</details>

<details>
<summary><b>郵件分類 (4)</b></summary>

| Tool | Description |
|------|-------------|
| `get_email_classification_policy` | 讀取本機判準與批准 |
| `configure_email_classification` | 設定判準、明確批准／撤回規則 |
| `classify_emails` | 只讀分類與短效明確 ids 計畫 |
| `apply_email_classification` | 先寫稽核並受保護地移至原生垃圾桶，不永久刪除 |

</details>

<details>
<summary><b>帳戶 (2)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_accounts` | 先列出本機帳號。需要別名與啟用狀態時，在 `auto` 下傳入 `include_configured: true`。 |
| `get_account_info` | 查詢指定帳號。本機資料的 `enabled: null` 表示啟用狀態未知。 |

</details>

<details>
<summary><b>信箱 (4)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_mailboxes` | 列出所有信箱（資料夾） |
| `create_mailbox` | 建立新信箱 |
| `delete_mailbox` | 刪除信箱 |
| `get_special_mailboxes` | 核對指定帳號的信箱角色，未設定時可由 `auto` 查詢 Mail 原生名稱。 |

</details>

<details>
<summary><b>郵件 (7)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_emails` | 列出信箱中的郵件 |
| `get_email` | 取得完整郵件內容 |
| `search_emails` | 依主旨/內容搜尋 |
| `get_unread_count` | 取得未讀數量 |
| `get_email_headers` | 取得所有郵件標頭 |
| `get_email_source` | 取得郵件原始碼 |
| `get_email_metadata` | 取得中繼資料（已轉寄、已回覆、大小） |

</details>

<details>
<summary><b>操作 (8)</b></summary>

| 工具 | 說明 |
|------|------|
| `mark_read` | 標記為已讀/未讀 |
| `flag_email` | 加上/移除旗標 |
| `set_flag_color` | 設定旗標顏色（7 種顏色） |
| `set_background_color` | 設定郵件背景顏色 |
| `mark_as_junk` | 標記為垃圾郵件/非垃圾郵件 |
| `move_email` | 移動到其他信箱 |
| `copy_email` | 複製到其他信箱 |
| `delete_email` | 刪除郵件（移至垃圾桶） |

</details>

<details>
<summary><b>撰寫 (7)</b></summary>

| 工具 | 說明 |
|------|------|
| `compose_email` | 撰寫新郵件（支援附件） |
| `reply_email` | 回覆郵件 |
| `forward_email` | 轉寄郵件 |
| `redirect_email` | 重導向郵件（保留原始寄件者） |
| `send_draft` | 經 SMTP 寄出伺服器草稿匣裡已有的一封草稿，不經 Mail（[#742](https://github.com/PsychQuant/che-apple-mail-mcp/issues/742)）。尚未對真實伺服器跑過。只限 `direct-transport.json` 列出的帳號，設定見下方「直接傳送（send_draft）」 |
| `append_draft` | 經 IMAP 在伺服器的草稿匣建立一封新的純文字草稿，不經 Mail（[#744](https://github.com/PsychQuant/che-apple-mail-mcp/issues/744)）。已在一個 iCloud 帳號驗證底層 IMAP 流程，完整 MCP 呼叫仍待實測。只限 `direct-transport.json` 列出的帳號；只收純位址；回傳 `send_draft` 可用的 `message_id`。見下方「直接傳送」 |
| `open_mailto` | 開啟 mailto URL |

</details>

<details>
<summary><b>草稿 (3)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_drafts` | 列出草稿郵件 — 每筆帶 `subject` + 數字 `id`（[#276](https://github.com/PsychQuant/che-apple-mail-mcp/issues/276)，additive；可直接餵 `update_draft.draft_id` / `delete_email.id`）|
| `create_draft` | 在 Mail 建立草稿，或以 `transport: "imap"` 直接建立含附件、顯示名稱與回覆標頭的伺服器草稿，均不會寄出。 |
| `update_draft` | 更新既有草稿（upsert，[#276](https://github.com/PsychQuant/che-apple-mail-mcp/issues/276)）：以 `draft_id` 或精確 `subject_match` 定位 → 先建新（繼承 create_draft 資格與揭露）→ 再刪舊。刻意 create-then-delete + post-create receipt（失敗方向恆偏向保留草稿 — 最壞「可能並存」、絕不「兩頭空」）；0 或 >1 命中一律 refuse 列候選。重建後是新 id |

</details>

<details>
<summary><b>附件 (2)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_attachments` | 列出郵件附件 |
| `save_attachment` | 儲存附件到磁碟 |

</details>

<details>
<summary><b>VIP (1)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_vip_senders` | 列出 VIP 寄件者 |

</details>

<details>
<summary><b>智慧型信箱 (4)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_smart_mailboxes` | 從 Mail 的 `SyncedSmartMailboxes.plist` 列出智慧型信箱（含智慧型信箱資料夾裡的），需要 Full Disk Access。不在支援對應表內的條件以原始值列出，`editable: false` |
| `list_smart_mailbox_messages` | 列出智慧型信箱裡的信：把它的定義拿到 Envelope Index 求值（需要 Full Disk Access；Automation 只用來問 Mail 哪些信箱是垃圾郵件、垃圾桶、寄件備份）。不會在 Mail 裡開啟或選取任何東西。列出的信可能比 Mail 顯示的多：草稿，以及只以標籤表示為已傳送的 Gmail 信件（#802）。無法求值的智慧型信箱以具名錯誤失敗、不回傳任何信：`SMART_MAILBOX_NOT_EVALUABLE`（有 from、any_recipient、subject、date_received、date_last_viewed、flagged、read_status、has_attachment 以外的條件；訊息會列出每一個這樣的條件）、`ENVELOPE_INDEX_UNAVAILABLE`，或 `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`（Mail 沒有確認垃圾郵件、垃圾桶、寄件備份信箱，或相符的信位於無法判定角色的信箱）|
| `create_smart_mailbox` | 新增智慧型信箱：透過輔助使用（Accessibility）填寫 Mail 自己的編輯視窗。你在用別的程式時，Mail 會留在背景；編輯面板會自己開啟再關閉，1–8 條條件約 4–17 秒。不必結束 Mail，也不直接寫入 Mail 的 plist。需要輔助使用與 Full Disk Access，而且 Mail 要已經開著。條件欄位只有九種（封閉清單）：`from`、`any_recipient`、`subject`、`entire_message`（contains、does_not_contain、begins_with、ends_with、is_equal_to）；`date_received`、`date_last_viewed`（in_last N 天或週）；`flagged`；`read_status`；`has_attachment`。按下確認前每個控制項都會讀回比對，有任何不符就取消。結果的 `verified`：`true`（存下來的定義與要求相同）、`false` 加上 `diff`（智慧型信箱會保留，不會被刪除）、`"pending"`（5 秒內 Mail 的儲存檔還沒出現這個智慧型信箱；再呼叫之前先用 `list_smart_mailboxes` 確認）。寫入一次只進行一個；明寫的 null 視為有給值。某次建立結束時 Mail 的儲存檔還沒出現該智慧型信箱的話，在它出現之前，同名的建立會以 `SMART_MAILBOX_WRITE_UNCONFIRMED` 失敗。新增的智慧型信箱會經 iCloud 同步到其他裝置。只在 macOS 27／Mail V10 驗證過。沒有刪除工具 |
| `update_smart_mailbox` | 以同一個編輯視窗取代既有智慧型信箱的整份定義（`id` 來自 `list_smart_mailboxes`）：名稱、全部／任一項、兩個包含選項與所有條件。不能只增刪單一條件。Mail 會先在側邊欄選取該智慧型信箱（必要時開新的檢視器視窗、展開「智慧型信箱」區段），結束後還原視窗。在操作 Mail 之前就拒絕的情況：`SMART_MAILBOX_NOT_FOUND`、`SMART_MAILBOX_NAME_AMBIGUOUS`（另有智慧型信箱與目標同名，在資料夾裡的也算）、`SMART_MAILBOX_NOT_EDITABLE`（目標含有 `editable: false` 的條件，整份取代會把它丟掉；或目標在智慧型信箱資料夾裡，`in_folder: true`）。Mail 開著不是一般檢視器的視窗（撰寫中的信、單封信的視窗、設定，或帶著面板的檢視器）時，這個工具與 `create_smart_mailbox` 都回 `MAIL_BUSY`；兩者都不送鍵盤事件。權限、條件、`verified` 結果、iCloud 同步與已驗證的版本都與 `create_smart_mailbox` 相同 |

</details>

<details>
<summary><b>規則 (5)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_rules` | 列出郵件規則 |
| `get_rule_details` | 取得規則詳細資訊 |
| `create_rule` | 建立新規則 |
| `delete_rule` | 刪除規則 |
| `enable_rule` | 啟用/停用規則 |

</details>

<details>
<summary><b>簽名檔 (2)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_signatures` | 列出郵件簽名檔 |
| `get_signature` | 取得簽名檔內容 |

</details>

<details>
<summary><b>SMTP (1)</b></summary>

| 工具 | 說明 |
|------|------|
| `list_smtp_servers` | 列出 SMTP 伺服器 |

</details>

<details>
<summary><b>同步 (2)</b></summary>

| 工具 | 說明 |
|------|------|
| `check_for_new_mail` | 在 `auto` 下明確要求 Mail 檢查新郵件，MCP 啟動時不自動收信。 |
| `synchronize_account` | 同步 IMAP 帳戶 |

</details>

<details>
<summary><b>批次 (4)</b></summary>

| 工具 | 說明 |
|------|------|
| `get_emails_batch` | 一次呼叫取得最多 50 封郵件（逐項錯誤回報） |
| `list_attachments_batch` | 一次列出最多 50 封郵件的附件 |
| `batch_export_emails_markdown` | 伺服器端批次匯出逐字 markdown + 附件（凍結 frontmatter、manifest；同 output_dir 併發序列化 — [#193](https://github.com/PsychQuant/che-apple-mail-mcp/issues/193) / [#236](https://github.com/PsychQuant/che-apple-mail-mcp/issues/236)） |
| `export_emails_markdown` | **已棄用** — 改名為 `batch_export_emails_markdown`（[#233](https://github.com/PsychQuant/che-apple-mail-mcp/issues/233)）；alias 不早於 v3.0 移除 |

</details>

<details>
<summary><b>工具程式 (4)</b></summary>

| 工具 | 說明 |
|------|------|
| `extract_name_from_address` | 從郵件地址擷取名稱 |
| `extract_address` | 從完整地址擷取郵件地址 |
| `get_mail_app_info` | 取得 Mail.app 資訊 |
| `import_mailbox` | 從檔案匯入信箱 |

</details>

<details>
<summary><b>診斷 (4)</b></summary>

| 工具 | 說明 |
|------|------|
| `check_fda` | 檢查「完整磁碟取用權限」狀態，並讓 server 立刻重試開啟自己的 index reader；回報 server 實際的 SQLite 快速路徑狀態（已開啟／剛恢復／仍不可用） |
| `check_accessibility` | 檢查「輔助使用」權限（wrapper-free 撰寫／回覆 GUI 路徑） |
| `check_automation` | 檢查「自動化」權限（對 Mail 的 Apple Events）— 非觸發式 probe、四態各配補救指引（#293）；macOS 看的是伺服器的負責程序，osascript 可用 ≠ binary 已授權（#288、#772） |
| `get_mail_log_events` | 唯讀查詢 Mail 自己的 unified log，找出事件鏈在哪一步斷掉（例如：草稿存檔 → 進佇列 → 通知引擎 → IMAP `APPENDUID` 回條，[#465](https://github.com/PsychQuant/che-apple-mail-mcp/issues/465)）。`detail=brief`（預設）只回靜態事件模板、整數參數，以及 `[帳號 - 信箱]` 形式那幾行的帳號代號，只要模板是編譯期字串（Mail 自己的都是），就不含帳號名稱、主旨或 Message-ID；`detail=detailed` 另附原始訊息，**內含帳號識別資訊與來信內容，不要貼進公開 issue**。窗口上限 60 分鐘，時間必須帶 UTC 偏移；續查用 `since=next_start`、`offset=next_offset` 加同一個 `until` 與 `events`。`events` 只保留 `event` 與所給名稱完全相等的事件：可以是模板、`imap.append_uid_received` 或 `<template withheld>`（被收回的模板不能用原文選取，也沒有子字串比對），簡短與詳細模式都可用；回應不回傳這些值，只回報 `event_filter_count`（[#466](https://github.com/PsychQuant/che-apple-mail-mcp/issues/466)）。查不到任何事件不代表動作沒發生。同時最多兩次讀取，第三次回 `status: unavailable`、`reason: busy` 且不啟動讀取（[#467](https://github.com/PsychQuant/che-apple-mail-mcp/issues/467)）。僅在 macOS 27.2／Mail 16.0 驗證過；需要 admin 群組的使用者 |

</details>

### 回傳結構：`search_emails` / `list_emails`

兩個工具回傳的是**信封物件（envelope）** `{ results, returned, limit, truncated }`，**不是**裸陣列（自 [v2.14.0](CHANGELOG.md)、[#204](https://github.com/PsychQuant/che-apple-mail-mcp/issues/204) 起變更）。從 `.results` 讀取符合的郵件：

| 欄位 | 意義 |
|------|------|
| `results` | 結果物件陣列（每個物件的欄位與信封化之前相同）。`search_emails` 的物件含 `id`、`subject`、`sender`、`date_received`、`account_name`、`mailbox`、`to`，以及可解析帳號 UUID 時的 `account_id`；`list_emails` 的物件含 `id`、`subject`、`sender`。 |
| `returned` | `results` 中的物件數量 |
| `limit` | 此次查詢實際套用的 `limit` |
| `truncated` | 當尚有未回傳的結果時為 `true`——**調高 `limit` 或縮小查詢範圍**以取得其餘結果（SQLite 快速路徑為確定判斷，AppleScript 後備路徑為盡力而為的啟發式，見下） |

在 SQLite 快速路徑上 `truncated` 是**確定的**（內部會多抓 `limit + 1` 筆）；在 AppleScript 後備路徑上則是盡力而為的 `returned == limit` 啟發式判斷。任何「列舉 → 批次處理」的消費端，在假設已取得完整結果集之前都應先檢查 `truncated`。

---

## 安裝方式

> **請先看[快速開始](#快速開始)** —— 安裝 plugin 才是受支援的路徑，會一併帶進
> 指令、安全規則、staleness hook 與簽章過的 binary。以下是**進階／開發**路線：
> 只註冊 MCP server，是嚴格更小的安裝（少了什麼見上方對照表，執行期不會有訊號）。

### 系統需求

- macOS 26.0+（macOS 13–15 請停在 v4.x）
- Xcode 命令列工具
- Apple Mail 已設定至少一個帳戶

### 步驟 1：編譯

```bash
git clone https://github.com/PsychQuant/che-apple-mail-mcp.git
cd che-apple-mail-mcp
swift build -c release
```

這個 package 有兩個執行檔：server `CheAppleMailMCP`，以及維護實機驗證紀錄（`docs/live-checks.csv`）的 `LiveChecksTool`。SwiftPM 沒有預設的執行檔，單打 `swift run` 會問要跑哪一個；要從原始碼跑 server，用 `swift run CheAppleMailMCP`。

### 步驟 2：設定

#### Claude Desktop

編輯 `~/Library/Application Support/Claude/claude_desktop_config.json`：

```json
{
  "mcpServers": {
    "che-apple-mail-mcp": {
      "command": "/完整路徑/che-apple-mail-mcp/.build/release/CheAppleMailMCP"
    }
  }
}
```

#### Claude Code (CLI)

```bash
# 複製到 ~/bin 並註冊
# --scope user    : 跨所有專案可用（存在 ~/.claude.json）
# --transport stdio: 本地 binary 執行，透過 stdin/stdout
# --              : 分隔 claude 選項和實際執行的命令
mkdir -p ~/bin
cp .build/release/CheAppleMailMCP ~/bin/
claude mcp add --scope user --transport stdio che-apple-mail-mcp -- ~/bin/CheAppleMailMCP
```

### 步驟 3：授予權限

最快的方式是設定視窗：顯示 Full Disk Access / Automation / Accessibility 的即時
狀態，授權當下就會翻成 Ready，並直接帶你到對的系統設定頁面。

```bash
~/bin/CheAppleMailMCP --setup
```

只想看狀態、不想開視窗時（[#817](https://github.com/PsychQuant/che-apple-mail-mcp/issues/817)）：

- `~/bin/CheAppleMailMCP --print-tcc-path`：印出二進位檔的路徑、macOS 檢查的是哪一個程序、這次執行看到的三項授權，以及因此可用的寫信路徑。不跳授權視窗、不開設定頁面、不啟動 Mail。
- `~/bin/CheAppleMailMCP --check-installs`：找出 Claude Code 與 Claude Desktop 兩個安裝、檢查每一個，印出一個 JSON 物件。
- plugin 指令 `/che-apple-mail-mcp:check-tcc`：確認 `~/bin/CheAppleMailMCP` 有 `--check-installs` 之後呼叫它，整理成一張表，每個狀態附下一步。

這些是那次執行看到的狀態；執行中的伺服器自己看到什麼，以它的 `check_fda`、`check_automation`、`check_accessibility` 為準。

若要手動處理：

```bash
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
```

1. 找到 **CheAppleMailMCP** 並啟用 **Mail.app** 的權限
2. 清單裡沒有的話，執行 `~/bin/CheAppleMailMCP --setup`，按 Automation 旁的 **Check**：要由這個程式自己提出要求，macOS 才會加入這一項

### 步驟 4：重新啟動 Claude

```bash
# Claude Desktop
osascript -e 'quit app "Claude"' && sleep 2 && open -a "Claude"

# Claude Code - 開啟新的 session
claude
```

---

## 使用範例

### 自然語言（Claude Desktop）

```
「列出我所有的郵件帳戶」
「顯示 Gmail 收件匣的未讀郵件」
「搜尋關於『季度報告』的郵件」
「寄一封郵件給 john@example.com 討論會議事項」
「把重要郵件標記為紅色旗標」
「建立一個規則把電子報移到資料夾」
```

### 直接呼叫工具（Claude Code）

```
「用 list_accounts 顯示我的帳戶」
「用 search_emails 搜尋包含『發票』的郵件」
「用 set_flag_color 把郵件 ID 12345 標記為藍色」
「用 check_for_new_mail 重新整理」
```

---

## 旗標與背景顏色

### 旗標顏色（`set_flag_color`）

| 索引 | 顏色 |
|------|------|
| 0 | 紅色 |
| 1 | 橘色 |
| 2 | 黃色 |
| 3 | 綠色 |
| 4 | 藍色 |
| 5 | 紫色 |
| 6 | 灰色 |
| -1 | 清除 |

### 背景顏色（`set_background_color`）

`blue`, `gray`, `green`, `none`, `orange`, `purple`, `red`, `yellow`

---

## 不操作 Mail 也能用的功能

`extract_address` 與 `extract_name_from_address` 直接在 Swift 解析單一地址。讀取簽名、規則或 SMTP 時，只回傳能從支援的 Mail 檔案確認的欄位。找不到檔案、版本不支援或資料衝突時，`auto` 可以詢問 Mail，`never` 會回報資料不足。Mail 版本可直接讀取，無法得知的即時狀態回傳 `null`。

### 信箱角色與智慧型信箱

若要在 Mail 關閉時查詢特殊信箱或草稿，可在 `~/.claude/.mail/mailbox-roles.json` 指定帳號 UUID 與完整路徑。範例中的帳號與信箱名稱請換成 `list_accounts` 及 `list_mailboxes` 實際列出的 UUID 與路徑元件。

```json
{
  "version": 1,
  "accounts": {
    "11111111-1111-4111-8111-111111111111": {
      "inbox": ["INBOX"], "drafts": ["Drafts"],
      "sent": ["Parent", "Sent"], "trash": ["Trash"], "junk": ["Junk"]
    }
  }
}
```

角色設定只供讀取，回傳資料會標記 `source: "configured"`。`list_drafts` 此時列出該信箱所有未刪除的信，並不是已核實的草稿清單：每一列另帶 `is_draft`（`true`、`false`，無法確認時為 `null`，與 `list_emails` 相同）。不會因為這個值而省略任何一列，因為從伺服器或其他裝置同步下來的草稿可能是 `null`，在伺服器不認得名稱的草稿匣裡也可能是 `false`。查詢智慧型信箱時必須核實每個相關帳號需要排除的信箱。垃圾郵件一律排除，寄件備份與垃圾桶依定義決定。無法確認時回報 `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`，不支援的條件回報 `SMART_MAILBOX_NOT_EVALUABLE`。先用 `list_smart_mailboxes` 取得 `id`，再傳給 `list_smart_mailbox_messages`，`limit` 預設 50，範圍 1 到 500。

### 直接修改伺服器上的郵件

先從執行中伺服器的 `tools/list` 確認該工具支援 `transport`，舊版可能忽略這個參數。未指定或指定 `"mail"` 時，沿用既有 Mail 操作。要改成直接連伺服器，先完成下方的直接傳送設定，再明確傳入 `"transport": "imap"`。以下是 `mark_read` 的參數範例。

```json
{
  "transport": "imap", "account_name": "owner@example.invalid",
  "account_id": "11111111-1111-4111-8111-111111111111",
  "mailbox": "INBOX", "id": "42", "read": true,
  "expected_message_id": "<one@example.invalid>"
}
```

- `account_name` 使用設定檔中的地址。`id` 是本機編號。程式會另外核對帳號、完整信箱、UID、UIDVALIDITY 和 Message-ID。可用 `expected_message_id` 再比對一次。資料不一致時先同步並重新搜尋。
- `flag_email` 使用 `flagged` 布林值。新建的伺服器草稿若尚未同步，這兩個工具可將含 `uid`、`uid_validity`、`message_id`、`mailbox` 且結果為 `appended` 的完整回應傳入 `draft_receipt`，另給 `account_id`、`account_name` 和 `mailbox`。此時省略 `id` 與 `expected_message_id`，程式會重新核實草稿匣及草稿旗標。
- `move_email`、`copy_email` 使用 `from_mailbox` 與 `to_mailbox`，只支援同帳號。寫入前若目的地已有相同 Message-ID 就拒絕。這個檢查只降低重複的機率，不能保證不重複：另一個用戶端可能在檢查與寫入之間動到目的地的這封信，這時寫入可能已經發生；事後核對不符時，結果是 `unknown`，請到伺服器上查看信箱。`delete_email` 對垃圾桶做同樣的檢查，限制也相同，而且只移到伺服器明確標示的垃圾桶。複製需 UIDPLUS，移動及移到垃圾桶另需原生 MOVE。不會清空信箱。
- `confirmed` 表示伺服器已回讀確認，`unchanged` 表示狀態原本就相符。寫入前的身分核對失敗會回報 `IMAP_REFUSED`。寫入後無法確認時回報 `unknown`，請先核對伺服器，不要直接重試。本機索引等下次同步才更新。

已讀與旗標已在單一 iCloud 試點的本人草稿完成雙向切換與回讀。搬移、複製、移到垃圾桶僅以模擬伺服器驗證。詳見[本機寫入實驗紀錄](docs/path0-write-evidence.md)。

### 直接建立含格式或附件的草稿

`create_draft` 指定 `transport: "imap"` 時，使用 `account_id` 或能唯一選取帳號的 `from_address`。填入 `to` 陣列、`subject` 與 `body`。可帶 `cc`、`bcc`、`from_name`、`attachments` 與 `reply_to_message_id`。回覆標頭不會自動加入原信收件人。省略 `signature` 或設定 `{"mode":"none"}`。

預設純文字，亦可選 `html` 或 `markdown`（支援行內格式），都會附純文字版本。最多 100 位收件人、50 個附件，每件最多 10 MiB，原始資料合計最多 15 MiB。請使用已下載的一般檔案絕對路徑。沿用外寄檔案限制，拒絕符號連結和硬連結。建立草稿只使用 IMAP。審閱後要寄出時，另以 `message_id` 呼叫 `send_draft`。

## 直接傳送（send_draft、append_draft）

> **`send_draft` 尚未透過真實 SMTP 伺服器驗證。** 在結果記到 [#742](https://github.com/PsychQuant/che-apple-mail-mcp/issues/742)
> 之前，每一種結果都當成未經驗證。

`send_draft` 經 SMTP 寄出伺服器草稿匣裡已有的一封草稿，不經 Mail（[#729](https://github.com/PsychQuant/che-apple-mail-mcp/issues/729)）。
它不寫任何內容：送出的就是伺服器存的那份草稿，去掉 `Bcc` 欄位；收件人取自 To、Cc、Bcc。新的提交若是帶 `X-Uniform-Type-Identifier: com.apple.mail-draft`
（Mail 存草稿時寫的標記）的草稿，一律拒絕（先前已提交、只剩收尾的照常補做）（[#745](https://github.com/PsychQuant/che-apple-mail-mcp/issues/745)）：Mail 用一種
寄出時會重組的版面存這類草稿（比對過的草稿是空的純文字段、內文在 HTML、草稿專用標頭），而這個工具原樣送出草稿。只檢查這個標記，
不檢查 MIME 結構。請用 `append_draft` 建草稿，或在 Mail 裡寄。只限
`~/.claude/.mail/direct-transport.json` 列出的帳號；其他帳號一律拒絕，也不改走 Mail。

`append_draft`（[#744](https://github.com/PsychQuant/che-apple-mail-mcp/issues/744)）經 IMAP 在同一批帳號的草稿匣建立一封新的
純文字草稿，同樣不經 Mail。[iCloud 實機驗證](docs/path0-write-evidence.md)曾用三封本人草稿測試底層 `AppendDraftFlow`，完整 MCP 呼叫仍待實測。
它接受 `to`、`cc`、`bcc`（純位址，合計至少一個）、`subject`、`body`
與選填的 `from_name`，內容由工具自己組：單一 `text/plain`（UTF-8）、新的 Message-ID。這不是 Mail 自己存草稿的版面，所以
`send_draft` 可以把它原樣送出（Mail 存的草稿原樣送出會有什麼問題，見
[#745](https://github.com/PsychQuant/che-apple-mail-mcp/issues/745)）。結果是 `appended`、`not_appended`（伺服器拒絕，或在 APPEND 送出之前
連線、登入或找草稿匣就失敗）或 `unknown`；`unknown` 之後工具不重試。呼叫不會去重：兩次呼叫都存進去了，就有兩封。它回傳 `message_id`，`send_draft` 可以用它選草稿，所以建草稿與寄出都能在
Mail 關著時完成。

### 設定

1. 寫 `~/.claude/.mail/direct-transport.json`。下面每個欄位都必填，不認得的欄位會被拒絕。

   ```json
   {"accounts": [{
     "account_id": "<list_accounts 回報的 Mail 帳號 UUID>",
     "address": "you@icloud.com",
     "smtp": {"host": "smtp.mail.me.com", "port": 587},
     "imap": {"host": "imap.mail.me.com", "port": 993},
     "sent_copy": "append",
     "allowed_from": []
   }]}
   ```

   `sent_copy` 為 `append` 表示由工具把寄出的副本存進伺服器的寄件備份；為 `provider` 表示供應商自己會存。
   `allowed_from` 列出這個帳號可以用來寄信的其他位址。

   另有兩個可省略的欄位 `drafts_mailbox`、`sent_mailbox`，給不標示這兩個信匣的伺服器寫上它們的確切名稱
   （[#748](https://github.com/PsychQuant/che-apple-mail-mcp/issues/748)）。工具先用伺服器在信匣清單裡標為 `\Drafts`、`\Sent`
   的信匣；沒有標、但伺服器宣告 `SPECIAL-USE` 時再明確問一次；仍沒有才用這裡寫的名稱，而且伺服器要列出完全同名
   （含大小寫）的信匣。工具不會憑信匣名稱去猜。結果的 notes 會說明每個信匣是怎麼找到的。
2. 在終端機執行 binary，把密碼（iCloud 用 App 專用密碼）存進伺服器自己的 keychain 項目。密碼從標準輸入讀、
   不顯示，也不會印出：

   ```bash
   ~/bin/CheAppleMailMCP --direct-transport-set-credential you@icloud.com
   ```

   項目的 service 是 `che-apple-mail-mcp.direct-transport`。沒有任何 MCP 工具能建立、修改或讀出它，伺服器也
   不讀 Mail 的密碼。登入時以完整的 `address` 當使用者名稱。

兩條連線在送出密碼之前都先建立 TLS：連接埠 465 與 993 用 implicit TLS，其他連接埠一律要求 STARTTLS；
憑證要驗證，TLS 版本至少 1.2。

### 結果

| `outcome` | 意思 | 怎麼處理 |
|---|---|---|
| `submitted` | 伺服器接受了這封信。`sent_copy` 與 `draft_removal` 回報 `done`、`pending` 或 `skipped` | `pending` 的階段，用同一份草稿再呼叫一次 `send_draft` 就會補做，不會再送一次 |
| `not_sent` | 伺服器接受之前就被拒絕 | 依回覆修正後再呼叫 |
| `unknown` | 無法確定伺服器有沒有收下（例如信交出去之後連線中斷）；工具不會重試 | 去收件人的信或寄件備份確認。確定沒寄出，才執行 `--direct-transport-forget '<message-id>'`（要加引號，否則 zsh 會把角括號當成重導向）後再呼叫 |

每次提交都以 Message-ID 記在 `~/.claude/.mail/direct-transport-sent.json`，同一份草稿不會送兩次：狀態不明的紀錄
只能用命令列模式清除（有 `send_draft` 正在執行時不清），已提交的紀錄不能清除。一次只執行一個 `send_draft`。補做
`pending` 的階段，只在同一個帳號、而且伺服器上的草稿與提交時逐位元組相同時才做。只有提交時才連 SMTP 伺服器。Mail 的本機索引不會改，等 Mail 下次同步才跟上。

## 疑難排解

| 問題 | 解決方法 |
|------|----------|
| Server disconnected | 重新編譯 `swift build -c release` |
| 不允許傳送 Apple 事件 | 在系統設定 > 自動化 中新增權限 |
| Mail.app 沒有回應 | 確認 Mail.app 正在執行且已設定帳戶 |
| 指令逾時 | 大型信箱需要較長時間；嘗試更精確的搜尋 |

---

## 技術細節

- **框架**：[MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) 1.x（經由 [che-mcp-kit-swift](https://github.com/PsychQuant/che-mcp-kit-swift)）
- **自動化**：透過 `NSAppleScript` 執行 AppleScript
- **傳輸**：stdio
- **平台**：macOS 26.0+（Tahoe 及更新版本）；macOS 13–15 停在 v4.x

---

## 貢獻

歡迎貢獻！請隨時提交 Pull Request。

---

## 授權

MIT License - 詳見 [LICENSE](LICENSE)。

---

## 作者

由 **鄭澈** ([@kiki830621](https://github.com/kiki830621)) 建立

如果覺得有用，請給個 Star 支持一下！
