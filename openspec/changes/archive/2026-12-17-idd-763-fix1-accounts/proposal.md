## Problem

#763 第一輪 verify 的第 9 項指出：`list_smart_mailbox_messages` 會把「Envelope Index 有、Mail 帳號清單沒有」的帳號底下所有信箱排除，但規格沒有寫這個行為，只有工具說明提到。

## Root Cause

這個排除是實作時依實機觀察加上的，當時只寫進工具說明與測試，沒有寫進規格。

## Proposed Solution

把現有行為寫進 `List the messages of a smart mailbox`：Mail 已不列出的帳號，其信箱一律排除；On My Mac 的信箱保留；帳號清單是空的、讀不到或有讀不懂的紀錄時，呼叫以 `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` 失敗。程式行為不變。

## Non-Goals

- 不改變排除的行為，也不處理 #802。

## Success Criteria

- 規格有對應條文與 Example，兩個既有測試帶上標記。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Tests/CheAppleMailMCPTests/SmartMailboxMessagesToolTests.swift`（只加標記）
