## Summary

讓 Apple Mail MCP 優先使用 Path 0 直接讀取本機資料，需要和郵件伺服器互動時由已設定的 Path 4 工具補足。逐項移除 AppleScript 與視窗操作，第一階段先讓常用的讀取、匯出與直接傳送流程能在不操作 Mail 的情況下完成。

## Motivation

`main` 有 61 個工具名稱，包含一個匯出別名。搜尋與信件內容已能直接讀取，但啟動時仍會嘗試收信，`list_accounts` 先用 AppleScript，匯出時帳號快取失效會主動向 Mail 查詢。即使只想讀本機資料，呼叫端仍無法禁止中途改用 Mail。另一方面，直接寫入本機草稿仍要 Mail 辨識草稿匣並觸發上傳，不能把本機寫入成功當成伺服器已接受。

## Proposed Solution

- 依照 [設計中的工具清單](design.md) 區分每個工具需要的資料、可用路徑與失敗後的處理。既有工具名稱與權限提示全部保留。
- 啟動時只準備本機讀取與 MCP 連線。想收新信時明確呼叫收信或同步工具。
- 帳號清單先讀本機目錄與 `AccountsMap.plist`，揭露本機無法確認的欄位。匯出使用本機資料與仍有效的身分快取，只有明確要求才更新 Mail 的別名資料。
- 預設 `CHE_MAIL_APP_ACCESS=auto` 保留必要的 Mail 相容路徑。設成 `never` 時禁止工具操作 Mail、控制視窗或開啟 `mailto:`。本機查不到就說明缺什麼，批次結果保留成功項目。
- 直接傳送仍由呼叫端明確選擇 `append_draft` 和 `send_draft`。只對已設定的帳號執行，禁止在寫入結果不明時換路徑重做。
- 後續依功能驗證直寫、同步及還原，從已讀狀態開始。未驗證的寫入維持原路徑，無法停用 Mail 的功能在 `never` 下明確拒絕。

## Impact

- Affected specs: `mail-access-policy`（新增）、`sqlite-query-engine`（帳號列舉與索引暫時無法讀取時的備援）。
- Affected code:
  - Modified: `Sources/CheAppleMailMCP/Server.swift`、`Sources/CheAppleMailMCP/main.swift`、`Sources/CheAppleMailMCP/AccountIdentityCache.swift`、`Sources/CheAppleMailMCP/AppleScript/MailController.swift`、`Sources/MailSQLite/EnvelopeIndexReader.swift`、`Sources/MailSQLite/IndexReaderProvider.swift`、`Sources/MailSQLite/FDACheckReport.swift`。
  - Modified: `Tests/CheAppleMailMCPTests/StdioShutdownTests.swift`、`Tests/CheAppleMailMCPTests/StalenessWiringGuardTests.swift`、`Tests/CheAppleMailMCPTests/ExportHandlerTests.swift`、`Tests/CheAppleMailMCPTests/AccountIdentityTests.swift`、`Tests/CheAppleMailMCPTests/ServerSchemaTests.swift`。既有 SQLite 測試補上規格情境標記，涵蓋連線、並行讀取、重試與權限檢查。
  - Modified: `README.md`、`README_zh-TW.md`、`CHANGELOG.md`、`.claude/rules/r-must-direct-db.md`、`mcpb/manifest.json`。
  - New: `Sources/CheAppleMailMCP/MailAccessPolicy.swift`、`Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift`、`Tests/CheAppleMailMCPTests/LocalAccountListingTests.swift`、`Tests/CheAppleMailMCPTests/LocalReadPolicyTests.swift`。
- 相容性影響包括啟動不自動收信、本機帳號的啟用狀態可能未知、未更新別名時匯出方向可能只能推估。沿用現有版本的系統需求、憑證管理、寫檔限制及寄送結果判定。
