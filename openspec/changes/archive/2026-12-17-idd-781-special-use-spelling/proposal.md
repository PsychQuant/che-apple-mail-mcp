## Problem

本專案不分大小寫判斷伺服器有沒有宣告 SPECIAL-USE，SwiftMail 的 `listSpecialUseMailboxes()` 則要求寫法正好是 `SPECIAL-USE`；swift-nio-imap 保留伺服器的寫法。伺服器寫成別的大小寫時，本專案以為在問專用清單，SwiftMail 卻改用信匣名稱推測角色。垃圾桶、草稿匣與寄件備份匣的查找都會拿到憑名稱推測的結果，而規則禁止憑名稱挑信匣。

## Root Cause

兩層各自判斷「有沒有宣告」，判準不同，而本專案沒有檢查 SwiftMail 會走哪一條路。

## Proposed Solution

把宣告狀態分成三種：沒有宣告、宣告而且寫法正好是 `SPECIAL-USE`（SwiftMail 會送出專用查詢）、宣告但寫法不同（SwiftMail 會憑名稱推測）。第三種不呼叫 `listSpecialUseMailboxes()`，在任何寫入之前拒絕，並說明原因。`MailboxLookup.resolve` 讓這個拒絕帶著自己的原因傳出去。

## Non-Goals

- 不修改 SwiftMail，也不繞過它自己送 `LIST`。
- 不對真實伺服器驗證（#790）。
- `direct-transport` 的規格還在未封存的 change 裡，這次不動它；草稿匣與寄件備份匣的這條性質寫在本 change 的同一條 requirement 裡。

## Success Criteria

- 假伺服器把能力寫成 `Special-Use`、沒有帶標記的信匣、有名叫 `Trash` 的信匣時，刪除被拒絕，沒有 `UID MOVE`，也沒有送出專用 `LIST`。
- 同一個伺服器有名叫 `Drafts` 的信匣時，找草稿匣被拒絕，拒絕的文字說明是能力字串的寫法。
- 寫法正好是 `SPECIAL-USE` 的既有案例不變。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `verified-imap-mutations`: 新增「專用清單只在函式庫會真的送出查詢時才問」的 requirement

## Impact

- Affected specs: `verified-imap-mutations`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift`、`Sources/CheAppleMailMCP/DirectTransport/MailboxLookup.swift`、`Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift`、`Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py`、`CHANGELOG.md`
