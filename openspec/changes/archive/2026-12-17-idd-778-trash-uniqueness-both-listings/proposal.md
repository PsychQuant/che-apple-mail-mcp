## Problem

`delete_email` 帶 `transport: "imap"` 時，程式要找「伺服器標記的唯一垃圾桶」。目前只有在一般 `LIST` 一個 `\Trash` 都沒標時，才會讀能力清單並用 `RETURN (SPECIAL-USE)` 再問一次。一般清單標了一個之後，專用清單就不會被讀，「恰好一個」的檢查看不到只在專用清單裡標記的第二個垃圾桶。

## Root Cause

`SwiftMailSession.mutationMailboxes(needTrash:)` 把專用清單當成一般清單沒有結果時的備援，而不是唯一性判定的另一半。

## Proposed Solution

需要垃圾桶時一律讀能力清單。伺服器宣告 SPECIAL-USE 時，把一般清單與專用清單標了 `\Trash` 的信匣合併（名稱逐 scalar 比對去重），再判斷是否恰好一個。能力清單讀不到，或宣告了 SPECIAL-USE 而專用清單的請求失敗，都在寫入前拒絕。沒有宣告 SPECIAL-USE 的伺服器照舊只看一般清單，不呼叫會憑名稱推測的專用清單查詢。

## Non-Goals

- 不改草稿匣與寄件備份匣的查找（`MailboxLookup`，#748 的決策表）。
- 不處理 SPECIAL-USE 能力字串的大小寫與 SwiftMail 不一致的問題，那是 #781。
- 不對真實伺服器驗證，那是 #790。

## Success Criteria

- 假伺服器在一般清單標一個、專用清單另標一個垃圾桶時，`delete_email` 不送出任何 `UID MOVE`。
- 兩份清單標同一個垃圾桶時，照常搬到那一個。
- 宣告 SPECIAL-USE 而專用清單請求失敗時，不送出任何 `UID MOVE`。
- 既有的 wire 測試維持通過。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `verified-imap-mutations`: 新增垃圾桶唯一性涵蓋兩份清單的 requirement

## Impact

- Affected specs: `verified-imap-mutations`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift`、`Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift`、`Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py`、`CHANGELOG.md`
