## Why

#816 第 1 輪 verify（6 席，OpenAI API）回報 11 個 Blocking 與 1 個 In-scope fix：缺少 Decision 預設要的「寫一列的小工具」、規則寫錯刪 `not run` 列的時機、guard 失敗時會印出紀錄內容、頁面不是逐位元組比對、頁面上的格子會被當成 Markdown、`gh` 沒有固定 github.com、caveat 的句子在部分 variant 通過時不正確、沒有帳號的一步檢查沒有合適的難度，以及 checker 與參考實作在空白字元、重複欄、Unicode 比對與 header 信任上的差異。

## What Changes

- 新增 `LiveChecksTool record`：用 `column=value` 參數記下一次已完成的檢查，刪掉該 subject 的 `not run` 列，紀錄有問題就不寫，寫入後重新產生頁面，並印出每個 subject 最新一列都是 `passed` 的工具。
- 本專案的難度清單改為 `no-account`、`single`、`several`、`across`。
- caveat 句子改為「a variant of this tool has no passed latest run in the record」。
- 頁面的兩個紀錄表格改成 HTML 表格、格子做 HTML escape，格子內容照原樣顯示。
- `open-issues` 的 `--repo` 帶 `github.com/`。
- guard：紀錄有問題就停、不在 assertion 訊息放紀錄或頁面內容；不在清單內的 subject 以行號回報；頁面以位元組比對。
- checker：`input_scale` 擋 U+001C–U+001F；重複的共用欄每一份都照該欄規則（含空的 `issue`）；header 名稱與 subject 以 Unicode scalar 比對；header 有任何問題時不以名稱檢查本專案的欄。
- `.claude/rules/deferred-live-verification.md`：每個 subject 的第一次檢查取代它的 `not run` 列；每次改紀錄都重新產生頁面；最新一列不再是 `passed` 時工具離開 passed 集合。

## Non-Goals

- 不跑實機檢查、不 backfill、不發布 wiki（同 #816 的範圍）。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `live-check-record`: 新增 `record` 指令與 checker 的比對規則；修改本專案清單（難度）、caveat 句子、頁面格式、open-issue 的 host 與 guard 的回報方式。

## Impact

- Affected specs: `live-check-record`
- Affected code: `Sources/LiveChecks/`、`Sources/LiveChecksTool/main.swift`、`Sources/CheAppleMailMCP/LiveCheckCaveat.swift`、`Tests/LiveChecksTests/`、`Tests/CheAppleMailMCPTests/LiveCheckRecordGuardTests.swift`、`docs/live-checks.md`、`mcpb/manifest.json`、`.claude/rules/deferred-live-verification.md`
