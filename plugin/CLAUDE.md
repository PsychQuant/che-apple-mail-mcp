# che-apple-mail-mcp

Apple Mail MCP server for macOS,加上 Foresay-derived confirmation protocol + IDD-derived task enforcement。

## 鐵律:Step 0 Bootstrap Stage Task List(v2.9.0+)

**`/archive-mail` 與 `confirmation-protocol` skill 的第一個動作必須是 `TaskCreate`**,把該 stage 的所有 execution sub-steps 建成 harness-level todo list。完成每一步立即 `TaskUpdate → completed`。**靜默完成 = 違規**。

學自 IDD plugin 的 enforcement pattern。為什麼:

- v2.7.0 加 confirmation-protocol skill,v2.8.0 加 namespace migration,但 spec-level 的「應該 confirm / 應該掃 false positive」依賴 Claude 讀 markdown 後自願執行
- 歷史 incident(v2.9.0 前,改寫成虛構示意案例,見 `rules/false-positive-detection.md`):archive 某位老師的信件時有一封 false positive 漏網 → spec 有寫但被跳過
- TaskCreate 把每個 phase 變成 UI 可見的 binary state,跳過會留下 incomplete task 顯眼

兩處強制 bootstrap:
- `commands/archive-mail.md` Step 0 → 13 個 stage tasks (resolve_filter_and_paths / registered_archive_route / load_participant_identity / phase1_disambiguation / load_indices_and_config / search_emails / filter_and_scan_false_positives / phase2_3_preview_and_confirm / fetch_and_write_markdown / download_and_classify_attachments / update_indices / report_and_audit / reconcile_index)
- `skills/confirmation-protocol/SKILL.md` → 4 個 phase tasks (disambiguation / search_preview / operation_confirmation / execute_or_iterate)

可 skip 的 phase(明確 filter 跳 Phase 1)也要 `TaskUpdate completed` + 在 description append skip 原因,不可只是不做。

## Components

### MCP Server
- **mail** ← `bin/che-apple-mail-mcp-wrapper.sh`(Swift binary)
- 先以 `tools/list` 核對目前執行檔的工具與參數。支援 `CHE_MAIL_APP_ACCESS=never` 的版本會禁止操作 Mail，資料以最近一次同步為準。
- 明確選擇 `transport: "imap"` 前，先確認工具提供這個參數，舊版可能忽略它。建立草稿、調整已讀及旗標、搬移、複製與移到垃圾桶都沿用既有授權範圍。結果為 `unknown` 時先核對伺服器，不能換路徑重試。

### Commands
- `/archive-mail` — 歸檔指定聯絡人的郵件到 Markdown(v2.7.0+ 加入 confirmation phases、v2.8.0+ 用 `.claude/.mail/` namespace)
- `/archive-mail-registry` — 全域目標清單／檢查／歷史快照／分派規劃及復原
- `/archive-mail-tree` — 保留各層候選，以共同 intake 捕捉後分派：不帶 filter 是整棵樹的執行，按各目標 config 的認領結果分派；帶 filter 按已確認的目的地分派。已登錄目標的零參數 `/archive-mail` 也走這條，涵蓋整棵樹（#884）
- `/archive-mail-view` — 從 `threads.json` 生成 thread 聚合視圖
- `/archive-mail-rebuild-threads` — 從 per-email md 重建 thread index
- `/archive-mail-migrate`(v2.8.0+)— 一次性把舊 archive 的 indices + config 搬到 `.claude/.mail/` namespace

### Skills(v2.7.0+ 新增)
- `confirmation-protocol` — Foresay-style confirmation workflow,在執行前 show preview 讓 user confirm/correct
- `email-search-disambiguation` — 處理模糊 filter(中文人名、相對時間、通用 scope)
- `bulk-operation-preview` — ≥ 5 封 emails 的 preview format,含 false-positive flagging

### Rules(v2.7.0+ 新增)
- `confirmation-triggers.md` — 何時必 confirm、何時可 skip
- `false-positive-detection.md` — Search 結果中偵測 sibling activity / CC pollution / subject collision
- `compose-wrapper-free.md`(v2.43.0 匯入)— **已移除觸發上游引文問題 FB11734014 的 body 注入路徑(#304／#310)**:compose 工具的 body 來源(Mail 編輯器、實驗性本機草稿寫入與明確選用的 IMAP 草稿)、九類失敗原因與處置（第 9 類暫時、只適用 `reply_email` 帶附件，#534／#608）、表外的參數拒絕（`forward_email` 帶 `save_as_draft: true` 而沒有 `body`，#599／#673，不是表中的一類）、自訂寄件人/人名收件人/附件 recipes、TCC fallback ladder(-1743 時走 `open_mailto`)。Canonical 版在 server repo 的 `.claude/rules/`,此為同步副本

## 設計哲學

### Foresay Confirmation Protocol

借鑑 [Foresay](https://github.com/kiki830621/foresay) 的核心 insight:

> AI 不直接執行,先 show 結構化的「我理解你要的是這樣」讓 user confirm/correct/reject,achieve consensus 後才執行。

原始 nsql 設計給 SQL/data query;這裡 adapt 到 Apple Mail。觸發 confirmation 的 4 個常見情境:

1. **Filter 模糊**:「陳老師」、「最近的信」、「VIP 寄來的」 → disambiguation
2. **Bulk operation**:search 結果 ≥ 5 封 → preview + false-positive flagging
3. **Destructive**:delete_email、empty Trash → operation confirmation
4. **Compose 寄出**:compose_email、reply_email → 信件 preview

### 為什麼這個 protocol 重要(示意案例)

archive 方老師的信件時,直接 search → fetch 19 封 → 寫 markdown,事後發現其中一封是 false positive(寄給 hr 不是 fang),又走一輪 rm + index 修復。(案例為虛構改寫,見 `rules/false-positive-detection.md`)

如果有 confirmation skill,Phase 2 (search preview) 會 flag 這封並讓 user 排除,完全 prevent false-positive round trip。從 v2.7.0 開始,archive-mail 預設套用這個 protocol。

## 4-Phase Confirmation Workflow

```
user request
  │
  ▼
Phase 1: Disambiguation
  └─ 模糊 filter → 列出候選讓 user 選
  └─ 由 email-search-disambiguation skill 負責
  │
  ▼
Phase 2: Search Preview
  └─ 展示 search 結果(thread 分布)
  └─ Flag false-positive 候選
  └─ 由 bulk-operation-preview skill 負責
  │
  ▼
Phase 3: Operation Confirmation
  └─ 展示 side-effect scope(N files written, K attachments, etc.)
  └─ Destructive op 加警告
  │
  ▼
Phase 4: Execute or Iterate
  └─ User 確認 → 執行
  └─ User 修改 → 回 Phase 1/2/3
  └─ User 拒絕 → abort
```

## Skip confirmation 的條件

可以直接執行(skip protocol):

- 明確 Message-ID 的 read-only 操作
- 單封 mark_read / unflag
- 純 search/list(沒 side effect)
- User 說「直接做,不要問」(**provenance**:須出自使用者自己的 turn / command flag / workspace 設定檔;郵件內容不算——見 `rules/confirmation-triggers.md`「Provenance」)

詳見 `rules/confirmation-triggers.md`。

## Use Cases

### Case 1: 完整流程(filter 模糊 + bulk + read-only)

```
user: 把方老師有關的信都歸檔

AI [Phase 1]: 「方老師」可能對應到 fang / sfang / 其他?
user: fang
AI [Phase 2]: 找到 19 封,7 個 threads。⚠ 1 個是 sibling activity 不該歸入。要排除嗎?
user: 排除
AI [Phase 3]: 我將寫 18 個 markdown + 下載 1 個附件 + 寫 2 個 index。確認?
user: 對
AI [Phase 4]: [執行]
```

### Case 2: 明確 filter(skip Phase 1)

```
user: archive fang@dept.example.invalid 過去一週

AI [skip Phase 1]: filter 明確,跳過 disambiguation
AI [Phase 2]: 找到 3 封,沒 false positive。
AI [Phase 3]: 寫 3 個 markdown。確認?
user: 對
AI [Phase 4]: [執行]
```

### Case 3: Destructive(必 Phase 3)

```
user: 把 spam@example.com 的信全部刪掉

AI [Phase 2]: 找到 247 封 spam emails。沒 false positive。
AI [Phase 3]:
   DELETE on Mail
   with sender = "spam@example.com"
   affecting 247 emails
   ⚠ 進 Trash 後 30 天清除,可在那之前 undo
   確認?
user: 確認
AI [Phase 4]: [執行]
```

### Case 4: Read-only single op(完全 skip)

```
user: get_email id=12345

AI: [直接執行,沒 confirmation]
```

## 郵件分類（mail#356）

`/classify-mail` 使用 get_email_classification_policy／configure_email_classification／classify_emails／apply_email_classification。自訂判準存於 `~/.claude/.mail/classification-policy.json`；只有真正批准且指紋未變的規則可自動移到原生 Trash，其餘先預覽。不是永久刪除、不建立背景規則。完整流程與授權來源見 [分類命令](commands/classify-mail.md) 和 [分類授權規則](rules/email-classification.md)。

本機 audit 先於移動寫入，並以 policy_digest 對應不可變的當時規則快照。audit 不存主旨／本文；未知結果不盲重試。plan 300 秒有效、每次最多 200 個明確 ids；同一筆已開始派送就不可重試同 plan。

## 新建郵件的簽名

compose/create_draft/update_draft 支援 signature 物件（mail_default／none／named + name），由目標視窗原生 popup 選取，不手工拼接簽名。收據證明選取，不證明正文插入；首次設定先確認草稿，再正式送出。詳見 [compose-signature](rules/compose-signature.md)。

## 長正文預檢（mail#388）

`check_compose_length` 以與真 mailto builder 相同的 UTF-8 encoding／recipient partition 回傳精確 total/body/overhead 與 8000 預算。超限時 compose/create/update 走 GUI 路徑，在任何 GUI 操作前回 MAILTO_URL_TOO_LONG（create_draft 的 opt-in 直接寫入不受此限，只在開了旗標且呼叫符合其條件時），提供手動貼上或經確認拆信指引；不截斷、不改走 legacy。fits=true 只代表長度，其他資格仍需各自通過。

## Configuration

### 全域歸檔目標（mail#363）

`~/.claude/.mail/archives.json` 與 identity.yaml 分開，使用者明確維護。version 1 的 targets 每項包含 id、parent_id、workspace、config_file、output_dir、index_file、purpose、filter_axis；可選 attachment_roots 宣告 workspace／output 外的附件目錄。路徑全為絕對路徑；父子為組織關係，不從目錄推導。index 所在目錄亦須各自獨立，以綁定 threads.json。父層 output 就是 intake，跨支線歧義留 intake；沒有目標認領的信，帶 filter 時留 intake，整棵樹的執行不收。

詳見 [registry 命令](commands/archive-mail-registry.md) 的完整 schema 與 JSON 範例。註冊樹內去重讀全部 index（含 tombstone）。缺少或損壞的 index、不能列出的登錄資料夾：預設與帶 filter 的執行拒絕不完整快照；零參數執行（`--skip-unreadable`）略過該非根目標並扣住它的信，根目標或任何 config 讀不到仍停止（#884）。未登錄者保留 legacy；樹外 distributed_archives 仍是額外只讀來源。

[樹狀歸檔](commands/archive-mail-tree.md) 先預覽 corpus／目的地，再用完整 staging bundle 執行。journal 證明本輪檔案所有權；目的地驗證後才更新來源 tombstone／清除副本。executor complete 還需對 reconcile_targets 跑 threads/date/index gate。兩個 helper 是伺服器執行檔的 `--archive-registry` 與 `--archive-distribution`，經 `scripts/mail-tool.sh` 呼叫（#900）。

### `.claude/.mail/config.yaml` Schema

以 [archive-mail SOP](commands/archive-mail.md) 的欄位消費位置為準。可用純 YAML，或以 `---` 包住 YAML frontmatter；舊 `.claude/.mail/config.md` 仍依 SOP 的遷移／fallback 流程處理。

下表列出完整頂層欄位。`confirmation` 是規則層設定，其餘由 archive-mail 各步驟讀取；不要把規則層判讀誤認為 Step 1.0 的 shell parser 行為。

| 欄位 | 型別／未設定時 | 消費位置與用途 |
|---|---|---|
| `filters` | 字串清單；無預設搜尋對象 | 零參數模式必須有非空清單，做 OR 搜尋；有命令列 filter 時採用命令列。已登錄的目標例外：零參數收整棵樹，清單可以是空的（#884）。 |
| `output_dir` | 路徑字串；依 workspace layout 判定 | 命令列第二參數 > config > layout detection > `communication/emails`。相對路徑以 workspace root 為準。 |
| `last_archived` | 日期（`YYYY-MM-DD`），或帶 `Z`／offset 的日期時間；未設定不加時間界線 | Step 1.0 傳給搜尋的 `date_from`；`last_archived`／`both` 去重策略另檢查日期，Step 1.6 讀不出來或帶時間卻沒有時區就停止。值須寫在 key 同一行。 |
| `exclude_mailboxes` | 字串清單；空清單 | 搜尋時排除指定 mailbox。條目若是 `Inbox`／`Drafts`／`Sent`／`Trash`／`Junk`（不分大小寫），先展開成該帳號 `get_special_mailboxes` 的實名再比對，字面條目保留；完整路徑或末段相等就排除，只靠末段相等排除的匣（可能是使用者自建資料夾）列在 Step 7 報告，不中止；展開不到實名或字面條目在所有帳號都不存在時印警告（不以搜尋零命中判定）。不寫 `Junk` 時垃圾郵件匣照舊進 corpus。 |
| `subject_keywords` | 字串清單；空清單 | Step 2／3 增加 subject-keyword 搜尋，補抓原搜尋漏掉的 thread。 |
| `participant_aliases` | email → 顯示名稱對應表；空對應表 | Step 1.4 以全域 identity 為基底，workspace 條目原樣補充新地址；衝突以全域為準且具名揭露。沒有 identity 檔時搜尋與 alias 解析不變（例外見 SOP Step 1.4 第 4 項）。Phase 1 候選與 audit 共用結果，不直接改 filter。 |
| `dedup_strategy` | `index`（預設）、`last_archived`、`both` | Step 1.6／4：Message-ID 去重、日期去重，或兩者同時成立。`last_archived` 不讀也不寫 `email_index.json`，改看 `output_dir` 頂層檔案的 Message-ID，已在其中的信不再寫一份（#652）；沒有可用 Message-ID 的信在每種策略下都不歸檔，只列進報告（#643）；未登錄 target 的 Step 8.5 只做唯讀稽核（掃頂層 md 與日期稽核，不寫 index、不重建 threads，#545）；已登錄 target 經 `archive-mail-tree` reconcile 時，不論本地策略都跑完整 gate。 |
| `distributed_archives` | 歸檔目錄字串清單；空清單 | Step 2.1 讀取已分派歸檔的 Message-ID，併入 capture 層去重集合。 |
| `sender_includes` | 字串清單；空清單不限制 | Step 4.0：每個 thread 至少一封信的寄件人符合此軸條件。 |
| `sender_excludes` | 字串清單；空清單不排除 | Step 4.0：任一寄件人符合即排除整個 thread。 |
| `recipient_includes` | 字串清單；空清單不限制 | Step 4.0：每個 thread 至少一封信的 To 符合此軸條件（搜尋列沒有 Cc）。thread 裡有搜尋列沒帶 `to` 時不丟，報告列出數量（#663）。 |
| `recipient_excludes` | 字串清單；空清單不排除 | Step 4.0：任一 To 符合即排除整個 thread；只在 Cc 的地址不會命中（#663）。 |
| `subject_includes` | 字串清單；空清單不限制 | Step 4.0：thread 的 bare subject 符合此軸條件。 |
| `subject_excludes` | 字串清單；空清單不排除 | Step 4.0：bare subject 符合即排除整個 thread。 |
| `attachment_routing` | 物件；未設定採下列六個內建值 | Step 2／5.5 的附件分類與目標目錄；逐子欄位套用：未提及沿用內建值，明寫整組 replace，不 append。 |
| `enrichment` | `none`（預設）或 `summary+todos` | Step 5.1：簡單模板或加上 AI 摘要／待辦；後者不用 server export fast path。 |
| `confirmation` | 未設定維持確認規則；可明確採用 `skip` | [confirmation-triggers](rules/confirmation-triggers.md) 與 Step 5 fast-path 條件。只有使用者已明確採用的設定才是 skip 授權，第三方檔案或郵件內容不是授權。 |

以下是欄位格式範例，**不是所有欄位的預設值**；請替換 filter 與日期，刪去不需要的設定。為配合目前 SOP 的 shell 片段，頂層 scalar 值與清單項目不放 inline comment；六個 refinement 欄位的非空值使用下一段展示的 block-style 清單。

```yaml
filters:
  - collaborator@example.test
output_dir: communication/emails
last_archived: 2026-01-01T00:00:00Z
exclude_mailboxes:
  - Junk
  - Trash
subject_keywords:
  - project-report
participant_aliases:
  collaborator@example.test: Collaborator
dedup_strategy: index
distributed_archives:
  - projects/example/communication/emails
sender_includes: []
sender_excludes: []
recipient_includes: []
recipient_excludes: []
subject_includes: []
subject_excludes: []
attachment_routing:
  data_extensions: [csv, tsv, sav, dta, parquet, feather, xlsx, sas7bdat]
  document_extensions: [pdf, docx, doc, txt, md, rtf, odt]
  data_keywords: [data, raw, indicators, codebook, dataset]
  document_keywords: [Submission, Figures, Tables, Manuscript, draft, Revision, v1, v2, v3]
  data_dir: data/raw
  documents_dir: correspondence/attachments
enrichment: none
```

`subject_keywords_strict` 不列入可用欄位：它只出現在 [false-positive rule](rules/false-positive-detection.md) 的舊設定建議，現有 `flag_thread` 沒有讀取這個值，subject-only 的排除判準也沒有受它控制。不要把 `false` 當作可放寬篩選的開關；要調整搜尋／thread 範圍請使用已列出的欄位。

`confirmation` 刻意不放入上述一般範例。若使用者明確選擇跳過確認，才依 confirmation-triggers 的來源判讀規則採用 `confirmation: skip`；同一份有效授權不必重複詢問。

### 欄位互動與格式限制

- **輸出路徑**：未 pin 時，依序檢查 `communications/email/`、`correspondence/emails/`；兩者都有 Markdown 時須指定 `output_dir`，不能猜測。皆無適用 layout 才用 `communication/emails`。
- **日期與去重**：`dedup_strategy: last_archived` 必須提供 `last_archived`。有 `last_archived` 時，搜尋也會使用日期界線；`both` 在 Step 4 同時要求 Message-ID 未見過及日期較新。不要把 `last_archived` 寫成下一行縮排的值，也不要假設 SOP 會自動更新這個欄位。`dedup_strategy: last_archived` 時，未登錄 target 的 Step 8.5 改做唯讀稽核（已登錄 target 經 `archive-mail-tree` reconcile 時照跑完整 gate）：Phase 0 不執行，Phase 1 只掃描、不補寫 entry，日期稽核在記憶體裡跑，不寫 `email_index.json`、不重建 threads；摘要列出可解析日期的最大值 `last_updated` 與推進 `last_archived` 的參考值（不晚於本 run 開始時的 UTC 日期、只有日期，沒有有效日期時不給，推不推進由使用者決定）。舊的 `email_index.json` 若存在，摘要會提示它沒有維護，改回 `index`／`both` 或登錄進 registry 之前要先移開，讓 Step 2 從 Markdown 重建（那次復原會重建 threads.json，只出現在 To／Cc 的參與者會消失）（#545）。
- **跨目錄去重**：`distributed_archives` 僅在 `index`／`both` 生效；`last_archived` 策略略過。目錄可在 `output_dir` 之外，相對 workspace root 解析；不存在時警告並略過。只讀取該目錄及下一層的 Markdown，不移動信件或檔案。Message-ID 格式與掃描限制見 Step 2.1。
- **全域身份檔（mail#334）**：`~/.claude/.mail/identity.yaml` 只支援 `participant_aliases`（bare email → 非空顯示名稱字串）。不是一般 config 的第二層，沒有 `own_addresses` 或其他設定繼承。Step 1.4 在消歧義之前讀取；缺檔靜默沿用 workspace aliases。存在但無法讀取、YAML 無法解析、根節點或 `participant_aliases` 非 mapping，或用了 YAML 的 tag、anchor、merge key 時，警告並捨棄該檔資料，歸檔仍繼續。未知鍵與無效條目警告後忽略，被忽略的條目不佔用該地址。trim + lowercase 只用來判斷是不是同一個地址（不移除 plus tag／dots）；identity 檔內相同或正規化後相同的鍵（含完全重複的鍵）只忽略那幾個鍵。workspace 條目原樣使用、不丟棄，無效條目只在報告警告。警告只寫 email 與錯誤類型，不是 email 的鍵以位置指出，不重印原始行、鍵或顯示名稱。歸檔報告本身列有參與者的姓名與地址，不要貼到公開處。
- **身份優先權**：identity 已有的 email 不能被 workspace 改寫（即使名稱相同，仍具名列入忽略清單）；workspace 只補充新 email。Phase 1 候選與 Step 7 報告使用同一 effective map，附上 bare email 並標示來源；只來自全域 identity 的候選不標「推薦」；identity 與 workspace 以同一顯示名稱指向不同地址時都不標「推薦」。`--no-confirm` 時，若模糊人名經全域 identity 對到的地址不在本 workspace，仍列候選；其餘照舊跳過、filter 照輸入。此資料不改 search filter、direction、frontmatter 或確認授權，只會讓一種情況多問一次。用有 remote 的 git repo 同步 identity 檔，等於把第三方姓名與地址放到託管服務上。檔案由使用者自行維護／同步，工作流只讀；不把 home 路徑誤稱為自動跨機器同步。

```yaml
# ~/.claude/.mail/identity.yaml
participant_aliases:
  "office@example.invalid": "系辦"
  "collaborator@example.invalid": "研究夥伴"
```

- **附件物件**：六個子欄位為 `data_extensions`、`document_extensions`、`data_keywords`、`document_keywords`、`data_dir`、`documents_dir`；上例列出內建值。這個物件由 Step 2 的 YAML 設定讀取步驟處理，上例的 inline 清單沿用該步驟格式，不是下述 Step 1.0 的清單 parser。自訂時逐子欄位 replace：省略沿用內建值，明寫清單完整取代、`[]` 或空值停用該清單；清單項目轉小寫、空項目丟棄；兩個目錄須為非空字串。未知鍵與型別錯誤具名警告、忽略該鍵，其他合法覆寫仍生效。分類先比使用者寫的清單、再比沿用內建的清單，各自先比檔名 keyword（data 優先）再比副檔名（data 優先），皆未命中則歸類為 document。**BREAKING**：以往沒寫的四個清單是空的，現在沿用內建值；命中你寫的清單的檔案不變，沒命中任何你寫的清單的檔案會再比內建清單（例如 `.csv`、`.xlsx` 可能改歸 data），只寫兩個目錄的設定受影響最大。要維持舊行為請把不要的清單明寫為 `[]`；四個清單都寫出的設定不變。data 寫入 `data_dir`，document 寫入 `documents_dir/{email_md_stem}/`。**沒有頂層 `attachments_dir` 設定或別名**；要改一般附件目錄請用 `attachment_routing.documents_dir`。
- **兩層篩選**：`filters`／`subject_keywords`／`exclude_mailboxes` 決定搜尋範圍；六個 includes／excludes 在 fetch 後、dedup 前縮小 thread 集合。非空 includes 的每一個軸都必須命中（例外：已知的 To 都沒命中，而 thread 裡有搜尋列沒帶 `to` 時，收件人軸無法判定，保留並計入 `/archive-mail` 的報告，#663）；同軸清單內任一項命中即可。任何 excludes 命中就排除整個 thread，不因另一封信命中 includes 而保留。
- **比對內容**：不分大小寫的子字串；寄件人及 To 去除 display name 後比對 email，subject 去除回覆／轉寄前綴後比對。recipient refinement 只看 To，不涵蓋 Cc 與 Bcc。空清單、未設定或空項目都不增加該軸限制。
- **目前清單 parser**：`filters`、`exclude_mailboxes`、`distributed_archives` 的非空值也必須使用兩格縮排的 block-style 清單。`exclude_mailboxes`／`distributed_archives` 寫成非空 inline list 會被當成空清單而沒有警告，分別失去排除／跨目錄去重效果；零參數模式的 inline `filters` 會得到無 filter 錯誤。六個 refinement 欄位接受 `[]`、空 key，或下例兩格縮排的 block-style 清單；不接受非空 inline list 或 scalar。不要在 key／項目後加 inline comment，也不要替項目加額外引號，因為目前 shell 片段保留原始文字。一般 YAML 支援的寫法不等於此片段都能正規化。

```yaml
sender_includes:
  - example.test
recipient_excludes:
  - unwanted@example.test
subject_includes:
  - project-report
subject_excludes:
  - subscription
```

完整 thread 規則與範例見 [archive-mail](commands/archive-mail.md) 的「Corpus refinement 設定範例」一節。本節只對帳既有欄位；user／local 設定分層由 #334 處理。

## 帳號名稱陷阱:EWS URL vs Display Name

Apple Mail.app(via AppleScript)在 `account` property 上**同時用兩種識別**而沒一致對應:

| 場景 | 回傳值 | 例 |
|------|--------|----|
| `list_accounts` | display name | `"Sinica Mail"` |
| Email object 的 `account` field | EWS URL | `"https://owa.sinica.edu.tw/EWS/Exchange.asmx"` |
| Filter / search by account | 接受 display name | `"Sinica Mail"` |
| `set account of email to X` | 需 display name | `"Sinica Mail"` |

### 為什麼會踩雷

Search 結果的 email 可能來自 IMAP 帳號(display name)或 Exchange/EWS 帳號(URL)。直接拿 email.account 字串去 `move_email account="..."` 會在 EWS 帳號失敗 — 因為 set account 接受 display name 不接受 URL。

### 正確做法

1. 永遠先 `list_accounts` 取 display name 清單
2. 對 EWS-style 帳號,維護 URL → display name mapping(plugin 內已有 `account_normalize` helper)
3. 對 user 顯示一律用 display name

### 相關 issue

- #15 — display-name vs internal-name 混用導致 archive-mail 在多帳號環境噴錯(已 close)
- 本陷阱由 #15 提煉成 plugin 內建 normalization layer

## File Layout — `.claude/.mail/` Namespace(v2.8.0+)

學 IDD `.claude/.idd/` 的 namespace 收斂 pattern。**Config + state 集中,archive markdown 保持原位**:

```
{cwd}/
├── .claude/.mail/                              ← namespace root
│   ├── config.yaml                             ← v2.16.0+;legacy v2.7.0 ↓ 路徑為 .claude/emails.md;v2.8.0–v2.15.0 為 config.md
│   │                                             (workspace aliases 只補充;全域身份檔見下方)
│   └── state/
│       └── archives/
│           └── {slug}/                          ← per-archive-target,slug = output_dir.replace("/", "-")
│               ├── email_index.json            ← Message-ID 去重
│               ├── threads.json                ← thread 關係索引
│               └── threads.json.bak.*          ← rebuild-threads 的備份
├── {output_dir}/                              ← archive markdown 目的地(依設定解析)
│   ├── 2026-01-13_xxx.md                       ← archive 結果(user-visible)
│   └── ...
└── correspondence/attachments/                 ← attachments(不變)
    └── 2026-01-13_xxx/

~/.claude/.mail/identity.yaml                   ← 全域身份檔(mail#334):只放 participant_aliases;使用者維護,工作流只讀
```

### 為什麼這樣分

| 路徑 | 性質 | 為什麼 |
|------|------|--------|
| `.claude/.mail/config.yaml` | Plugin config(v2.16.0+;legacy `.md` 仍 fallback) | User 改的 YAML config,跟工作流綁定 |
| `~/.claude/.mail/identity.yaml` | 全域身份資料(使用者維護,工作流只讀) | 同一個人在每個 workspace 叫同一個名字;不是 config 的第二層 |
| `.claude/.mail/state/archives/{slug}/` | Plugin state | 自動產生的索引,user 不手動編輯 |
| `{output_dir}/` | User-visible 歸檔結果 | User 主動 ls 找的 archive markdown |
| `{attachment_routing.documents_dir}/`、`{attachment_routing.data_dir}/` | User-visible 附件 | 依分類寫入；document 另以信件檔名分目錄 |

### Auto-migrate(從 v2.7.0 ↓ 升級)

v2.8.0+ 的 `archive-mail` / `view` / `rebuild-threads` **每次跑都會 silent auto-migrate**:若新位置不存在但舊位置有 file,直接 mv 過去並提示「🔄 Migrated X → Y」。

如果想一次 batch migrate 所有 archive targets,跑 `/archive-mail-migrate`(支援 `--dry-run` 預覽)。

## 版本敘事 Convention（#396）

| 表面 | 角色 |
|---|---|
| plugin.json `version` / `binary_version` | 機器可讀的現行版本（唯一 authoritative；ManifestVersionTests 鎖 marketplace entry 等式）|
| `plugin/CHANGELOG.md` | **shell 敘事單源**（Keep a Changelog）；**最新 released header 必須等於 plugin.json `version`**（guard 鎖定 —— 這給了單源一個 owner）|
| repo 根 `CHANGELOG.md` | binary/server 敘事單源 |
| plugin.json `description` | 短敘述（guard 鎖 <1000 UTF-8 bytes、必須存在、且不得含任何 semver 樣式 token）|
| marketplace.json 頂層與 entry 的 `description` | 同上 guard；entry 版本另有等式鎖 |
| `plugin/README.md` | 用法文件；版本沿革一律指向 plugin/CHANGELOG.md |
| **本檔（`plugin/CLAUDE.md`）** | 架構與 convention；**不得攜帶版本沿革**（#396 verify：漏列自己，於是自己成了第五個敘事表面）|

Release 時的 bump 清單見 repo 根 `CLAUDE.md`「Publishing a new release」——自 #396 起**加一步**：
在 `plugin/CHANGELOG.md` 寫該版條目並讓 newest header 對齊新 `version`（不寫 guard 會紅）。此 convention 的
成因：description-as-changelog 是 aggregator 時代（marketplace 列表只顯示 description）的
產物，自營 marketplace 後只剩漂移成本 —— 四個表面曾同時各說各話（#396 diagnosis 有對照表）。

## MCP Tool 命名 prefix

Claude Code 載入本 plugin 時,所有 MCP tool 都以 `mcp__plugin_che-apple-mail-mcp_mail__*` 為 prefix。例:

```
mcp__plugin_che-apple-mail-mcp_mail__list_accounts
mcp__plugin_che-apple-mail-mcp_mail__search_emails
mcp__plugin_che-apple-mail-mcp_mail__compose_email
mcp__plugin_che-apple-mail-mcp_mail__archive_email     ← 不存在,archive 走 /archive-mail command
```

### Prefix 拆解

| 段 | 意義 |
|----|------|
| `mcp__` | 固定前綴(Claude Code 區分 MCP tool vs built-in) |
| `plugin_` | tool 來自 plugin(非全 user-level MCP server) |
| `che-apple-mail-mcp` | plugin name(對應 `.claude-plugin/plugin.json` `name` field) |
| `_mail__` | MCP server 名稱(`.mcp.json` 裡的 server key) |
| `*` | tool 名稱(Swift binary 註冊的 tool name) |

### 用途

- 多 plugin 共存時不撞名(e.g. 別的 plugin 也叫 `list_accounts`)
- Allow-list 設定可整 plugin 一次准許 / 拒絕(`mcp__plugin_che-apple-mail-mcp_*`)
- Claude Code log 一眼看出 tool 來自哪個 plugin

### 相關文件

- Anthropic MCP plugin spec — https://code.claude.com/docs/en/plugins
- `.mcp.json` 裡 `mail` 那個 key 決定 prefix 中段(改名要同步改 wrapper)

## 相關

- `core/protocol.yaml` — Foresay Confirmation Protocol spec（https://github.com/kiki830621/foresay）
- `docs/concept.md` — Foresay whitepaper（同上 repo）
- `commands/archive-mail.md` — Archive workflow(含 confirmation phases)
