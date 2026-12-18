## Problem

PR #813（#777）第五輪 verify 回報 1 項 Blocking（第四輪的修正讓純文字替代段的掃描變成平方時間）與 7 項 In-scope fix。

## Root Cause

- 第四輪讓每個看起來像 `textarea` 結束標籤的片段都往後掃到輸入結尾找 `>`，找不到就只前進一個位元組再試。
- 判斷是否找到 `>` 時只看最後一個位元組。
- `list_mailboxes` 把從名稱推出的 UUID 當成呼叫端給的 `account_id`。

## Proposed Solution

一個結束標籤掃到結尾還沒結束，就讓內容延伸到結尾、不再重掃；以掃描本身回報是否找到 `>`。`list_mailboxes` 只對呼叫端給的 `account_id` 精確比對。規格寫明線性時間與 `list_mailboxes` 的兩條規則。

## Non-Goals

- 不把純文字替代段改成完整的 HTML 解析器。

## Success Criteria

- 有效能測試守住線性時間；每一項都有測試；`swift test` 全數通過。

## Impact

- Affected specs: `sqlite-query-engine`、`imap-mime-drafts`
- Affected code: `IMAPMIMEDraftBody.swift`、`EnvelopeIndexReader.swift`、`Server.swift`、`LocalMailReaders.swift`、`LocalMailboxRoles.swift`、`SwiftMailSession.swift`
