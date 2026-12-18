## Why

#816 第 4 輪 verify 回報 3 個 Blocking 與 1 個 In-scope fix，全是 LOW：重複的 `result` 欄會讓本專案的 `account_type` 檢查與一些必填欄的檢查漏掉；guard 的 passed 集合沒有要求每個 expected subject 都有 passed 的最新一列；頁面說 `not run` 是「還沒跑過」，但紀錄不含舊的結果。

## What Changes

- checker：`result` 重複而不一致時，`issue` 與 run 欄的必填各自判斷；`account_type` 在 result 可以還原時照規則檢查，無法還原時仍檢查它是不是帳號類型之一。
- guard：passed 集合照 expected subjects 算。
- 頁面：`not run` 的說明改為「這份紀錄裡沒有 run」。

## Non-Goals

- 同 #816：不跑實機、不 backfill、不發布 wiki。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `live-check-record`: checker 的 requirement。

## Impact

- Affected specs: `live-check-record`
- Affected code: `Sources/LiveChecks/`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`、`docs/live-checks.md`
