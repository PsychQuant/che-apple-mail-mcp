# 存取路徑（Path 0–4）：討論與設計時用的共同名稱

## 規則

這個 server 碰到郵件資料的方式只有下列五條路徑。討論、issue、spec、design 與 commit 訊息裡，
用「Path N」指稱做法，不要每次重新描述。這是封閉列舉，**只有這五條（Path 2 再分 2a 與 2b），不得依性質相似類推第六條**；
出現放不進任何一條的做法時，先改本檔再實作。
「碰到什麼」這一欄同樣是封閉列舉：一條路徑用到表上沒列的來源（例如 Path 0 讀到一種新的本機檔案），
也先補進本檔再實作。既有的做法若發現沒列在表上或下一節，在發現的那個改動裡就補上，不留到之後。

| Path | 做法 | 碰到什麼 | 需要的權限 |
|---|---|---|---|
| **0** | 直接讀寫本機底層 | Envelope Index（SQLite）、`.emlx`、Mail 的附件快取（`Attachments/<rowid>/<部分>/`）、Mail 的 plist | Full Disk Access |
| **1** | Mail 的 AppleScript 字典 | 送 Apple Event 給 Mail，由 Mail 自己讀寫 | Automation |
| **2a** | 操作 Mail 的介面，直接呼叫輔助使用 API | 用 Swift 的 `AXUIElement` 拿住控制項本身，讀值、設值、執行它提供的動作 | Accessibility |
| **2b** | 操作 Mail 的介面，經 System Events | 用 AppleScript 請 System Events 按選單、填欄位、貼上、送按鍵 | Accessibility ＋ Automation |
| **3** | 交給系統開啟 | `mailto:` 經 LaunchServices，開出 Mail 的撰寫視窗 | 無 |
| **4** | 不經 Mail、直接對伺服器 | IMAP 與 SMTP 連線 | 伺服器自己的 keychain 項目、網路 |

只寫「Path 2」時指 2a 與 2b 兩者。

編號由近到遠：Path 0 離本機資料最近，Path 4 完全不經過這台機器上的 Mail。編號不是優先順序，
選哪一條看下面兩節。

## 每條路徑現在用在哪裡

- **Path 0**
  - 讀：所有讀取工具的預設路徑（`r-must-direct-db.md` 的 R 清單），包括 `list_smart_mailboxes`
    （plist）與 `list_smart_mailbox_messages`（Envelope Index）。
  - 寫：只有一處，`create_draft` 的 opt-in 直接寫入（`CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`）。
    這是 `r-must-direct-db.md` 記載的唯一例外，保證見 `direct-write-transaction-safety.md`。
  - 附件：`list_attachments`、`save_attachment`、`batch_export_emails_markdown` 的附件，讀 `.emlx`
    裡的 MIME 內容，內容不在 `.emlx` 時讀附件快取（#66；不靠名稱的部分資料夾探測是 #183）。
    兩者都是 Path 0；這兩步在同一條路徑裡的先後見 #774。
- **Path 1**
  - 寫：標記、旗標、搬移、複製、刪除、信箱與規則的建立刪除、收信與同步。
  - 讀：只在 Path 0 讀不到的地方，各自記在 `r-must-direct-db.md` 的例外段（特殊信箱的辨識、
    `list_drafts` 的草稿匣辨識、`classify_emails` 的信件來源、EWS 帳號）。
  - 直接寫入草稿之後，觸發 Mail 上傳的已讀切換也是 Path 1。
  - 附件：Path 0 取不到時，`save_attachment` 退回 Mail 的 `save`；`download_if_missing` 請 Mail
    抓整封信再重試（#272）。
- **Path 2a**
  - 智慧型信箱：`create_smart_mailbox`、`update_smart_mailbox` 填 Mail 的編輯面板（#763）。
- **Path 2b**
  - 寫信：`compose_email`、`create_draft`、`update_draft`、`reply_email`、`forward_email` 的內文都由
    Mail 自己的編輯器產生（`compose-wrapper-free.md`）。
- **Path 3**
  - `open_mailto`：只開出撰寫視窗，存檔與寄出由使用者自己做。
  - `compose_email` 與 `create_draft` 的第一步也是 Path 3（開出視窗），之後的操作是 Path 2。
- **Path 4**
  - `send_draft`、`append_draft`，以及明確傳入 `transport: "imap"` 的 `create_draft`、`mark_read`、`flag_email`、`move_email`、`copy_email`、`delete_email`（`direct-transport.md`）。

一個工具可以依序用到不只一條路徑。描述時把每一步各自標出來，例如「Path 3 開視窗，Path 2 貼上內文」，
不要只標其中一條。

不屬於這五條的：`get_mail_log_events` 讀的是 macOS unified log 裡 Mail 寫的**事件**，不是郵件狀態，
不能當狀態來源（`r-must-direct-db.md`），所以不編號。

## 讀取選哪一條

1. **先 Path 0。** 讀取一律先走 Path 0（`r-must-direct-db.md`）。
2. **Path 0 沒有這份資料時才用 Path 1**，並把原因記進 `r-must-direct-db.md` 的例外段。
3. **讀取不用 Path 2。** 目前沒有任何讀取走 Path 2，要加之前先改本檔與 `r-must-direct-db.md`。
   #763 曾規劃用 Path 2 選中智慧型信箱、再用 Path 1 讀內容，實測 Path 1 讀不出來
   （`visible messages` 回 -10000），所以改成只用 Path 0、翻不出的條件具名拒絕。

## 寫入選哪一條

寫入沒有單一的預設，依「誰擁有這份資料」決定：

- **Mail 擁有、而且字典裡有對應動作** → Path 1。
- **Mail 擁有、但字典裡沒有對應物件或動作，或字典的動作會產生錯誤結果** → Path 2。
  智慧型信箱在字典裡沒有物件；信件內文經字典注入會被包成引文（`compose-wrapper-free.md`）。
- **Path 0 的寫入不得新增。** 現有的一處是以實驗證據換來的例外；要加第二處，先拿出同等的證據、
  寫進 `r-must-direct-db.md`，不得拿現有那一處當前例。
- **Path 4 只限設定過的帳號**，而且沒有退回其他路徑的後路（`direct-transport.md`）。

## Path 2a 與 2b 的差別

兩者操作的都是 Mail 的介面，差在怎麼指到控制項、經過誰。**2a 取代的是 2b，不是 Path 1**：字典裡
有對應動作的事仍走 Path 1，那是請 Mail 自己做，不依賴畫面長什麼樣子。

| | 2a（`AXUIElement`） | 2b（System Events） |
|---|---|---|
| 指到控制項 | 拿住控制項本身，可核對是不是同一個、屬於哪個程式 | 每次用「第幾個視窗的第幾個面板」重找 |
| 視窗順序改變 | 參照不跟著變 | 可能指錯或找不到（#763，2026-11-27 與 12-17 實測） |
| 經過的程式 | 直接問 Mail | 先問 System Events，再由它問 Mail |

**新寫的 Path 2 流程先用 2a**；2a 做不到的步驟才用 2b，並在該處註明原因。既有的寫信流程不因此改寫。

2026-12-17 以智慧型信箱的編輯面板實測（#763，macOS 27／Mail V10）：

- **Mail 留在背景就能完成**：選單項目、面板、彈出選單、側邊欄選取與按「好」都有效，Mail 沒有變成前景。
  2b 在背景按「新增智慧型信箱」不會開出面板。
- **同樣的修改 2a 用 4.5–17 秒**，2b 用 20–53 秒。
- 彈出選單必須真的打開才選得到，畫面上會閃一下。

這些只在這一個面板上量過。換到別的視窗（例如撰寫視窗）時要重新實測，不得照樣宣稱。

## 每條路徑壞掉時的樣子

選路徑時把失敗的方式一起算進去：

| Path | 典型的失敗 | 看得見嗎 |
|---|---|---|
| 0（讀） | 沒有 Full Disk Access、資料還沒寫進索引 | 看得見：具名錯誤；索引落後時結果可能少幾筆 |
| 0（寫） | 與 Mail 的狀態分岔 | **安靜**，所以只留一處、保證寫死 |
| 1 | 沒有 Automation（-1743）、Mail 不回應、逾時 | 看得見；逾時後結果未知（`timeout-outcome-boundary.md`） |
| 2 | 沒有 Accessibility、Mail 不在前景、介面改版後找不到元素、使用者同時在操作 | 看得見，但會打斷使用者；逾時後畫面可能停在半途 |
| 3 | 網址過長、不能帶附件 | 看得見：事前拒絕 |
| 4 | 連線中斷、伺服器拒絕 | 看得見；送出之後斷線的結果未知 |

Path 2 的每一步都要讀回比對，失敗時取消並還原畫面；它的實測只能動測試用的資料，
而且要先確認使用者沒有在操作 Mail。新寫的 Path 2 流程另守兩條（#763，2026-11-27 實測後訂）：
不送鍵盤事件（按鍵會送到有焦點的視窗，不一定是目標），以及 Mail 開著撰寫視窗或其他不相干的視窗時
事前具名拒絕。既有的寫信流程靠貼上與按鍵運作，不在這兩條的範圍內。

## 存取策略與 Path 4 的狀態變更（#777）

純 Swift 地址解析、長度計算、本工具的設定與診斷不另編號。使用者提供的 `mailbox-roles.json` 只限定 Path 0 查詢，不能當作伺服器操作的授權，也不能當成 Mail 已核實的特殊匣證據。

- `CHE_MAIL_APP_ACCESS=never` 禁止 Path 1、2、3。遇到缺少資料、角色衝突或條件無法判定的情況，應說明原因，避免把無法確認說成查無結果。
- 在 Path 0 讀取身分、Path 4 更新狀態時，要核對帳號、完整信箱、UID、UIDVALIDITY 和唯一 Message-ID。只有兩種旗標工具可以藉由明確提供的完整伺服器草稿收據取代本機定位，仍須核實草稿匣及草稿旗標。禁止把本機列號當作 UID。
- 已讀、旗標等現有郵件狀態不可直接修改 SQLite。證據見 [本機寫入實驗](../../docs/path0-write-evidence.md)。尚未證明能處理同步、衝突和還原的寫入不得由另一種操作的成功類推。
- 每項工具在 `MailToolRoute` 中恰有一種分類。可選用兩個寫入路徑的工具要保留原預設，遇到未支援或拼錯的選擇時必須在執行前拒絕。結果不明時不重試，也不交給別的路徑重做。

- 智慧型信箱：`list_smart_mailbox_messages` 先用 `mailbox-roles.json` 設定的垃圾郵件、垃圾桶與寄件備份信箱，缺的角色才以 Path 1 問 Mail；`never` 下不問，缺角色就回 `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`。`create_smart_mailbox`、`update_smart_mailbox` 只有 Path 2a，`never` 下回 `MAIL_APP_DISABLED`。

## 為什麼

同一件事在這個專案常有兩三種做法，各自的權限、速度與壞掉的方式都不同。沒有共同的名稱時，
每次討論都要重新描述一次，容易把「用 AppleScript」說成一件事，實際上 Path 1（問 Mail）與
Path 2（操作介面）的代價差很多。維護者在 2026-11-24 討論 #763 的列信做法時提出要分成幾條路徑，
並指定 Path 0 是直接修改底層；其餘四條的分法由實作者依現有做法擬定，維護者同意。
2026-12-17 看過 LINE MCP 的做法後，維護者提出應該多一條比 AppleScript 更底層的路徑；因為編號已被 README、
測試與 #777 的文件引用，實作者把它寫成 2a，不另編新號。
2026-12-05 處理 #774 時發現 Path 0 的「碰到什麼」漏列附件快取，`save_attachment` 與 `list_attachments`
也沒有列在上一節，討論時一度把讀快取說成一條新路徑。維護者要求從 Path 0 開始逐條對照、漏掉的補進來，
並把「漏列要補」寫成規則。分法不變：附件快取的權限與失敗方式都和 Path 0 相同。

## 相關

- `r-must-direct-db.md`：讀取的預設與例外、Path 0 寫入的唯一例外
- `direct-write-transaction-safety.md`：Path 0 寫入的保證
- `compose-wrapper-free.md`：寫信為什麼走 Path 3 與 Path 2
- `direct-transport.md`：Path 4 的保證
- `timeout-outcome-boundary.md`：Path 1 與 Path 2 逾時之後能說什麼

本規則只放在本 repo 的 `.claude/rules/`，不複製到 `plugin/rules/` 或全域鏡像：它約束的是維護者
怎麼設計與討論，不是呼叫端怎麼使用這個 MCP。
