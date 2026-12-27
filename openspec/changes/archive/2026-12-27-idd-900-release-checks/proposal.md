## Summary

發版前的檢查由四支 Python 程式改成一個 Swift 工具 `ReleaseTool`，並把它們一直以來的規則寫成規格。

## Motivation

#900：這個 repo 的 Python 全部改成 Swift，從維護用的腳本開始。發版檢查的規則散在 `scripts/changelog.py`、`scripts/check-server-json.py`、`release.sh` 的兩段內嵌程式與 `package-mcpb.sh` 的一段，沒有規格；Swift 測試也要啟動 `python3` 才能讀 CHANGELOG。

## Proposed Solution

- 新套件 `Tools/`，沒有外部相依：函式庫 `ReleaseTools` 與指令 `ReleaseTool`。
- `release.sh` 開頭編譯一次，之後的檢查與發版說明都呼叫它；`package-mcpb.sh` 沿用同一個執行檔，單獨執行時自己編譯。
- `VersionTests` 與 `ManifestVersionTests` 直接使用 `ReleaseTools`。

與 Python 版的差別：

1. `server.json` 的下載網址不是 `https://`、主機不是一般網域名稱（可加 port），或路徑裡有空白或控制字元時，視為沒有 release tag 而拒絕。
2. 重複寫的 `version`、`packages` 或 `identifier` 會被拒絕；Python 版靜靜採用最後一個。
3. 超過 200 層的 JSON、只有一半的 surrogate 與 `NaN` 這類值，算讀不出的檔案；Python 版讀得進去。
4. 訊息的文字，以及結束碼：1 是檢查沒過，2 是用法錯誤或檔案讀不出來。`release.sh` 對兩者的處理相同。
5. `changelog.py entries` 沒有對應的指令：只有測試用過它，測試改讀函式庫。

## Non-Goals

- 不改安裝指令檢查與郵件日誌的實機檢查（同一張 issue 的後續 PR）。
- 不改外掛附的腳本與指令檔裡的 Python。

## Impact

- Affected specs: release-checks（新）
- Affected code: Tools/、Package.swift、Makefile、scripts/release.sh、scripts/package-mcpb.sh、Tests/CheAppleMailMCPTests/
