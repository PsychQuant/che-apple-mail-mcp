## Problem

#778 第 1 輪 verify 指出：規格範例寫的是呼叫 `delete_email`，帶標記的測試執行的卻是直接路徑的刪除；「專用清單請求失敗」的案例用了一個一般清單本來就沒有垃圾桶的模式，分辨不出程式有沒有退回一般清單；能力清單讀不到的情況沒有案例。

## Root Cause

範例的觸發條件寫在工具層，測試寫在傳輸層；失敗案例沒有先放一個候選垃圾桶。

## Proposed Solution

把範例的 WHEN 改成直接路徑對那封信做刪除（`delete_email` 帶 `transport: "imap"` 執行的那個操作），並把兩個失敗列都改成一般清單已標 Bin 的情況。程式行為不變，只多一個提早停止的去重。

## Non-Goals

- 不新增工具層的測試；工具到直接路徑的分派由既有的 `IMAPMutationTool` 測試負責。
- 不處理 #781。

## Success Criteria

- 範例的每一列都有帶標記的測試逐列檢查，失敗列在程式退回一般清單時會轉紅。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `verified-imap-mutations`: 修改垃圾桶唯一性那條 requirement 的範例

## Impact

- Affected specs: `verified-imap-mutations`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift`、`Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift`、`Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py`
