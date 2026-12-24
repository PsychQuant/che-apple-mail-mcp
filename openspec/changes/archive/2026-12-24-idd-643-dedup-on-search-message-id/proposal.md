## Why

`/archive-mail` 用 Message-ID 去重，但 Step 3 沒有說列上的 `message_id` 從哪裡來。`search_emails` 預設不回這個欄位，Step 4.1 讀 `email["message_id"]` 就會中斷（#643）。`last_archived` 沒有 index，日期讀不出來的信每次執行都再寫一份（#652）。合併時另一封帶相同 Message-ID 的信被丟掉而沒有紀錄（#684）。

維護者在 2026-11-17 決定：#643 與 #652 建立在 `search_emails` 的 `include_message_id`（#682）之上完成，不再逐列取原始標頭。這個欄位從 binary 5.0.0 開始有，plugin 目前的 `binary_version` 是 6.2.0。

## What Changes

- Step 3 的每一次搜尋都帶 `include_message_id: true`。
- Step 3d、4.0、4.1 是一個有測試的程序 `step4`，三種 `dedup_strategy` 走同一段程式。
- 沒有可用 Message-ID 的列不歸檔、不中斷，列進 Step 4.5 預覽與 Step 7 報告。
- `last_archived` 時，`output_dir` 頂層檔案的 Message-ID 算已歸檔。報告寫出擋下的信、掃描的檔數與時間。
- Message-ID 相同但寄件地址、日期或主旨不同的信，留一封，其餘列進報告。

## Non-Goals

- 不逐列呼叫 `get_email_headers`，不寫標頭檔。
- 不寫 `skip_message_ids_path` 檔：列上的 `message_id` 與匯出時讀到的值相同，Step 4.1 已經比對過。
- 不改 index 的格式：一個 Message-ID 仍然只有一個 entry。

## Capabilities

### New Capabilities

- `archive-mail-dedup`: `/archive-mail` 判斷哪些信是新信的規則。

### Modified Capabilities

(none)

## Impact

- Affected specs: `archive-mail-dedup`
- Affected code: `plugin/commands/archive-mail.md`、`plugin/CLAUDE.md`、`plugin/tests/test-archive-mail-recipes.py`
