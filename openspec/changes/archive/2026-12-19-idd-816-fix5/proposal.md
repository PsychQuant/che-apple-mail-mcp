## Why

#816 第 5 輪 verify 剩 8 項 LOW；PR #837 停在 verified。維護者的 session 要求再跑一次 `/idd-all #816 --stop early`，照指定順序修完：未登記的 subject 不能進到頁面、guard 先報 coverage 缺口、CSV 存好就印 passed 清單、release 測試要證明失敗會停、已登記但沒有列的 subject 可以直接記第一次、頁面導言、說明兩個執行檔，以及重複或壞掉的 `result` header 不再推斷值。

## What Changes

- 本專案 checker 以行號回報 subject 不在 `MailLiveChecks.expectedSubjects` 的列（不印值），所以 `page` 與 `record` 都拒絕這樣的紀錄。
- guard 的 caveat 檢查在比較集合前先報 coverage 缺口。
- `record`：CSV 寫入後立刻印 passed 清單；已登記但沒有列的 subject 可以直接記第一次。
- release 測試確認失敗時會 `die`。
- 頁面導言涵蓋不需要 Mail、伺服器或帳號的檢查。
- README（英、中）說明有兩個執行檔，`swift run CheAppleMailMCP` 跑 server。
- 本專案 checker 不再從重複或壞掉的 `result` 欄推斷 result。

## Non-Goals

- 同 #816：不跑實機、不 backfill、不發布 wiki。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `live-check-record`: recorder、checker、coverage 與 open-issue 四條 requirement。

## Impact

- Affected specs: `live-check-record`
- Affected code: `Sources/LiveChecks/`、`Sources/LiveChecksTool/main.swift`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`、`docs/live-checks.md`、`README.md`、`README_zh-TW.md`
