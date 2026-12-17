## Problem

PR #813（#777）第二輪 verify 回報 5 項 Blocking、11 項 In-scope fix。其中智慧型信箱的設定角色與 IMAP 草稿純文字替代段有幾項行為，規格沒有寫到或寫得不夠精確。

## Root Cause

- 智慧型信箱：合併 #763 與 #777 時新增的設定角色流程，沒有規定路徑的比對方式、Mail 帳號清單對已設定帳號的效力、同一個信箱被認成兩種角色時的處置，以及依帳號清單排除時的來源標記。
- 純文字替代段：`head` 只在遇到 `body` 時結束；屬性值裡的引號一律當成開引號；`textarea` 的內容被當成標記解析。

## Proposed Solution

把這些行為寫進兩份規格，程式與測試同一輪修正。

## Non-Goals

- 不改 #777 其餘後續 issue 的範圍。

## Success Criteria

- 每一項都有規格條文與先失敗的測試；`swift test` 全數通過。

## Impact

- Affected specs: `smart-mailboxes`、`imap-mime-drafts`
- Affected code: `Sources/CheAppleMailMCP/SmartMailboxMessages.swift`、`Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`
