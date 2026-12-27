---
description: "從 per-email md 的 frontmatter 重建 .threads.json"
argument-hint: "[archive-dir] [--index-dir absolute-directory]"
allowed-tools: Read, Write, Glob, Bash(mkdir:*)
---

# Archive Mail — Rebuild Threads Index

掃描 archive 目錄下所有 md 檔的 YAML frontmatter，從 canonical storage 重建 `.threads.json`。

## 什麼時候用

1. **`.threads.json` 損壞或被刪除**
2. **手動修改過 md frontmatter 的 thread_key**（例如拆分長 thread）
3. **從舊版 archive 升級到 v2.6.0+**（舊 md 沒有 frontmatter，需先 backfill frontmatter 再 rebuild）
4. **想確認 `.threads.json` 和 md 檔一致**（當作 sanity check）

## 使用方式

```
/archive-mail-rebuild-threads
/archive-mail-rebuild-threads communications/emails
/archive-mail-rebuild-threads /absolute/archive --index-dir /absolute/state-directory
```

- 第一個參數（可選）：archive 目錄，預設 `communication/emails`

## 執行步驟

### Step 1: 解析參數

- `archive_dir`: 預設 `communication/emails`
- 先從參數取出可選的 `--index-dir <absolute-directory>`，存為 `INDEX_DIR_OVERRIDE`；值缺少或不是絕對路徑即報錯（`status: bad-arguments`），不把旗標當 archive_dir。未提供時設為空字串，沿用原本 slug 路徑。已登錄樹狀流程使用 registry 的 index_file 所在目錄；直接呼叫則以使用者明確指定的目錄為準。

若目錄不存在，報錯退出（`status: bad-arguments`）。

### Step 2: 解析 namespace 路徑 + 備份既有 `threads.json`（v2.8.0+）

```bash
NAMESPACE_DIR=".claude/.mail"
SLUG=$(echo "${archive_dir}" | tr '/' '-' | sed 's/^[-.]*//;s/[-.]*$//')
INDEX_DIR="${INDEX_DIR_OVERRIDE:-${NAMESPACE_DIR}/state/archives/${SLUG}}"
THREADS_FILE="${INDEX_DIR}/threads.json"

mkdir -p "${INDEX_DIR}"

# Auto-migrate legacy(silent)
if [ ! -f "${THREADS_FILE}" ] && [ -f "${archive_dir}/.threads.json" ]; then
  mv "${archive_dir}/.threads.json" "${THREADS_FILE}"
  echo "🔄 Migrated ${archive_dir}/.threads.json → ${THREADS_FILE}"
fi

# Backup existing threads.json before rebuild
if [ -f "${THREADS_FILE}" ]; then
  cp "${THREADS_FILE}" "${THREADS_FILE}.bak.$(date +%Y%m%d_%H%M%S)"
  echo "Backed up existing threads.json"
fi
```

備份不刪舊的,方便回滾。

### Step 3: 掃描所有 md 檔

用 `Glob "${archive_dir}/*.md"` 列出所有歸檔 md。

對每一個 md：

1. `Read` 檔案（只需要前 30 行，frontmatter 一定在這裡面）
2. 解析 YAML frontmatter（位於檔案最前面的 `---` 之間）
3. 提取：
   - `message_id`（必需）
   - `thread_key`（必需）
   - `in_reply_to`（可選）
   - `date`（必需）
   - `sender`（必需）
4. 若 frontmatter 缺失或必需欄位不全：
   - 記錄到 `missing_frontmatter` 清單
   - **不中斷流程**，繼續下一檔

### Step 4: 聚合成 threads 結構

**排序怎麼執行（#556）**：`thread_order`／`thread_bounds` 是 `archive-mail.md` 日期 recipe（標記 `archive-mail-date-recipe`）裡的純函式，這個指令不另寫一份。把該 recipe 存成腳本，腳本與輸入輸出檔都放在這次叫用用 `mktemp -d` 建的私有目錄（規則見 `archive-mail.md` 的〈腳本與資料檔放在私有目錄〉），輸入（每封信的 `date` 與 `file`）用 `Write` 寫成 JSON 檔，由腳本讀入後當函式引數，輸出寫成 JSON 檔再用 `Read` 讀回；信件衍生的字串只經 JSON 檔傳遞，不放進指令字串。本指令的 `allowed-tools` 沒有 python，執行 Python 時由宿主提示權限，不擴大 `allowed-tools`。**無人值守時不等待授權**：宿主沒有放行 Python（沒有人可以按允許）就視同拿不到執行能力，立刻停止，不卡住。**拿不到執行能力（宿主不放行、`python3` 不存在、recipe 執行失敗）就停止**，報 `status: order-unavailable` 與原因，不寫任何輸出、不改 `.threads.json`；**不得**退回手動比較字串或心算排序（那正是 #556 要消除的不確定性）。

建立新的 threads 物件：

```
new_threads = {}

for each valid md:
    key = md.thread_key
    if key not in new_threads:
        new_threads[key] = {
            "messages": [],
            "participants_set": set(),
            "first_message": null,
            "last_message": null
        }

    entry = new_threads[key]
    entry.messages.append({
        "message_id": md.message_id,
        "file": md.filename,
        "date": md.date,
        "sender": md.sender,
        "in_reply_to": md.in_reply_to or null
    })
    entry.participants_set.add(md.sender)
    if md.to/cc available in frontmatter → add to set
    # first_message / last_message 不在這裡累積（#556）：對 date 字串做 min/max 會排錯，見下方「後處理」

# 後處理
for key, entry in new_threads:
    # 時序排序與 first/last：一律用 archive-mail.md 日期 recipe 的 thread_order / thread_bounds，不對 date 字串排序
    entry.messages, unreadable = thread_order(entry.messages)
    report.unreadable_dates.extend(unreadable)   # 只給 Step 6 的報告，不是 thread entry 的欄位
    entry.first_message, entry.last_message = thread_bounds(entry.messages).values()
    entry.message_count = len(entry.messages)
    entry.participants = sorted(list(entry.participants_set))
    del entry.participants_set
```

**每封信排在哪裡（#644、#685）**：

- 時區已知的值依 UTC 時刻排；RFC 的 `-0000` 就是 UTC 時刻。
- 只有日期的值排在那一天的開頭；沒有時區的值依寫明的日期與時刻排。
- 整個值被拒、但仍讀得出日期與時刻的 RFC 寫法（例如時區是裸 `CST`、`KST`，或時刻後面接 `PM`）也依寫明的日期與時刻排；沒寫時刻的排在那一天的開頭。日期、年份與上下午都讀對時，與真正時刻的差距不超過那個時區的 offset；讀法與寄件人的意思不同時（例如 `PM` 寫在時區名稱後面，或 `Tue Jun 30 10:00:00 CST 0800` 的 `0800` 被當成年份），沒有這個上限。
- 其餘排在最後：讀不出是哪一天的值、ISO 開頭但整個值被拒的（例如 `2026-06-30T10:00:00 CST`），以及年份 1 或 9999 帶 offset、換算成 UTC 會超出範圍的值。

只有日期、沒有時區或時區不明的值，一天之內的先後無法從歸檔還原（歸檔只存寄件人寫的日期）。

### Step 5: 寫入新的 `.threads.json`

```json
{
  "version": "1.0",
  "last_updated": "2026-04-22T15:01:09Z",
  "rebuilt_from": "frontmatter_scan",
  "threads": { ... }
}
```

**頂層加 `rebuilt_from` 欄位**，記錄這次是從 frontmatter 重建的（而非 archive-mail 增量維護）。方便區分。

`unreadable_dates` 只進 Step 6 的報告，不寫進 `.threads.json`：thread entry 的欄位不變，這些信仍在 `messages` 裡，位置依 Step 4 的規則。

### Step 6: 輸出報告

```
═══════════════════════════════════════════
Rebuild Threads Index
═══════════════════════════════════════════

status: rebuilt
Archive: communications/
Scanned: 67 md files
Parsed: 65 with valid frontmatter
Skipped: 2 (missing thread_key)

Threads rebuilt: 12
  - "Aster manuscript 2025": 17 messages (2025-12-19 → 2026-01-28)
  - "Journal submission ABC-00-000": 13 messages (2025-12-19 → 2025-12-24)
  - "Overleaf template for Project Aster": 11 messages (2025-12-24 → 2025-12-25)
  - ...

Backup: .threads.json.bak.20260422_150109

Issues:
  ⚠️ 2024-07-14_Old-email.md: missing frontmatter (legacy md, needs backfill)
  ⚠️ 2024-07-14_Another-old.md: missing thread_key
  ⚠️ 2024-07-14_Odd-date.md: date unreadable (placed by the day written, and by the time if one is written; last in its thread if no day can be read or its UTC time is outside years 1-9999; kept)

═══════════════════════════════════════════
```

每個 thread 括號裡的起迄日期取自 `thread_bounds` 給的 `first_message`／`last_message`，不取排序後的第一封與最後一封（排在頭尾的可能是日期讀不出、只依寫明的日期與時刻擺放的信）；值是 `null` 時寫 `unknown`。

### Step 7: 比對新舊 index（可選 sanity check）

若舊 `.threads.json` 存在，比對新舊差異：

- 新增的 threads
- 消失的 threads（可能表示 md 被刪除）
- message_count 變化的 threads

報告 summary：

```
Diff from previous .threads.json:
  + 2 new threads (from recent archive)
  - 0 removed threads
  ~ 3 threads with message count changes
```

若有 `-` removed threads，提示使用者檢查是不是誤刪 md。

## 狀態詞（#635）

這個指令結束時只有下面三個 `status`，只有這些，不得依性質相似類推。工具本身失敗（`mkdir`、`cp`、寫檔失敗）不是這裡的狀態：照實回報工具的錯誤，不寫 `status:` 行，也不另造詞。

| status | 出口 | 意思 | 留下什麼 |
|--------|------|------|----------|
| `rebuilt` | Step 6 | 重建完成 | 新的 `threads.json` 與 Step 2 的備份 |
| `bad-arguments` | Step 1 | `--index-dir` 缺值或不是絕對路徑，或 archive 目錄不存在 | 什麼都沒寫 |
| `order-unavailable` | Step 4 | 拿不到排序的執行能力 | `threads.json` 未重建；Step 2 可能已搬移 legacy 檔並留下備份 |

## Legacy md 的 backfill 策略

舊版 archive（< v2.6.0）的 md 沒有 frontmatter。本 skill 不會自動 backfill，但會列出需要 backfill 的檔案。

使用者可以：

1. **手動加 frontmatter**（最保險）
2. **自動推斷並 backfill**：未來版本可提供 `--backfill` 旗標，從 md 內的 `## 元數據` 表格 + 檔名推斷 frontmatter
3. **接受部分覆蓋**：rebuild 跳過沒 frontmatter 的 md，只用新 md 重建 index（舊 md 就不在 index 裡，但檔案仍在）

## 注意事項

- **不修改 md 檔**：純讀取
- **覆蓋 `.threads.json`**：舊的會先備份
- **等冪**：重複執行結果相同（前提是 md 沒變）
- **跑完後建議 review**：比對 `Threads rebuilt` 數量是否合理

## 與相關 skill 的關係

| Skill | 做什麼 |
|-------|--------|
| `/archive-mail` | 存入 per-email md + 增量維護兩個索引 |
| `/archive-mail-view` | 讀 `.threads.json` 生成聚合視圖 |
| `/archive-mail-rebuild-threads` | **本 skill** — 從 md frontmatter 重建 `.threads.json` |
