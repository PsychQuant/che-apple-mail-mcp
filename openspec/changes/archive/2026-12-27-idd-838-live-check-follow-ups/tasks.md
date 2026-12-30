## 1. 測試（先紅）

- [x] 1.1 加入 `spec-example: live-check-record / a misquoted result copy keeps a cell from being required`、`the passed list reaches the caller before the page is written`、`a closed standard output does not stop the recording`。驗證：第一與第三個在實作前失敗，第二個在拿掉 flush 時失敗

## 2. 實作

- [x] 2.1 共用 checker 的必填判斷算進引號壞掉的 `result` 欄（Requirement: The checker compares by Unicode scalars and keeps every copy's rules）
- [x] 2.2 `record` 忽略 `SIGPIPE`，清單送不出去就印到標準錯誤（Requirement: A completed run is recorded with LiveChecksTool record）
- [x] 2.3 release 測試的失敗分支與 caveat 訊息
