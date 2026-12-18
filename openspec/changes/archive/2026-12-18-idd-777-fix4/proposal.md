## Problem

PR #813（#777）第四輪 verify 回報 1 項 Blocking、12 項 In-scope fix，其中幾處行為規格沒有寫清楚。

## Root Cause

- 「含 `/` 的識別碼不對應帳號」沒有說明以位元組判斷；斜線後接組合符號時，以字素比對會漏掉。
- `local` 沒有說明不分大小寫；只給帳號名稱時的範圍「維持原樣」沒有寫明原樣是什麼。
- `textarea` 沒有寫明沒有 `>` 的結束標籤不算數。
- 寫入工具在 `never` 下的拒絕只有條文，沒有範例。

## Proposed Solution

補上條文與範例，程式與測試同一輪修正。

## Non-Goals

- 不把純文字替代段改成完整的 HTML 解析器。

## Success Criteria

- 每一項都有規格條文與測試；`swift test` 全數通過。

## Impact

- Affected specs: `smart-mailboxes`、`sqlite-query-engine`、`imap-mime-drafts`
- Affected code: `Sources/MailSQLite/EnvelopeIndexReader.swift`、`LocalIMAPIdentity.swift`；`Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`、`LocalMailReaders.swift`、`Server.swift`
