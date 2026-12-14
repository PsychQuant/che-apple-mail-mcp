## 1. 用測試固定現況與新行為

- [x] 1.1 [P] 在 `Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift` 先用測試規範「Select Mail access once at server startup」及「Enforce the complete operation before touching Mail」。以不同伺服器、設定錯字、完整工具清單、腳本及網址計數器驗證未分類工具、必須用 Mail 的操作與實驗性草稿都不會繞過禁止設定。執行 `swift test --filter MailAccessPolicyTests` 確認先因缺少新行為而失敗。
- [x] 1.2 [P] 在 `Tests/CheAppleMailMCPTests/LocalAccountListingTests.swift` 建立可讀、空白、不存在的暫存目錄、UUID 檔案及符號連結，使用指定的帳號對應表與原生替身驗證本機、EWS、別名、缺索引及 `include_configured`。執行 `swift test --filter LocalAccountListingTests` 核對舊行為無法滿足測試。
- [x] 1.3 [P] 在 `Tests/CheAppleMailMCPTests/LocalReadPolicyTests.swift` 用合成索引、部分下載的信件、附件與兩種腳本替身涵蓋本機命中、確定零筆、讀取失敗和批次中間一筆失敗。以 `swift test --filter LocalReadPolicyTests` 確認會測出意外改用 Mail 或覆寫目的檔。
- [x] 1.4 [P] 在 `Tests/CheAppleMailMCPTests/AccountIdentityTests.swift` 與 `Tests/CheAppleMailMCPTests/ExportHandlerTests.swift` 測試兩個匯出名稱、快取未命中、299 與 300 秒的界線、進行中的更新、明確更新、取消及拒絕前無輸出。以 `swift test --filter 'AccountIdentityTests|ExportHandlerTests'` 確認舊版會在未要求更新時讀取原生身分。

## 2. 讓本機讀取與直接傳送獨立於 Mail

- [x] 2.1 [after: 1.1] 每個伺服器執行個體固定一份 MailAccessPolicy。在 `Sources/CheAppleMailMCP/MailAccessPolicy.swift` 定義兩種策略、分類及具名錯誤，在 `Server.swift` 以分類限制進入點，保留未知工具的既有錯誤。以 `MailAccessPolicyTests`、`ToolAccessTests` 驗證所有工具恰好分類一次，兩個執行個體互不影響，禁止的操作在副作用前中止。
- [x] 2.2 [after: 2.1] 啟動不自動收信。讓 `Server.swift` 及 `AppleScript/MailController.swift` 的本機版本警告獨立於收信，讓 `StdioShutdownTests` 的舊探測明確要求模擬收信，另測預設啟動和 `never` 零次收信。以 `StdioShutdownTests`、`StalenessCheckTests`、`StalenessWiringGuardTests` 和 `IndexReaderProviderTests` 驗證「SQLite database connection management」、版本警告、初始化、索引恢復、EOF 與輸出端中斷。
- [x] 2.3 [after: 1.2, 2.1] list_accounts 先讀本機，區分可用與完整。讓 `EnvelopeIndexReader.swift` 的本機列舉可以獨立於索引，`Server.swift` 支援 `include_configured`，本機帳號列揭露來源與未知狀態。以 `LocalAccountListingTests`、`HandlerAccountMappingTests`、`IndexReaderWiringGuardTests` 驗證「List accounts via filesystem」及測試資料隔離。
- [x] 2.4 [after: 1.3, 2.1] 在 `Server.swift` 的帳號、信箱、搜尋、未讀、VIP、單封與批次信件讀取處落實「Local reads preserve missing, partial and empty results」。保留 `auto` 原有備援條件，在 `never` 分別回傳本機結果、部分內容或具名錯誤。以 `LocalReadPolicyTests`、`HandlerVIPListTests`、`SearchMessageIDHandlerTests` 驗證，並核對診斷訊息與實際執行路徑相符。
- [x] 2.5 [after: 1.3, 2.1] 讓 `list_attachments`、`list_attachments_batch`、`save_attachment` 先使用本機資料，在禁止操作 Mail 時攔下儲存備援與下載重試。以 `LocalReadPolicyTests` 及 `swift test --filter Attachment` 驗證已存在的檔案保持原樣、批次順序不變，寫檔錯誤不觸發備援。
- [x] 2.6 [after: 1.4, 2.1] 匯出不主動更新身分快取。在 `AccountIdentityCache.swift` 分離只讀快取與更新，兩個匯出名稱共用相同路徑。以 `AccountIdentityTests`、`CachedIdentityExportTests`、`ExportHandlerTests` 驗證「Export identity refresh requires an explicit request」、方向推估、並行更新、取消與無輸出拒絕。
- [x] 2.7 [after: 2.1] Path 4 由呼叫端明確選用。讓測試可透過伺服器的 `append_draft`、`send_draft` 注入既有傳送替身，在無索引、未設定帳號和結果不明時皆不改走 Mail。以 `MailAccessPolicyTests`、`AppendDraftTests`、`SendDraftToolTests`、`SendDraftFlowTests` 驗證「Direct transport remains explicit and independent」，核對只用測試用的設定、密碼和連線。

## 3. 說明相容性並驗收

- [x] 3.1 [after: 2.2, 2.3, 2.4, 2.5, 2.6, 2.7] 讓工具說明、`README.md`、`README_zh-TW.md`、`CHANGELOG.md` 及 `.claude/rules/r-must-direct-db.md` 說明兩種模式、手動同步、未知啟用狀態、別名更新及 Path 4 的回讀時間。逐項對照設計中的工具表與公開參數審閱內容，確認未宣稱所有工具都能脫離 Mail。
- [x] 3.2 [after: 3.1] 在無真實投遞、無真實信箱寫入的條件下驗證整體相容性。執行 `make test`、`spectra validate path0-first-mail-access` 及 `git diff --check`，記錄結果與跳過的測試，對照 61 個名稱確認兩個模式皆符合規格。

## 驗證紀錄

- 2026-12-14 在 macOS 的本機專案兩度執行 `make test`，兩次結果相同。每次 Swift 共 2,521 項，2,507 項通過、14 項略過、0 項失敗。外掛 12 組全部通過。
- 略過的 14 項包括既有 `MIMEParserTests.testRealEmlxParsing`（需真實信箱 URL），以及需明確啟用 Mail 的 13 項（7 項 `MailAppIntegrationTests` 和附件、分類、草稿基準、撰寫、回覆、特殊信箱各 1 項）。這次沒有實際寄信、改動信箱或用 IMAP／SMTP 連到真實帳號。
- `swift build -c release` 編譯通過。本機 arm64 執行檔沿用原版號，未安裝或發布。
- 透過標準輸入輸出測試 Debug 與 Release 執行檔。未設定、`auto`、`never` 三種情況皆能初始化、列舉 61 個名稱並正常結束，描述與 MCPB 清單一致，工具註記相同。六個錯誤設定都以狀態碼 2 結束，標準輸出為空，錯誤訊息未回顯設定值。以無法執行寫入的參數確認 `never` 會先攔下五個 Mail 操作，兩個直接傳送工具則進入自己的參數檢查，本機長度計算可正常使用。
- 刻意移除批次信件的 Message-ID，以及刻意在 `never` 阻擋直接傳送，對應測試都能偵測。還原後重跑通過。兩份 README 的 26 個可用名稱與設計逐一相符。
- `spectra validate path0-first-mail-access`、`spectra analyze path0-first-mail-access` 及 `git diff --check` 通過。`spectra coverage` 對應 25 個情境與 8 個範例，無缺漏。
