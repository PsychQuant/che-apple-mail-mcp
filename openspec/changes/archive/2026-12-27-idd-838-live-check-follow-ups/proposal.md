## Why

#816 的 verify 留下五個 LOW（#838），都不影響記錄本身能不能用：引號壞掉的重複 `result` 欄讓 checker 多報沒有根據的空格問題；`record` 的標準輸出沒有人讀時，行程在記錄存好之後、頁面寫出之前就被 `SIGPIPE` 結束；另外三個測試或訊息判斷得不準。

## What Changes

- 共用 checker：判斷 `issue` 與執行欄位是否必填時，引號壞掉的 `result` 欄也算一份，所以它只會讓必填變少，不會變多。每一份都壞掉時照舊什麼都不要求。
- `LiveChecksTool record`：標準輸出不能寫時繼續寫頁面，passed 清單改印到標準錯誤。
- 用子行程測試確認清單在寫頁面之前就送出，取代比對原始碼字串位置的測試。
- release 測試認得 `else # success` 這類寫法；沒有 caveat 的工具只報「缺 caveat」。

## Non-Goals

- 記錄檔的欄位與格式不變，`docs/live-checks.csv` 與 `docs/live-checks.md` 不變。
- `page` 與 `open-issues` 的輸出行為不變。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `live-check-record`: recorder 與 checker 兩條 requirement。

## Impact

- Affected specs: `live-check-record`
- Affected code: `Sources/LiveChecks/LiveCheckFormat.swift`、`Sources/LiveChecksTool/main.swift`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`
