## Problem

#781 第 1 輪 verify：找草稿匣與寄件備份匣時，能力清單讀取失敗被說成能力字串的大小寫不符；刪除的拒絕沒有把原因傳給呼叫端；規格的垃圾桶條文寫「宣告了就查」，新條文卻把另一種寫法算作宣告而禁止查。

## Root Cause

寫法的拒絕與一般的讀取錯誤共用同一個錯誤型別；`VerifiedIMAP.perform` 只原樣傳出 `IMAPRefusal`；新 requirement 加進去時沒有同步修改舊的那一條。

## Proposed Solution

寫法的拒絕改用自己的錯誤型別，一路傳到兩個呼叫點，各自轉成帶固定原因的拒絕。能力清單讀不到時維持原本的原因。規格把「宣告」與「可以問專用清單」分開寫，兩條 requirement 用同一套說法。

## Non-Goals

- 不加 SwiftMail 方法呼叫次數的替身：拒絕原因的斷言已能分辨「因寫法拒絕」與其他路徑。
- 不處理第 1 輪被判為不成立的那一項。

## Success Criteria

- 一般清單已標一個垃圾桶、能力只有 `Special-Use` 時，刪除被拒絕，原因提到 letter case，沒有 `UID MOVE`。
- 找草稿匣時能力清單讀取失敗，拒絕的原因是讀不到能力清單，不提 letter case。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `verified-imap-mutations`: 修改垃圾桶唯一性與專用清單查詢條件兩條 requirement

## Impact

- Affected specs: `verified-imap-mutations`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift`、`MailboxLookup.swift`、`VerifiedIMAP.swift`、`Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift`、`Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py`
