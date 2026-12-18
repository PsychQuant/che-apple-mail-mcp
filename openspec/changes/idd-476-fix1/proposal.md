## Summary

#476 第 1 輪 verify 的修正：顯示名怎麼寫進標頭改由名字本身決定，收件人條件依序檢查，並補上測試與工具說明的範圍。

## Motivation

第 1 輪 verify（#476 comment 7834855719）找到 4 項 Blocking：以字串搜尋判斷是否已編碼，讓含 `=?utf-8?` 的長 ASCII 名字寫出超過 998 octets 的行；看起來像 encoded word 的短名字會被讀成別的名字；`r-must-direct-db.md` 沒有更新；條件 5 與 6 沒有依序檢查。另有 RFC 2047 的 76 字元行長、折行規則與規格不符、幾項測試缺口，以及工具說明沒有把 GUI 路徑才有的行為標明。

## Proposed Solution

- 名字只有在全是可列印 ASCII、不含 `=?`、不超過 200 octets 時照原樣寫（有 RFC 5322 特殊字元時加引號）；其餘一律寫成 RFC 2047 `B` encoded words。名單裡只要有 encoded 的名字就每行一個 mailbox，該名字的角括號位址另起一行，讓含 encoded word 的行不超過 76 字元。`encodedWords` 只在單一字元本身超過一個 word 的容量時才在 scalar 之間切開。
- 條件 5 對 To 與 Cc 全部檢查完，才檢查條件 6。
- 規格寫明位址比對依 store 自己的鍵（位址不分大小寫），位址去掉前後空白後存。
- 測試：惡意名字表的三項不變式（998 octets、76 字元、用 repo 的 RFC 2047 decoder 還原）；混合不合格的條件順序；上傳請求失敗後帶名 To／Cc 草稿在 GUI 路徑前已還原；Bcc 經 orchestration 的結果字尾；quoted-pair 名字；寫入失敗的測試改在 `.filePlaced` 丟出指定錯誤。
- `create_draft` 說明把 GUI 填入、剪貼簿、收件人回讀限定為 GUI 路徑；`r-must-direct-db.md` 例外段寫明 #476。

## Non-Goals

- 不改 `From:` 的 `formatMailbox`、凍結段與 `ensureRead`。
- `rollback()` 不刪 `addresses` 列（#628）。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/Server.swift`, `mcpb/manifest.json`, `.claude/rules/r-must-direct-db.md`, `CHANGELOG.md`, tests
