## Why

第二次 `/idd-all #816` 的 verify 第 1 輪回報 2 個 Blocking 與 3 個 In-scope fix，全是 LOW：共用 checker 在一份重複欄的 header 引號壞掉時，仍從其他份推斷 `when` 或 `result`；`record` 印 passed 清單後沒有 flush；release 測試分不出 `die` 在哪個分支；coverage 與 `page` 的測試沒有真的走到要擋的那一步。

## What Changes

- 共用 checker：任何一份重複的 `when`／`result` 欄的 header 有問題，就不推斷值。
- `record` 印完 passed 清單就 flush。
- release 測試要求 `die` 在失敗分支、`else` 之前。
- guard 的 caveat 檢查改成函式，測試確認 coverage 缺口時只回報缺口。
- 新增執行 `LiveChecksTool page` 的測試。

## Non-Goals

- 同 #816：不跑實機、不 backfill、不發布 wiki。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `live-check-record`: recorder、checker、coverage 與 open-issue 四條 requirement。

## Impact

- Affected specs: `live-check-record`
- Affected code: `Sources/LiveChecks/LiveCheckFormat.swift`、`Sources/LiveChecksTool/main.swift`、`Package.swift`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`
