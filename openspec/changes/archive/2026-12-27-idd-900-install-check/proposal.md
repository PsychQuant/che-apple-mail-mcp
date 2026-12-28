## Summary

README 安裝指令的檢查由 Python 改成 Swift，成為 `ReleaseTool check-install`，並把它的規則寫成規格。

## Motivation

#900：這個 repo 的 Python 全部改成 Swift。這條檢查在 #827 與 PR #867 發現，圍欄外的句子會因為撇號的個數而被當成安裝指令；PR #867 已經把規則改寫清楚，但還沒有合併。與其在 main 上先換一份 Python 再改寫一次，這裡直接以那份規則（`b390746b`）寫成 Swift。

## Proposed Solution

- 函式庫 `InstallCheck`（在 `Tools/`）：shell 切字、圍欄內外兩種讀法、marketplace 的內容、以 curl 下載。
- 指令 `ReleaseTool check-install`，選項與結束碼與原本相同；`make check-install` 與 GitHub Actions 改呼叫它。
- 測試全部搬到 `Tools/Tests/ReleaseToolsTests/`。

與 `b390746b` 的 Python 版的差別：

1. HTML 字元參照只解讀代表空白或 ASCII 字元的那些，並把以 `lt`、`gt` 開頭的其他符號（例如 `&ltimes;`）當成一個符號；其他名稱（例如 `&rarr;`）照原文讀，它的 `&` 與 `;` 仍然結束一個指令。
2. 大小寫比對用小寫，另外把 `ſ`、`ﬅ`、`ﬆ` 讀成 `s`、`st`、`st`；其他字元的完整 case folding 不影響指令的字。
3. marketplace 的 JSON 超過 200 層、含只有一半的 surrogate 或 `NaN` 這類值時算格式錯誤；Python 版讀得進去。
4. 預設讀目前資料夾的 `README.md` 與 `.claude-plugin/marketplace.json`，不再從腳本的位置推算。
5. 選項要寫全名：Python 的 argparse 也接受縮寫（例如 `--read`），重複的選項取最後一個，這裡兩者都拒絕。
6. 少數訊息的文字。

## Non-Goals

- 不改郵件日誌的實機檢查，也不改外掛附的腳本與指令檔裡的 Python（同一張 issue 的後續 PR）。
- 不執行 README 的安裝指令，也不驗證 Claude 的載入。

## Impact

- Affected specs: install-instruction-check（新）
- Affected code: Tools/、Makefile、.github/workflows/install-instructions.yml、README.md
