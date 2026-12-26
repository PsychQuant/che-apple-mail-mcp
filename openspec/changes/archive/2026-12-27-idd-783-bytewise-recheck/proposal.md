## Summary

IMAP 寫入前的本機重查改為逐位元組比對，並寫明沒給 `expected_message_id` 時少了哪一層核對（#783）。

## Motivation

第一次比對用 UTF-8 逐位元組，重查卻用 `LocalIMAPIdentity` 合成的 `Equatable`，也就是 Swift 的字串相等，Unicode 正規等價的兩個名稱會被當成相同。實際上只有信箱名稱可能受影響：帳號是 UUID，Message-ID 只收 ASCII。

## Proposed Solution

- `LocalIMAPIdentity` 自己定義 `==`，字串逐位元組比。
- `expected_message_id` 維持選填；參數說明與 README 寫明沒給時只確認這個編號在呼叫期間沒有改變。

## Non-Goals

- 不改成必填。

## Impact

- Affected specs: `verified-imap-mutations`
- Affected code: `Sources/MailSQLite/LocalIMAPIdentity.swift`, `Sources/CheAppleMailMCP/Server.swift`（只有參數說明）
