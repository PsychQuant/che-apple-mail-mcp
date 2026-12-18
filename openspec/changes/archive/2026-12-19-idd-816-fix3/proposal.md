## Why

#816 第 3 輪 verify 回報 5 個 Blocking 與 2 個 In-scope fix：`record` 仍以紀錄本身判斷 subject，可以先寫一列不在清單的 `not run` 再記它的 run，passed 清單也沒照完整的 subject 清單算；寬度不對或 header 順序不對的列不檢查本專案的欄；`not run` 列裡重複欄的 `0` 只報一種錯；重複的 `result` 不一致時漏掉 run 的規則；`page` 沒有拿 `record` 的鎖；CRLF 變成兩個空白；規則沒寫要重新產生 `mcpb/manifest.json`。

## What Changes

- `MailLiveChecks.expectedSubjects` 列出 expected subjects，guard 比對它與 `LiveCheckSubjects.expected`；`record` 只接受其中的 subject，passed 清單也照它算。
- checker：寬度或 header 順序不對時以欄號檢查 `variant`、`account_type`；`not run` 列裡填了的重複欄同時報 filled 與格式；不一致但都需要 run 的 `result` 套 run 與 `issue` 規則。
- `page` 拿 `docs` 鎖；CRLF 變成一個空白。
- 規則：caveat 集合改變時重新產生 `mcpb/manifest.json`。

## Non-Goals

- 同 #816：不跑實機、不 backfill、不發布 wiki。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `live-check-record`: recorder、checker 與頁面三條 requirement。

## Impact

- Affected specs: `live-check-record`
- Affected code: `Sources/LiveChecks/`、`Sources/LiveChecksTool/main.swift`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`、`.claude/rules/deferred-live-verification.md`
