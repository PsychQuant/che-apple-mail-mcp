## Summary

時區讀不懂、但讀得出日期與時刻的信，在 thread 裡依寫明的日期與時刻排，不再排在那一天的開頭（#685）。同時補上 #644 verify 留下的測試與文字。

## Motivation

#644 把這種值排在它寫明那一天的開頭，丟掉了寬鬆讀法已經檢查過的時刻。UTC 以西的信因此可能離真正位置約一天半，例如晚上寫的回信排到當天下午的原信之前。依寫明的日期與時刻排，只要日期、年份與上下午都讀對，誤差就不超過那個時區的 offset。另外，verify 報告列出規則文字漏掉的例外（換算成 UTC 會溢位的值、ISO 開頭但被拒的值）、`thread_order` 讀不出清單的順序，以及沒有測到的形狀。

## Proposed Solution

- 寬鬆讀法改成一個函式 `_loose_day_and_clock`，回傳日期與寫明的時刻；`to_ymd` 只取日期，結果不變。時刻後面緊接的 AM／PM 會換算成 24 小時制，否則誤差可達 12 小時；其他時區或 offset 文字不看。
- asctime 形式裡時刻之後唯一的裸數字仍當年份（`Tue Jun 30 10:00:00 CST 0800` 是 0800 年，排到最前）：與 `to_ymd` 和嚴格讀法同一條規則，不為排序另立一條，信仍列在讀不出的清單裡。
- `thread_order` 與 `thread_bounds` 每封信只算一次位置。
- spec 寫明讀不出清單的順序、檔名在一個歸檔目錄內不重複的前提，以及 `thread_bounds` 的條件是「有時區時能換算成 UTC」。
- rebuild 的排序規則移到 Step 4；rebuild 與 view 寫明溢位與 ISO 開頭的例外，並寫明起迄日期取自 `thread_bounds`。

## Non-Goals

- 不改 `parse_archive_date` 接受的形式，也不改 `first_message`／`last_message` 的意思。
- 不套用貼著時刻或超出範圍的 offset（`10:00:00+0800`）：整個值仍視為讀不出，只用寫明的時刻。

## Impact

- Affected specs: `archive-mail-thread-order`
- Affected code: `plugin/commands/archive-mail.md`（日期 recipe）、`plugin/commands/archive-mail-rebuild-threads.md`（Step 4、Step 5、Step 6）、`plugin/commands/archive-mail-view.md`（Step 4、Step 5）
- Tests: `plugin/tests/test-archive-mail-recipes.py`
