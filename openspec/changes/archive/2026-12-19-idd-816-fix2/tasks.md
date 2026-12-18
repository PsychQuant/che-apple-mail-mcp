## 1. 測試（先紅）

- [x] 1.1 加入 `spec-example: live-check-record / the recorder refuses a subject the record does not hold`、`each physical copy is checked on its own`、`a header out of the project's order names columns by number`、`a byte order mark in the file is reported`、`a control character shows as its code point`、`one issue under two spellings is asked once`、`the stored passed set is compared directly`。驗證：實作前失敗

## 2. 實作

- [x] 2.1 recorder：subject 必須在紀錄裡、拒絕時給行號；`LiveChecksTool record` 鎖 `docs`、頁面寫失敗時的訊息（Requirement: A completed run is recorded with LiveChecksTool record）。驗證：1.1 的 recorder 測試全綠
- [x] 2.2 checker：重複欄每一份、header 順序、位元組讀取（Requirement: The checker compares by Unicode scalars and keeps every copy's rules）。驗證：1.1 的 checker 測試全綠
- [x] 2.3 guard 直接比對 passed 集合（Requirement: A tool whose latest result is not passed carries a caveat）；頁面控制字元（Requirement: The page is generated from the record）；issue 去重（Requirement: The open-issue check runs before a release）。驗證：1.1 全綠，`swift test` 全綠
