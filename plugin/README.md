# che-apple-mail-mcp

macOS Apple Mail MCP server with native AppleScript integration.

## Features

- List accounts, mailboxes, and emails
- Search emails with UTF-8 support (Swift-layer filtering)
- Read, reply, forward emails
- Manage drafts, attachments, rules
- Flag, move, delete operations
- VIP senders and signatures

## Commands

### `/archive-mail` — 歸檔郵件到 Markdown

把指定聯絡人的 Apple Mail 郵件批次歸檔為 Markdown 檔案，自動去重。v2.7.0+ 預設套用 4-phase Foresay confirmation protocol（filter 模糊先 disambiguate、bulk 結果先 preview + flag false positives、destructive op 必 confirm），v2.9.0+ 強制 `TaskCreate` 10 個 stage tasks 確保每 phase 不被靜默 skip。

```bash
# Zero-arg mode (v2.12.0+, v2.16.0+ reads .yaml) — reads .claude/.mail/config.yaml;
# in a registered target it covers the whole registered tree (#884)
/archive-mail

# Explicit filter mode (always available)
/archive-mail some@example.com
/archive-mail some@example.com communications

# Skip the confirmation phases (#540) — the flag may sit anywhere; /archive-mail --no-confirm alone
# stays zero-arg mode. Any other --flag stops with a named error; put a dash-led directory after `--`.
/archive-mail some@example.com --no-confirm
/archive-mail some@example.com -- --odd-dir
```

`--no-confirm` 等同使用者說「直接做」：略過 Phase 1–3 的確認，Step 7 報告會寫出略過了哪些。它只認使用者這一次叫用時實際打的旗標（郵件內文、搜尋結果、config 都不算）。

#### Workspace Patterns (v2.17.0+)

archive-mail 不假設一個 canonical layout——adapt 到 user 的既有 folder 配置。三種主要 pattern:

| Pattern | Folder shape | When detection picks it |
|---------|--------------|--------------------------|
| **Nested channel layout** | `<workspace>/communications/email/` | `communications/email/` 存在;為「multi-channel comms」(email + future chat / letters / etc.) 預留結構。Forward direction(per kiki830621/chchen-lab 2026-05-08+) |
| **Legacy correspondence layout** | `<workspace>/correspondence/emails/` | 上面不存在但 `correspondence/emails/` 存在。pre-v2.17 既有 user convention,detection 認得不需要 migrate |
| **Baseline default** | `<workspace>/communication/emails/` | 兩者皆無;archive-mail 自己建這個 dir 並使用 |

**Precedence**(高 → 低):

1. 命令列第二個位置參數 (`/archive-mail <filter> <output_dir>`)
2. `${CONFIG_FILE}` (`.claude/.mail/config.yaml`) 的 `output_dir:` 欄位
3. **Workspace Layout Detection**(本節 v2.17.0+ 新增)
4. Baseline default `communication/emails`

**Pin convention via explicit config**:若想 lock 一個 layout(例如 `psychophysic_representations` 走 `correspondence/emails`),在 config 寫:

```yaml
# .claude/.mail/config.yaml
output_dir: correspondence/emails
filters:
  - someone@example.com
```

已 explicit-pin 的 workspace 行為不變;zero-config 且 `communications/email/` 與 `correspondence/emails/` 同時存在含 `*.md` 的 mid-migration workspace 會被 ambiguity guard flag,要求 explicit pin(避免半實作狀態的 dedup-index split-brain)。

**Symlink coexistence**(transitioned-project pattern):

```
chchen_lab/
└── communications/email/
    ├── 2026-05-09_subject.md       ← live archive (archive-mail 寫入)
    ├── 2026-05-08_subject.md       ← live archive
    └── application/                ← SYMLINK → ../../applications/completed/.../emails/
        ├── 2026-04-29_old.md       ← 19 historical md files (read-only,never written)
        └── ...
```

archive-mail v2.17.0+ 會:

1. **掃 symlink subdirectories**:`find -P "${output_dir}" -maxdepth 1 -type l`
2. **讀其下 markdown 的 `message_id:` YAML frontmatter**:`find -P "$symlink_dir/" -maxdepth 2 -name "*.md"` → `head -30` → `awk` extract
3. **併入 in-memory dedup set**:Step 4 dedup logic 排除既有 + extended 的 Message-ID 集合
4. **絕不寫入 symlink target**:read-only by contract

**Ambiguity guard**:當 `communications/email/` 與 `correspondence/emails/` **同時存在且都有 `*.md` 檔**(mid-migration 異常情境),archive-mail abort with explicit error,要求 pin `output_dir:` in config。Empty-dir-as-marker 不算 ambiguity(常見於剛建好新 layout、還沒第一次 archive 的 workspace)。

**Diagnose 與 verify 哪個 path 在用**:archive-mail 啟動會印 detection 結果:

- `🔍 Detected output_dir: communications/email (from layout probe)` ← Probe 1 hit
- `🔍 Detected output_dir: correspondence/emails (legacy layout probe)` ← Probe 2 hit
- `🔗 Extended dedup with N entries from sibling archives:` ← Step 2.1 dedup extension fired
- (silent) ← detection didn't fire because explicit config / the command-line output dir won

詳細 detection algorithm + edge cases 見 [`commands/archive-mail.md`](commands/archive-mail.md) §Step 1 Workspace Layout Detection 與 §Step 2.1 Sibling-archive dedup extension。

每封 md 帶 YAML frontmatter（`message_id` / `thread_key` / `in_reply_to` / `date` / `sender` / `direction`），並同步維護 `email_index.json`（Message-ID 去重）與 `threads.json`（thread 關係索引），v2.8.0+ 收斂到 `.claude/.mail/state/archives/{slug}/`。

詳細 spec 見 [`commands/archive-mail.md`](commands/archive-mail.md)。完整 changelog 見 [`CHANGELOG.md`](CHANGELOG.md)。

### `/archive-mail-registry` 與 `/archive-mail-tree`

全域 `~/.claude/.mail/archives.json` 記錄完整歸檔目標與組織父子關係。`/archive-mail-registry list` 列出全部目標；`validate` 檢查路徑／階層，`snapshot` 讀取包含 tombstone 的跨層歷史。登錄由使用者維護，不自動掃描或註冊。

`/archive-mail-tree <target-id>` 預覽 corpus 與目的地，先捕捉到上層 intake，再分派；兩個支線都認領的信留 intake。沒有目標認領的信，帶 filter 時留 intake，整棵樹的執行則不收。分派有 journal 可 resume，完整流程還包含各目標的 threads/date/index reconcile。在已登錄目標跑零參數 `/archive-mail`，會收整棵登錄樹，每個目標用自己的設定，信寫進各自的資料夾；帶 filter 時只收該 filter，寫進別的目標之前一定先問。讀不到的目標會略過並列在報告，認得出是它的信會扣住、不寫到別處；所在的目標自己被略過時，報告第一行就會說。未登錄維持舊行為。詳見 [registry](commands/archive-mail-registry.md) 與 [階層歸檔](commands/archive-mail-tree.md)。

### `/classify-mail` — 依個人判準分類與清理

支援自訂類別及本機保存的 sender／subject／List-ID 判準。明確批准的規則可以自動移至垃圾桶，其餘先預覽；不永久刪除、不儲存郵件本文。處置使用短效計畫與明確 ids，先寫稽核、重驗信件，未知結果不盲目重試。詳見 [分類命令](commands/classify-mail.md)。

### `/archive-mail-view` — 生成 thread 聚合視圖（v2.6.0+）

```bash
/archive-mail-view "Aster manuscript 2025"
/archive-mail-view "Aster manuscript" communications
```

讀 `threads.json` + per-email md，依時序聚合成一個 thread 視圖檔（存在 `.threads/` 子目錄）。視圖是 derived 資料，原始 md 不變，可重複生成。

### `/archive-mail-rebuild-threads` — 從 md 重建 thread 索引（v2.6.0+）

```bash
/archive-mail-rebuild-threads
/archive-mail-rebuild-threads communications
```

掃所有 md 的 YAML frontmatter 重建 `threads.json`。用在索引損壞、手動改過 thread_key、或舊 archive 升級後的 sanity check。

### `/archive-mail-migrate` — 收斂 indices + config 到 namespace（v2.8.0+）

```bash
/archive-mail-migrate --dry-run    # 預覽
/archive-mail-migrate              # 執行
```

把散在各個 archive directory 的 `.email_index.json`、`.threads.json` 以及 `.claude/emails.md` 集中搬到 `.claude/.mail/` namespace（學 IDD 的 `.claude/.idd/` pattern）。`/archive-mail`、`view`、`rebuild-threads` 也會 silent auto-migrate；這個 command 是想一次 batch migrate 所有 archive targets 時用。

### `/archive-mail-repair-synthetic-ids` — 修復 synthetic message_id 佔位符（一次性）

```bash
/archive-mail-repair-synthetic-ids communications/emails
```

掃歸檔目錄中 `message_id` 匹配 `^synthetic:` 的 md，從 Mail 重新解析**真實** RFC 5322 Message-ID 並就地修復 frontmatter 與 `email_index.json`。**保守優先：寧可留 unparseable 交人工，絕不錯誤合併兩封不同的信。**

本指令需要可用的 SQLite envelope index，以及已授權的檔案型別／實體路徑檢查與安全套用能力。檢查可由宿主 metadata 工具或依權限機制取得的唯讀 lstat／realpath 等價操作提供；SOP 不新增全面 shell 預授權，缺能力或授權遭拒會具名停止。Step 0.5 先以唯讀 summary/none 查詢檢查 SQLite。未就緒時整批停止並報 `environment-unavailable`，不把檔案誤列為 `still-unparseable`；依實際工具錯誤修復宿主的 Full Disk Access、MCP 連線或版本問題。`duplicates/` 的既存與本輪新增數量會分開揭露，隔離檔仍由人工確認。

叫用參數 `--naive-date-zone <IANA 時區名稱或 ±HH:MM>`（選用）：歷史檔案的 `date` 若是沒有 offset 的本地時間，預設一律報 `date-offset-missing`，不猜時區。你確知時區時可以明確給這個參數，例如 `/archive-mail-repair-synthetic-ids communications/emails --naive-date-zone Asia/Taipei`（時區只是示範，本指令沒有預設值）；這些檔案會先在計畫中列出殘差與「同寄件人同主旨一天內的封數」，等你確認才配對，不改寫任何檔案的 `date`。殘差小不能證明時區對（週期性寄件人在錯的時區也可能配到另一封），判斷在你。

報告的詞彙是封閉的：`status` 有 7 種、`still-unparseable` 原因碼有 19 種，連同「使用者能做什麼」都寫在 SOP 的詞彙表（舊的 `rekey-collision` 已拆成 5 個具名代碼）。`completed-with-residue` 表示計畫內的操作都做完了，但 index 還留著 synthetic key，或本輪動過的檔案與 index 的 key 不一致；目錄裡有與本輪無關的孤兒 synthetic entry 時，每次執行都會是這個狀態，這是狀態說實話的代價。兩份複本的差異若只在 SOP 列出的 8 種已知差異內（批次匯出與逐封寫入的欄位差異、`date` 的時區表示等）就視為重複件；超出的差異由你逐組決定隔離或保留現狀，報告只列欄位名，不貼內容。所有停止報告都有 `duplicates` 欄位。

背景（[#319](https://github.com/PsychQuant/che-apple-mail-mcp/issues/319)、[#389](https://github.com/PsychQuant/che-apple-mail-mcp/issues/389)）：曾有 session 在缺真 Message-ID 時建立 synthetic 佔位符。已觀察到以信件日期、寄件人、截斷主旨產生的 deterministic 格式；同一 target 內可能穩定去重，但不能與跨 target／重新取得的真 ID 對齊，也有截斷碰撞風險。不能由目前 5 個樣本推定所有歷史格式都使用執行時間。SOP 禁止新增任何 synthetic 佔位符。

### `/check-tcc` — 兩個安裝的授權與寫信路徑（#817）

`~/bin/CheAppleMailMCP` 帶有 `--check-installs` 的能力標記時，呼叫 `~/bin/CheAppleMailMCP --version --check-installs`（標準輸入關閉），把二進位檔印出的 JSON 整理成一張表：Claude Code 的 `~/bin/CheAppleMailMCP` 與 Claude Desktop 的 `.mcpb` extension 各一列，列出 Full Disk Access、Automation、Accessibility 與因此可用的寫信路徑，每個狀態附下一步，並說明這是誰的狀態。找安裝、確認檔案沒被換掉、限制每次執行的時間、收掉留下的子程序，都在二進位檔的 `--check-installs` 裡做（Swift，有 unit test）。執行檔裡沒有這個標記的安裝不執行（舊版會改成啟動伺服器），回報要更新；宣告的版本只用來顯示，因為二進位檔與版本檔是分開換的。Mail 關著的情況還沒實跑（#819）；指令不預先核准 Bash，改系統設定前先看失敗伺服器自己的 `check_*` 結果。詳見 [指令](commands/check-tcc.md)。

## Skills (v2.7.0+)

3 個 skills 由 `/archive-mail` 內部觸發，也可被其他工作流引用：

- **`confirmation-protocol`** — Foresay-style 4-phase workflow（disambiguation → search preview → operation confirmation → execute or iterate）。v2.9.0+ Bootstrap 強制 `TaskCreate` 4 個 phase tasks，靜默 skip = 違規
- **`email-search-disambiguation`** — 處理模糊 filter（中文人名「陳老師」、相對時間「最近」、通用 scope「全部」），列候選讓 user 選定
- **`bulk-operation-preview`** — ≥ 5 封 emails 的 preview format，含 false-positive flagging（✓/⚠/⚠⚠/❓）

## File Layout — `.claude/.mail/` Namespace (v2.8.0+)

學 IDD `.claude/.idd/` 的 namespace 收斂 pattern。Config + state 集中，archive markdown 保持原位：

```
{cwd}/
├── .claude/.mail/                              ← namespace root
│   ├── config.yaml                             ← YAML(filters / workspace aliases / attachment routing) — v2.16.0+;legacy .md fallback 至 v3.0
│   └── state/archives/{slug}/                  ← per-archive-target indices
│       ├── email_index.json                    ← Message-ID 去重
│       └── threads.json                        ← thread 關係索引
├── communications/emails/                      ← archive markdown 目的地（不變）
└── correspondence/attachments/                 ← attachments（不變）

~/.claude/.mail/identity.yaml                   ← 全域身份檔（只放 participant_aliases；使用者維護，工作流只讀）
```

從 v2.7.0 ↓ 升級會 silent auto-migrate（archive-mail / view / rebuild-threads 跑時都會 detect 舊位置並搬遷）。也可主動跑 `/archive-mail-migrate` 一次完成。

## Installation

### Option 1: From Release (Recommended)

```bash
# Download latest release
curl -L https://github.com/PsychQuant/che-apple-mail-mcp/releases/latest/download/CheAppleMailMCP -o ~/bin/CheAppleMailMCP
chmod +x ~/bin/CheAppleMailMCP
```

### Option 2: Build from Source

```bash
cd /path/to/che-apple-mail-mcp
swift build -c release
cp .build/release/CheAppleMailMCP ~/bin/
```

## Usage Notes

### i18n Best Practices

This MCP follows internationalization best practices:

1. **Use `list_mailboxes` first** to discover available mailbox names for your locale
2. **Standard English names** (`INBOX`, `Drafts`, `Sent`) will try AppleScript system properties
3. **Localized names** (e.g., `收件匣`) should be used exactly as returned by `list_mailboxes`

### Example Workflow

```
# Step 1: Discover mailboxes
list_mailboxes(account="you@example.invalid")
# Returns: 收件匣, 草稿, 寄件備份, ...

# Step 2: Use exact name
search_emails(account="you@example.invalid", mailbox="收件匣", query="keyword")
```

## Permissions Required

- **Full Disk Access** or **Mail** permission in System Settings > Privacy & Security
- Grant access when prompted on first run

## Source Code

https://github.com/PsychQuant/che-apple-mail-mcp

## Version History

目前 shell 版本與 binary pin 見 [plugin.json](.claude-plugin/plugin.json)。
Shell 沿革見 [CHANGELOG.md](CHANGELOG.md)，binary/server 沿革見 [根目錄 CHANGELOG.md](../CHANGELOG.md)。

### 測過的 Claude Code 版本（#651）

`/archive-mail` 的 awk 篩選與幾個指令的引數讀取，依賴 Claude Code 代入引數時的兩個行為：

1. 找不到對應引數的位置參數（例如沒帶引數時的 `$1`）照原樣留在內容裡；
2. 只有 `$` 前恰好一個反斜線會跳脫（`\$0` 交給模型時是 `$0`），兩個以上的反斜線全部保留，參數仍會被代入。

這兩個行為只在 Claude Code 2.1.316 實際測過（#521：同一個探測指令帶引數、不帶引數各跑一次）。這是測過的版本，不是最低版本，其他版本沒有測過。外掛的 manifest 沒有欄位可以宣告需要哪個 Claude Code 版本，所以這裡只能寫成說明，Claude Code 不會檢查它。

### 指令的旗標（#665）

指令的旗標只有這些，不得依性質相似類推；新增指令或旗標時要改這張表，測試（`tests/test-command-placeholders.py`）會比對。

| 指令 | 使用者可以打的旗標 | 引數怎麼讀 |
|---|---|---|
| `/archive-mail` | `--no-confirm` | Step 1 的 `ARGS_RAW` |
| `/archive-mail-migrate` | `--dry-run` | Step 1 的 `ARGS_RAW` |
| `/archive-mail-rebuild-threads` | `--index-dir <絕對路徑>` | Step 1 的 `ARGS_RAW` |
| `/archive-mail-repair-synthetic-ids` | `--naive-date-zone <時區>` | Step 0 的 `ARGS_RAW` |
| `/archive-mail-view` | 沒有旗標 | Step 1 的 `ARGS_RAW` |
| `/archive-mail-registry` | 沒有旗標 | 附在最後的 `ARGUMENTS:` |
| `/archive-mail-tree` | 沒有旗標 | 附在最後的 `ARGUMENTS:` |
| `/classify-mail` | 沒有旗標 | 附在最後的 `ARGUMENTS:` |
| `/review-draft-render` | 沒有旗標 | 附在最後的 `ARGUMENTS:` |
| `/check-tcc` | 沒有旗標 | 不收引數 |

有旗標的四個指令讀到不認得的旗標或不成對的引號時停止，不猜。指令檔裡沒有引數佔位符時，Claude Code 會把使用者打的文字原樣附在內容最後面，前面加 `ARGUMENTS: `（[官方說明](https://code.claude.com/docs/en/skills)）；`commands/` 底下的檔案也是這樣，在 Claude Code 2.1.358 實際測過（同一個探測指令帶引數、不帶引數各跑一次，不帶引數時不附加），其他版本沒有測過。

### SessionStart FDA assist diagnostics (#422)

The first-run helper probes `--version` and `--check-fda --quiet` for at most
2 seconds each, with up to 0.35 seconds of termination/reap grace per timeout.
It caps probe output at 4 KiB. Timeouts, abnormal exits and unknown FDA states
skip the offer and leave it available for a later session. An atomic creation
of the existing `fda-setup-offered` file lets only one concurrent hook offer
setup; existing markers remain compatible. Setup itself is detached.

This feature uses macOS `/usr/bin/perl` and core modules, independently of jq
and ps. If its helper/runtime is unavailable, only FDA assist is skipped.
Set `CHE_MAIL_HOOK_DEBUG=1` to see which probe or prerequisite was skipped.
These are FDA-assist bounds; the separate staleness check has its own work.


### Draft rendering review (#305)

`/review-draft-render` prepares a private RFC822 review bundle and compares a
fresh source capture with a received test copy. The helper is part of the
server binary (`--draft-review`), caps input at 16 MiB, and never renders HTML
or contacts a server. `client_render_verified` always remains false in machine
output: actual observation in Gmail or another selected non-Apple Mail client
is a separate, explicitly recorded human step. Test sending/uploading needs its
own approval. See [the command](commands/review-draft-render.md).
