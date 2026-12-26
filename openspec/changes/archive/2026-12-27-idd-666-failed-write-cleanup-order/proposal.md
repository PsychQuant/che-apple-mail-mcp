## Summary

直接寫入失敗時，先刪檔與移除這次建立的目錄，再 `ROLLBACK`；並補上建立目錄迴圈的測試與規格措辭（#666）。

## Motivation

#503 的審查留下三件事與幾個補充項目：

- `insert` 失敗時先 `ROLLBACK` 才刪檔。`ROLLBACK` 放掉寫入鎖並還原 `sqlite_sequence`，下一次寫入會用同一個 row id，在同一個 Drafts mailbox 就是同一個 `.emlx` 路徑。別的寫入若在這個空檔放好檔案，會被刪掉。
- 這次建立的目錄只以路徑記錄。別的程序刪除後又在同一路徑重建的空目錄也會被移除，規格與規則都沒有寫明。
- 「別的程序先建立的層不記錄」（`EEXIST`）與 `mkdir` 失敗兩個分支沒有測試；不該寫 stderr 的兩種情況也沒有測試。

## Proposed Solution

- `insert` 的失敗處理改成：刪檔、移除目錄、`ROLLBACK`。拋出的錯誤不變。`rollback()` 的順序不變。
- 目錄身分：採用 issue 的第二個選項，把限制寫進規格與規則，不加 `(st_dev, st_ino)` 比對。比對只能縮小範圍，關不掉規則已接受的競態。
- 測試專用掛點多兩個時間點：每次 `mkdir` 之前、清理做完而 `ROLLBACK` 之前。
- 規格三個情境對「移除目錄」用同一句話。

## Non-Goals

- 不改 `rollback()`、凍結段與公開 API。
- SQLite 自己結束交易時（那時鎖已經放掉）的空檔不處理，規格寫明是例外。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Tests/MailSQLiteTests/DraftStoreWriterDirectoryTests.swift`, `Tests/MailSQLiteTests/DraftStoreWriterTests.swift`, `.claude/rules/direct-write-transaction-safety.md`
