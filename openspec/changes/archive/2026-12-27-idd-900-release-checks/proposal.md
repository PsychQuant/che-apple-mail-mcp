## Summary

發版前的檢查由四支 Python 程式改成一個 Swift 工具 `ReleaseTool`，並把它們一直以來的規則寫成規格。

## Motivation

#900：這個 repo 的 Python 全部改成 Swift，從維護用的腳本開始。發版檢查的規則散在 `scripts/changelog.py`、`scripts/check-server-json.py`、`release.sh` 的兩段內嵌程式與 `package-mcpb.sh` 的一段，沒有規格；Swift 測試也要啟動 `python3` 才能讀 CHANGELOG。

## Proposed Solution

- 新套件 `Tools/`，沒有外部相依：函式庫 `ReleaseTools` 與指令 `ReleaseTool`。
- `release.sh` 開頭編譯一次，之後的檢查與發版說明都呼叫它；`package-mcpb.sh` 沿用同一個執行檔，單獨執行時自己編譯。
- `VersionTests` 與 `ManifestVersionTests` 直接使用 `ReleaseTools`。

與 Python 版的差別只有三個，不得依性質相似類推第四個：

1. `server.json` 的下載網址不是 `https://` 時，視為沒有 release tag 而拒絕。
2. JSON 裡重複寫的 `version` 或 `packages` 會被拒絕；Python 版靜靜採用最後一個。
3. 訊息的文字：缺少的值與不可見字元的寫法不同。

## Non-Goals

- 不改安裝指令檢查與郵件日誌的實機檢查（同一張 issue 的後續 PR）。
- 不改外掛附的腳本與指令檔裡的 Python。

## Impact

- Affected specs: release-checks（新）
- Affected code: Tools/、Package.swift、Makefile、scripts/release.sh、scripts/package-mcpb.sh、Tests/CheAppleMailMCPTests/
