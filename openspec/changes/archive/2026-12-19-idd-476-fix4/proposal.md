## Summary

#476 第二次 run 第 2 輪 verify 留下的項目：收件人列不得被取代、幾處規格前提與措辭、名字比對改看 UTF-8 位元組、具名位址括號邊緣的換行、`create_draft` 說明的斷句與條件 6 的說明。

## Motivation

第 2 輪報告（#476 comment 7845936122）有 1 項 MEDIUM：`recipients` 用一般 `INSERT`，若 store 的鍵是 `ON CONFLICT REPLACE`，同一信箱同時在 To 與 Cc 時 To 那一列會被取代，而信件標頭仍兩個都有。另有 8 項 LOW。

## Proposed Solution

- `recipients` 改用 `INSERT OR ABORT`：會取代既有列的 store 讓寫入失敗，交易在上傳請求之前整筆還原，呼叫走 GUI 路徑。
- 規格：named-Cc token 與 receipt 情境寫明 GUI 路徑；Bcc 情境寫明 GUI preflight 會接受的輸入；`address` 比對寫成依 `address` 欄的 collation。
- 測試：REPLACE 鍵、Cc 寫入失敗時整筆還原、round trip 比對 UTF-8 位元組、具名位址括號內邊緣的換行。
- `create_draft` 說明的 #480 但書另起一句；條件 6 的說明加上空引號名字。

## Non-Goals

- 唯一鍵是 NOCASE 而 `address` 欄是 binary 的 schema、以及 `Draft` initializer 收到 Cc 在前的清單（follow-up）。
- 不改凍結段與 `ensureRead`。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/Server.swift`, `mcpb/manifest.json`, `CHANGELOG.md`, tests
