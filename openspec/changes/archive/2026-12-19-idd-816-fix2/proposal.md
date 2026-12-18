## Why

#816 第 2 輪 verify 回報 7 個 Blocking 與 3 個 In-scope fix：`record` 會寫入沒登記的 subject、拒絕時不給行號、兩個 `record` 同時跑會丟列、頁面寫失敗時訊息不對；checker 對重複欄的每一份、不在本專案順序的 header、檔案開頭的 BOM 還有漏洞；guard 沒直接比對 `toolsWithPassedLiveResult`；`open-issues` 對同一張 issue 的兩種寫法問兩次；頁面無法顯示 NUL 之類的控制字元。

## What Changes

- `record`：subject 必須已在紀錄裡；拒絕第二列 `not run` 時給行號；讀寫期間鎖住 `docs` 目錄；紀錄已寫入而頁面沒寫成時明講。
- checker：重複欄每一份各自檢查（`@`、空白、空的 `result`、無效 result 的 run 欄）；header 不在本專案順序時以欄號命名；從位元組嚴格解 UTF-8，BOM 會被看到。
- guard：`toolsWithPassedLiveResult` 直接比對。
- `open-issues`：`#N` 解析到本 repo 後去重。
- 頁面：控制字元顯示成 `[U+XXXX]`。

## Non-Goals

- 同 #816：不跑實機、不 backfill、不發布 wiki。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `live-check-record`: recorder、checker、caveat、頁面與 open-issue 五條 requirement。

## Impact

- Affected specs: `live-check-record`
- Affected code: `Sources/LiveChecks/`、`Sources/LiveChecksTool/main.swift`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`
