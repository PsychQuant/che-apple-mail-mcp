## Summary

#476 第三次 run 第 1 輪 verify 的修正：寫入器在 commit 之前讀回草稿的收件人列並比對，另外修正幾處規格前提與測試。

## Motivation

第 1 輪報告（#476 comment 7848153965）的 Blocking：收件人的 insert 可能被 store 的 trigger（`RAISE(IGNORE)`）悄悄略過，寫入照樣 commit 並請 Mail 上傳，信件標頭有那位收件人而 `recipients` 沒有。另有 5 項 LOW。

## Proposed Solution

- `insert` 寫完收件人列後、commit 之前，讀回這份草稿的 `recipients` 列，與預期的位址列、type、position、筆數比對；不同就丟出錯誤，交易還原，呼叫走 GUI 路徑。`INSERT OR ABORT` 保留。
- 規格：空白情境限定於可照原樣寫的名字；Bcc 情境改為走一次 GUI 路徑、該路徑回傳結果時才有字尾；新增讀回比對的情境。
- 測試：略過 Cc 的 trigger 讓寫入失敗；同一個 trigger 經直接寫入路徑時沒有上傳請求、走 GUI 路徑且沒有留下東西；Cc 回滾測試的 trigger 先確認 To 列已在；`He said "hi" \ ok` 的 quoted 寫法。

## Non-Goals

- `INSERT OR ABORT` 覆蓋 trigger 內部衝突政策（follow-up）。
- 不改凍結段與 `ensureRead`。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `CHANGELOG.md`, tests
