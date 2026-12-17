## Context

#763：使用者想讓 MCP 管理 Mail 的智慧型信箱。2026-11-23 在 macOS 27／Mail V10 實測（見 #763 的 Diagnosis 與三則 decision comment）：

- Mail 的 AppleScript 字典沒有智慧型信箱的 class 或 property（`sdef` 全文 0 筆 `smart`），`every mailbox` 也不含智慧型信箱。
- Envelope Index 沒有智慧型信箱的資料列（`mailboxes` 99 列皆為 ews／imap／local，以 MailboxID 搜尋 0 筆）。
- 設定存在 `~/Library/Mail/V10/MailData/SyncedSmartMailboxes.plist`（陣列，一個智慧型信箱一筆）與 `SmartMailboxesLocalProperties.plist`（以 MailboxID 為鍵的 dict）。信箱層的鍵：`MailboxID`、`MailboxName`、`MailboxType`（實測皆 7）、`MailboxAllCriteriaMustBeSatisfied`、`MailboxCriteria`、`MailboxChildren`、`IMAPMailboxAttributes`。條件層的鍵：`CriterionUniqueId`、`Header`、`Name`、`Expression`、`Qualifier`、`SpecialMailboxType`、`AllCriteriaMustBeSatisfied`、`Criteria`、`DateIsRelative`、`DateUnitType`。
- 選單項目有穩定的 AXIdentifier：`Mail.menuBar.mailboxMenu.newSmartMailbox`、`Mail.menuBar.mailboxMenu.editSmartMailbox`。「編輯」只在側邊欄選中智慧型信箱時啟用。
- 編輯視窗是 `AXSheet`，AXIdentifier 為 `Mail.smartMailboxPanel`。內層控制項的 id 是 `_NS:nnn` nib 編號；條件欄位與比較方式的選單項目 AXIdentifier 全為 `_popUpItemAction:`，沒有個別識別碼。新視窗會以目前選中郵件的寄件人預填第一條條件。
- Mail.app 內附 `Contents/Resources/SmartMailboxCriterionView.loctable`：45 種語言、89 個條目，涵蓋條件欄位選單 23 種條件與比較方式的名稱（例：`90.title` = 寄件人／From、`94.title` = 任一收件人／Any recipient、`109.title` = 標題／Subject、`599.title` = 整份郵件／Entire message、`44.title` = 包含／contains）。「全部／任一項」不在這份表。
- Mail 執行檔的 log 字串顯示 Mail 自己把智慧型信箱條件轉成 Spotlight 查詢：不支援的比較方式會靜默退回「包含」（`falling back to contains`）；AND 組合中有子條件轉不出來時整組視為不符合（`treating as match-nothing`）。
- 本 repo 的 GUI 自動化以 System Events AppleScript 加 AXIdentifier 定位（`ComposeScriptBuilder`），讀取一律 SQLite／plist 直讀優先（`.claude/rules/r-must-direct-db.md`）。

維護者在 #763 的決定：範圍是列出、列出其中的信、新增、修改（刪除除外）；寫入不必結束 Mail，模擬在 Mail.app 裡編輯；列信件原訂 A 為主（翻成 SQL）、B 後備（由 Mail 求值），2026-11-24 改為只做 A（見 Evaluate smart mailbox messages in SQLite only）；第一版支援 9 種條件；條件與比較方式用名稱選，名稱取自 Mail 的 loctable；修改用名稱在側邊欄選中目標、整組取代；四個工具歸在新 capability `smart-mailboxes`。

## Goals / Non-Goals

**Goals:**

- 列出所有智慧型信箱與其完整定義，包含本版不支援編輯的條件（原樣列出並標明）。
- 列出某個智慧型信箱裡的信，結果與 Mail 畫面一致；無法保證一致時具名拒絕並說明原因，不回可能有出入的結果。
- 以 9 種條件新增與修改智慧型信箱，不必結束 Mail；選錯條件時在按「好」之前停下，不建出錯誤的智慧型信箱。
- 每次寫入後讀回 plist，回報是否與要求相符。

**Non-Goals:**

- 刪除智慧型信箱、建立智慧型信箱資料夾（`newSmartMailboxFolder`）、複製智慧型信箱。
- 帳號、群組成員、VIP、存放於信箱、重要性、附件類型、任何附件名稱、已回覆、郵件包含旗標等 14 種條件的編輯（列出時照常顯示）。
- 巢狀條件的編輯：視窗上沒有建立巢狀條件的控制項；plist 裡已有的巢狀 `Compound` 只讀不寫。
- 直接寫入 plist。被拒絕的理由：Mail 擁有這份檔案、可能在執行中覆寫、而且會經 iCloud 同步；`r-must-direct-db.md` 規定直接寫入只限草稿一例，不得類推。
- 用選單位置選取條件。被拒絕的理由：Mail 調整選項順序時會靜默選錯，且無法在按「好」之前自我驗證。
- 在程式裡寫死本地化名稱。被拒絕的理由：換介面語言就失效。
- 在按「好」之前以外的任何時點自動刪除或回復已建立的智慧型信箱。

## Decisions

### Read smart mailbox definitions directly from the plist

`list_smart_mailboxes` 直讀 `SyncedSmartMailboxes.plist`，以 MailboxID 合併 `SmartMailboxesLocalProperties.plist`。`V*` 目錄的解析沿用 Envelope Index 的版本目錄解析，讀不到檔案時（Full Disk Access 未授權、檔案不存在）回具名錯誤，不退回 AppleScript：AppleScript 沒有這份資料。

替代方案：用 AppleScript 讀。不可行，字典裡沒有智慧型信箱。

### Model criteria as a closed field list mapped to plist Header and Qualifier

條件的對外資料模型是 `{field, qualifier, value}`。`field` 是 9 個值的封閉列舉：`from`、`any_recipient`、`subject`、`entire_message`、`date_received`、`date_last_viewed`、`flagged`、`read_status`、`has_attachment`。`qualifier` 依欄位而定：

- 文字欄位（`from`、`any_recipient`、`subject`、`entire_message`）：`contains`、`does_not_contain`、`begins_with`、`ends_with`、`is_equal_to`，`value` 是非空字串。
- 日期欄位（`date_received`、`date_last_viewed`）：只有 `in_last`，`value` 是 `{amount: 1–9999 的整數, unit: "days" | "weeks"}`。
- `flagged`、`read_status`：沒有 qualifier，`value` 分別是布林與 `"read"`／`"unread"`。
- `has_attachment`：沒有 qualifier，也沒有 value（介面上只有「包含附件」，沒有反向選項）。

對外模型與 plist 的對應以一張表維護，全部出自 task 1.1 的 live calibration（2026-11-23，macOS 27／Mail V10，#763 comment 7098730378）：

| field／qualifier | plist |
|---|---|
| `from` | `Header: "from"` |
| `any_recipient` | `Header: "AnyRecipient"` |
| `subject` | `Header: "subject"` |
| `entire_message` | `Header: "Body"` |
| 文字 `contains` | 沒有 `Qualifier` 鍵 |
| 文字 `does_not_contain`／`begins_with`／`ends_with`／`is_equal_to` | `Qualifier: "DoesNotContain"`／`"BeginsWith"`／`"EndsWith"`／`"IsEqualTo"` |
| `date_received`／`date_last_viewed` `in_last` N 天／週 | `Header: "DateReceived"`／`"DateLastViewed"`、`Qualifier: "IsLessThan"`、`Expression: "<N>"`、`DateIsRelative: true`、`DateUnitType: 1`（天）／`2`（週） |
| `flagged: true`／`false` | `Header: "Flag"`、`Expression: "MessageIsFlagged"`、`Qualifier: "IsEqualTo"`／`"IsNotEqualTo"` |
| `read_status: "read"`／`"unread"` | `Header: "Flag"`、`Expression: "MessageIsRead"`、`Qualifier: "IsEqualTo"`／`"IsNotEqualTo"` |
| `has_attachment` | `Header: "ContainsAttachments"` |
| `match: "all"`／`"any"` | 子組合 `Header: "Compound"`、`Name: "user criteria"` 的 `AllCriteriaMustBeSatisfied: true`／`false` |
| `include_trash: false` | 外層一條 `Header: "NotInTrashMailbox"` |
| `include_sent: false` | 外層一條 `Header: "NotInASpecialMailbox"`、`SpecialMailboxType: 3` |
| （一律存在） | 外層一條 `Header: "NotInJunkMailbox"` |

不在這張表裡的條件（包括「不在過去」、「個月／年」、「是今天」這個 `Name: "today"` 的巢狀組合，以及本版不支援的 14 種欄位），列出時原樣回傳並標 `editable: false`。「不在過去 2 週」實測存成 `Expression: "1"`，換算規則不明，所以不開放編輯。

替代方案：直接把 plist 的鍵暴露給呼叫端。被拒絕：呼叫端要理解 Mail 的私有格式，而且無法在 spec 層封閉支援範圍。

### Run a live calibration of the criterion mapping before writing code that depends on it

實作寫入與 SQL 翻譯之前，先在維護者的機器上以介面建立測試智慧型信箱（名稱以 `測試-763-` 開頭），讀回 plist，填滿上表。已於 2026-11-23 完成（`測試-763-calib-a`、`測試-763-calib-b`，#763 comment 7098730378），由維護者手動刪除。

校準同時確認的介面事實：

- 字串來源：條件欄位、比較方式、單位在 `SmartMailboxCriterionView.loctable`；「全部／任一項」與兩個核取方塊在 `NewSmartMailbox.loctable`（`18.title`、`19.title`、`100430.title`、`100405.title`）；側邊欄區段標題在 `Localizable.loctable` 的 `SmartMailboxesSectionTitlte`。
- 條件列在捲動區裡扁平排列，同一列的控制項 y 座標相差 1–2 點；改變欄位後子元素順序會變。
- 編輯面板 `Mail.smartMailboxPanel` 在 Mail 有主視窗時是 sheet，沒有主視窗時是獨立視窗。

### Resolve criterion names at runtime from Mail's own loctable

選條件與比較方式一律用名稱，名稱在執行時從 Mail.app bundle 的 `SmartMailboxCriterionView.loctable` 取得；程式只記 loctable 的 key（例如 `90.title`）。介面語言不讀偏好設定：開啟編輯視窗後讀出欄位選單實際列出的名稱集合，找出「寄件人」「任一收件人」「標題」「整份郵件」四個名稱都出現在這個集合裡的語言。所有用到的字串都相同的語言（例如 `en` 與 `en_GB`）算同一種；符合的語言在任一用到的字串上不同，或沒有任何語言符合，就具名拒絕並按取消。一個項目可能有好幾個 key（例如「天」有 `659`、`670`、`913`），任一個的字串都接受，但選單上必須恰好一個項目符合。讀 loctable 時只取字串值：`Localizable` 的語言裡有複數規則的 dictionary，整個語言當成非字串丟掉會讓 `zh_TW` 消失（實作時踩到）。

同一字串對到多個 key（例如「收件日期」對到 `596.title`、`616.title`、`620.title`）不影響選取，因為選取依名稱比對。

替代方案：位置選取、寫死中文名稱。見 Non-Goals。

### Verify every selection in the sheet before pressing the default button

每設定一個彈出選單，就讀回它的值並與預期名稱比對；名稱欄位、條件值欄位讀回比對文字；核取方塊讀回狀態。任一不符：按 sheet 的 cancel button（以 `AXCancelButton` 屬性定位，不以標題定位），回具名錯誤，不建立任何東西。全部相符才按 `AXDefaultButton`。

### Operate the editor through the Accessibility API, not System Events

編輯視窗與側邊欄的操作走 Path 2a（`.claude/rules/access-paths.md`）：`SmartMailboxEditorDriver` 用 `AXUIElement` 直接操作 Mail，`MailUINode` 是讀寫控制項的小介面，測試以合成的介面（`FakeMailUI`）取代它。

**為什麼換掉 System Events**：第一版是 AppleScript（11-24 到 12-17 使用）。它用「第幾個視窗的第幾個面板」指到控制項，視窗順序改變或參照瞬間失效就會停在半途：11-27 修改 13 次失敗 4 次，12-17 修改 18 次失敗 2 次，都取消了、沒有改到東西。它還需要把 Mail 帶到前景，並以固定等待配合動畫，一次修改要 20–53 秒；逾時只能整個中斷，面板可能留著。

2026-12-17 以 2a 實測（macOS 27、Mail V10）：

- Mail 留在背景時，選單項目、面板、彈出選單、側邊欄選取、按「好」都有效，Mail 沒有變成前景。先前「背景開不出面板」是 System Events 那條路的限制。
- 一次修改 4.5–17 秒（1–8 條條件）。改用只比對到零封信的定義後，經正式工具20 次修改與 1 次新增全部成功。
- 彈出選單必須真的打開才選得到，所以畫面上會閃一下。

寫進引擎的做法：

- **條件列的控制項以位置分列**：捲動區把所有列的控制項攤平成同一層，同一列的 y 座標相差 1–2 點，欄位改變時元素順序會變。每次操作前重新讀 role 與 position，以彈出選單的 y 分群成列、列內依 x 由左到右。
- **加入列、刪除列的按鈕以 AXIdentifier 定位**：`_NS:22`（加入）、`_NS:10`（刪除）。Mail 的 loctable 沒有這兩個按鈕的名稱。這是 nib 物件編號，改版可能換號；每按一次都檢查列數恰好加一或減一，不符就取消。
- **Mail 會忽略部分點擊**（面板還在滑出、或選單點了沒有生效）。控制項仍是原本的值時重做，最多三次；變成第三種值就取消。
- **介面語言在面板內判斷**：讀第一列欄位選單列出的名稱，在伺服器預先算好的語言群組（本機 Mail 是 39 組）中找四個探測名稱全部出現的那一組，必須恰好一組。讀完用選單自己的 `AXCancel` 關掉。
- **確認開對信箱**：視窗標題的開頭與名稱比對不上（標題字串與名稱不逐字相同，原因沒有查），而且改選一般信箱之後「編輯智慧型信箱」仍可能短暫顯示為啟用。所以改看側邊欄唯一選中的列，加上面板開出來時名稱欄位必須是目標的名稱。
- **等待是輪詢、有上限**，成功就立刻往下。上限為高負載放寬：負載超過 400 時，按「好」之後面板超過 5 秒才關。已按過「好」但沒看到面板關閉時，以讀回 plist 的結果為準。
- **逾時由引擎自己判斷**，所以逾時也會執行取消與還原。
- **Mail 有其他視窗時不操作**：任何不是一般檢視器的視窗都回 `MAIL_BUSY`。2a 的參照不受視窗順序影響，這條也許可以放寬，但撰寫視窗開著時面板會附在哪個視窗上沒有測過，所以保留。

**條件太寬會拖慢 Mail**：測試時用過幾乎符合整個信箱庫（約十萬封）的定義，連續修改十次左右後，Mail 用到約 13 顆核心、數分鐘不回應；取樣顯示約 80 條執行緒在載入符合條件的信。改用窄定義後沒有再發生。工具說明提醒不要連續修改這種智慧型信箱；live 測試只用比對不到信的定義。

### Replace the whole criteria set on update

`update_smart_mailbox` 接受與 `create_smart_mailbox` 相同的完整定義。進入編輯視窗後刪除到只剩一列，覆寫那一列，再逐列加入。不支援局部增刪。新增時同樣先覆寫預填的第一列。

替代方案：局部增刪。被拒絕：條件列沒有可定位的識別碼，依順序對準容易錯。

### Select the target smart mailbox in the sidebar by name

修改要先在主視窗側邊欄選中目標。流程：

1. 從 plist 以 MailboxID 取得名稱；名稱在 plist 中不只一個時具名拒絕。
2. 沒有主視窗（AXIdentifier 以 `Mail.messageViewer.window` 開頭的視窗）時，按 `Mail.menuBar.fileMenu.newViewerWindow` 開一個，並記下「這個視窗是我開的」。
3. 在 outline `MailboxesOutlineView` 找第 0 層、標題等於 loctable `SmartMailboxesSectionTitlte` 的區段列；收合時設 `AXDisclosing` 為 true 展開，並記下原狀。
4. 在區段底下的第 1 層找名稱等於目標的列並選取；以它是唯一選中的列、`editSmartMailbox` 啟用、面板開出來時名稱欄位等於目標名稱三件事確認選對。
5. 選取之前，若主視窗原本就存在且側邊欄恰好選了一列，記下那一列的位置與標籤。
6. 完成編輯之後才還原：先把區段收回原狀，再關掉第 2 步開的視窗。收合會取消選取，所以不能在編輯完成前還原。

視窗以 AXIdentifier 辨認，不用標題也不用順序。

### Read back the plist after every write

按下 default button 後輪詢 plist，最多 5 秒、間隔 0.25 秒。新增時找「寫入前不存在的 MailboxID 且名稱相符」的那一筆；修改時看同一個 MailboxID。找到就比對完整定義，回 `verified: true`，或 `verified: false` 加上 `diff`。逾時回 `verified: "pending"`，並說明智慧型信箱可能已建立，請以 `list_smart_mailboxes` 確認。任何情況都不自動刪除或回復。

### Evaluate smart mailbox messages in SQLite only

`list_smart_mailbox_messages` 把定義翻成 Envelope Index 查詢（`evaluation: "sqlite"`），這是唯一的求值路徑。可翻譯的範圍是封閉清單：`from`、`any_recipient`、`subject`、`date_received`、`date_last_viewed`、`flagged`、`read_status`、`has_attachment`，配合本 change 支援的比較方式，以及標準外殼：外層的 `NotInJunkMailbox`、`NotInTrashMailbox`、`NotInASpecialMailbox`（`SpecialMailboxType: 3`）排除條件，加上一個 `Name: "user criteria"` 的 `Compound`。排除需要的特殊信箱由既有的 special-mailbox resolution 取得（向 Mail 詢問名稱並確認路徑，需要 Automation，不需要 Accessibility）。

不能求值時一律具名失敗、不回部分結果、不操作 Mail 的視窗。依檢查順序：

1. 任一條件不在清單內（包括 `entire_message`、本版不支援的 `Header`、「是今天」這類 `user criteria` 以外的巢狀 `Compound`），或外殼不是標準形狀：`SMART_MAILBOX_NOT_EVALUABLE`，訊息列出**每一個**翻不出的條件（它在 `criteria` 的位置與原因），不只第一個。這種情況不送出任何 Apple Event。
2. Envelope Index 開不了：`ENVELOPE_INDEX_UNAVAILABLE`，訊息指向 Full Disk Access 與 `check_fda`。
3. 排除條件需要的特殊信箱確認不了（Mail 的帳號清單讀不到、名稱讀不到或沒有給名稱、索引裡沒有這個名稱的候選信箱、Mail 不確認候選路徑）：`SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`。少了排除條件就求值，會列出 Mail 不顯示的垃圾郵件、垃圾桶或寄件備份的信，所以不求值。
4. 查詢本身失敗：回該錯誤，註明沒有回傳任何信。

翻譯不模仿 Mail「不支援的比較方式退回包含」的行為：遇到不認得的比較方式就判為翻不出，不猜。

**為什麼沒有 Mail 求值的後備**：原訂的後備是在側邊欄選中智慧型信箱、讀 `message viewer` 的 `visible messages`。2026-11-23 與 11-24 在 macOS 27／Mail V10 實測，這條路走不通：`visible messages of message viewer 1` 對一般信箱也回 -10000（「無法執行 AppleEvent 處理程式」）；選中智慧型信箱時，`get selected mailboxes of message viewer 1` 同樣回 -10000（只有 `count` 可用，數到 1）。剩下的 `selected messages` 要先在郵件列表全選才讀得到，會改變使用者的郵件選取，智慧型信箱只有一封信時還可能把它標成已讀，所以不採用。維護者在 2026-11-24 把這個決定交給實作者。

**這個決定留下的缺口**：含「整份郵件」條件，或含本版對應表以外條件（例如旗標顏色 `FlaggedStatus`、巢狀 `Compound`）的智慧型信箱，本版列不出信；`list_smart_mailboxes` 照常列出它們的定義。兩個後續方向各自另開 issue，不在本 change：以 `.emlx` 內文掃描支援「整份郵件」；把更多 `Header` 校準後加進可翻譯清單。

### Assign tool access tiers and add the read tools to the R list

`list_smart_mailboxes` 歸 `readLocal`，`list_smart_mailbox_messages` 歸 `readMail`，`create_smart_mailbox`、`update_smart_mailbox` 歸 `change`。`r-must-direct-db.md` 的 R 清單加入 `list_smart_mailboxes`（plist 直讀）與 `list_smart_mailbox_messages`（Envelope Index 求值；排除條件的特殊信箱辨識沿用 `get_special_mailboxes` 的 AppleScript 路徑，那是該規則已記載的例外，不是新的例外）。README 的工具表與 Performance & Storage 表同步。

## Implementation Contract

**行為**：

- `list_smart_mailboxes()` 回傳陣列，每筆：`id`（MailboxID）、`name`、`match`（`"all"`／`"any"`）、`include_sent`、`include_trash`、`criteria`（陣列，每筆含 `field`、`qualifier`、`value`、`editable`；不在對應表的條件以 `field: null` 加上原始的 `header`、`qualifier_raw`、`expression_raw` 回傳，`editable: false`）、`editable`（所有條件都可編輯時為 true）、`unread_count`（Mail 存在 `SmartMailboxesLocalProperties.plist` 的未讀數，沒有時為 null）。智慧型信箱資料夾裡的信箱遞迴列出，資料夾本身不列。
- `list_smart_mailbox_messages({id, limit?})`：`limit` 預設 50、上限 500。回傳 `messages`（每筆含 `id`、`subject`、`sender`、`date_received`、`mailbox`）、`truncated`、`evaluation`（本版只有 `"sqlite"`）。
- `create_smart_mailbox({name, match, include_sent, include_trash, criteria})`、`update_smart_mailbox({id, name, match, include_sent, include_trash, criteria})`：`criteria` 至少一筆、上限 20 筆；`include_sent`、`include_trash` 省略時為 false。回傳 `id`（新增時為讀回找到的 MailboxID，`verified: "pending"` 時為 null）、`verified`（`true`／`false`／`"pending"`）、`diff`（`verified: false` 時必填）。

**失敗模式**（每一種都具名、都不建立或修改任何東西，除非另有說明）：

| 代碼 | 情況 |
|---|---|
| `SMART_MAILBOX_STORE_UNREADABLE` | plist 讀不到（Full Disk Access 或檔案不存在） |
| `SMART_MAILBOX_NOT_FOUND` | `id` 不存在 |
| `SMART_MAILBOX_NAME_AMBIGUOUS` | 修改的目標名稱在 plist 中不只一個 |
| `SMART_MAILBOX_NOT_EVALUABLE` | 列信時有條件翻不成 Envelope Index 查詢，或外殼不是標準形狀；訊息列出每一個原因 |
| `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` | 列信時排除條件需要的特殊信箱確認不了 |
| `ENVELOPE_INDEX_UNAVAILABLE` | 列信時 Envelope Index 開不了（Full Disk Access） |
| `SMART_MAILBOX_NOT_EDITABLE` | 修改的目標含有本版不支援編輯的條件（整組取代會丟掉它們），或位在智慧型信箱資料夾裡（側邊欄只找區段下第一層的列） |
| `UNSUPPORTED_CRITERION` | 要求的 `field` 或 `qualifier` 不在封閉清單 |
| `INVALID_DEFINITION` | 名稱空白、`criteria` 為空或超過 20 筆、值的型別不符 |
| `ACCESSIBILITY_REQUIRED` | 寫入時沒有 Accessibility |
| `MAIL_BUSY` | Mail 開著不是一般檢視器的視窗（撰寫中的信、單封信的視窗、設定，或帶著面板的檢視器）；沒有點任何選單 |
| `LOCALIZATION_UNRESOLVED` | loctable 讀不到、缺 key，或介面語言判斷不是恰好一種 |
| `UI_MISMATCH` | 視窗內任一讀回值與預期不符；已按取消 |
| `UI_NOT_FOUND` | 選單項目、sheet 或側邊欄的列找不到；已按取消（若 sheet 已開） |

`verified: false` 與 `verified: "pending"` 不是錯誤：智慧型信箱已建立或已修改，回傳成功結果並說明。

**驗收**：

- 單元測試：plist 解析（含巢狀 `Compound`、未知 `Header`、缺鍵）、對外模型與 plist 的雙向對應、SQL 翻譯（每個可翻譯條件一個案例，加上每一種拒絕的案例）、loctable 語言判斷（恰好一種、零種、多種）、script builder 的結構（每個彈出選單之後都有讀回比對、失敗分支都按 cancel button、只在全部比對通過後按 default button）。
- live 測試（只在維護者機器、只動名稱以 `測試-763-` 開頭的智慧型信箱）：新增一個含 3 條條件的智慧型信箱並讀回 `verified: true`；修改它並讀回；對維護者既有、可由 SQLite 求值的智慧型信箱列信（唯讀），筆數與 Mail 在檢視器標題顯示的數量相等；故意給錯的語言環境（以測試替身模擬）時回 `LOCALIZATION_UNRESOLVED` 且沒有建立任何東西。
- `ToolAccess` 的測試涵蓋四個新工具的分級。

**範圍**：本 change 只做上述四個工具、對應表、規則與 README 更新。刪除、資料夾、複製、其餘 14 種條件的編輯、巢狀條件編輯都不在範圍內。

## Risks / Trade-offs

- [loctable 的 key 是 nib 物件編號，Mail 改版可能換號] → 換號時找不到 key，回 `LOCALIZATION_UNRESOLVED` 並取消，不會選錯；跨版本穩定度沒有證據，CHANGELOG 與工具說明註明已驗證的 Mail 版本。
- [寫入會在 Mail 開出面板數秒，使用者同時操作同一個面板會打斷流程] → 每一步都讀回比對，失敗一律按 cancel button；工具說明寫明會開面板。
- [Mail 可能延後寫 plist] → 讀回輪詢 5 秒，逾時回 `pending` 而非失敗；實際寫檔延遲在 live calibration 量測並記錄。
- [修改會經 iCloud 同步到其他裝置] → live 測試只動 `測試-763-` 前綴的智慧型信箱；工具說明註明會同步。
- [SQL 翻譯與 Mail 的求值語意可能有差異（大小寫、地址比對、相對日期的邊界）] → 只翻封閉清單內的條件，不確定的比較方式判為翻不出；live 測試以 Mail 檢視器標題的數量核對筆數。這只核對數量，不核對逐封的 id：Mail 的 AppleScript 讀不出智慧型信箱裡的信，沒有逐封比對的來源。2026-12-17 核對 5 個：2 個相等，3 個 SQLite 較多（368／360、358／342、40／38）；其中一個的差正好是 2 封草稿，其餘原因未明，另開 issue 追蹤。
- [整組取代會丟掉不支援的條件] → 目標含不支援的條件時以 `SMART_MAILBOX_NOT_EDITABLE` 拒絕，不靜默丟掉。
- [面板可能是 sheet，也可能是獨立視窗] → 兩處都找；校準時曾因只找 sheet 而留下兩個未確認的面板。任何失敗路徑都要找出並取消面板。
- [修改時會展開側邊欄區段、可能開新主視窗] → 依 Select the target smart mailbox in the sidebar by name 的第 5 步還原；還原失敗時在結果加 `ui_restored: false`。

## Migration Plan

純新增，沒有既有行為改變。發版時依 `CLAUDE.md` 的 Release Process 更新 CHANGELOG、plugin 的 `version` 與 `binary_version`。回復方式是不使用新工具；舊版 binary 沒有這四個工具，呼叫端會得到未知工具的錯誤。

## Open Questions

原本的三個問題（5 種條件的 `Header`、核取方塊的表示法、側邊欄結構）已由 task 1.1 回答，見上方對應表與 Select the target smart mailbox in the sidebar by name。尚未回答、本版刻意不依賴的：

- 「不在過去 N」的 `Expression` 換算（實測 2 週存成 `"1"`），以及「個月」「年」的 `DateUnitType` 值。
- 按「好」到 plist 寫入的精確延遲（校準時在 2 秒內完成，沒有精確量測）；讀回輪詢的 5 秒上限在 task 3.6 的 live 測試中驗證。
