## 1. 獨立功能與隔離驗證

- [x] 1.1 [P] 本機地址與設定。實作 Parse single addresses without Mail 與 Read local settings before automation，先以引號、註解、格式錯誤、簽名檔、規則及 SMTP 測試建立失敗案例，以 `swift test --filter LocalMailReader` 驗證，對照本機可讀的結構。
- [x] 1.2 [P] 核對信箱角色。實作 Verify configured mailbox roles before reading 與 Read smart mailboxes and evaluate supported criteria，選用 #763 的讀取部分。用 `swift test --filter 'SmartMailbox|LocalMailboxRole'` 驗證路徑、重名、排除條件與禁止操作 Mail 時零次原生呼叫。
- [x] 1.3 [P] 伺服器草稿。實作 Compose MIME drafts without Mail 及 Validate attachments before direct append。用 `swift test --filter IMAPMIMEDraft` 驗證收件人、折行、回覆、附件、安全拒絕及未知結果，原送件檢查必須保留。
- [x] 1.4 [P] 已讀狀態隔離實驗。實作 Measure local flag updates in isolation，使用合成資料、唯讀結構與 SQLite 測試，驗證佇列、計數、重開、衝突與復原。將可重現指令和逐項結果寫在 `docs/path0-write-evidence.md`。

## 2. 遠端信件操作

- [x] 2.1 依照 Verify the remote identity before any mutation 實作本機 UID 證據與伺服器身分核對。用 `swift test --filter 'LocalIMAPIdentity|VerifiedIMAP'` 驗證不一致、無法定位與跨帳號皆不得寫入。
- [x] 2.2 [after: 2.1] 實作 Change a single flag and read it back。用傳送替身驗證已讀與旗標、無須變更、失聯、伺服器回讀不符及拒絕重做。
- [x] 2.3 [after: 2.1] 實作 Verify move copy and trash without broad expunge。以 `VerifiedIMAP` 測試核對來源和目的 UID、拒絕缺少 MOVE 或特殊信箱，確保單一指令與後續回讀失敗不重送。
- [x] 2.4 [after: 2.2, 2.3] 遠端信件操作接上 SwiftMail，支援明確限制的 IMAP 寫入路徑。以 `swift build`、`swift test --filter VerifiedIMAP` 和指令層測試確認沒有廣泛清除或靜默轉交 Mail 的行為。

- [x] 2.5 [after: 2.2] 尚未同步的草稿。實作 Verify pending draft receipts without a local row，以 `VerifiedIMAPTests` 與 `MailAccessPolicyTests` 確認兩個旗標工具可核實新草稿，缺少收據欄位、多重選擇、非草稿及刪除操作均拒絕。試點驗證只對這次建立的本人草稿操作並核對清理結果。

## 3. 工具整合與驗收

- [x] 3.1 [after: 1.1, 1.2] 將本機讀取與智慧型信箱查詢接進 MCP，保留工具註記、既有結果及特殊信箱的證據界線。以 `LocalMailReader`、`LocalMailboxRole`、`SmartMailbox` 與 `MailAccessPolicyTests` 測試兩種策略。
- [x] 3.2 [after: 1.3, 2.4] 實作 Enforce the complete operation before touching Mail 與 Direct transport remains explicit and independent，拒絕無效選項，未選用伺服器時維持原語意。用 MCP 處理層測試確認草稿、旗標與搬移只走選定路徑。
- [x] 3.3 [after: 3.1, 3.2] 同步規則、README、中英文工具清單、MCPB（含套件設定與資料流向）及 CHANGELOG，檢閱限制與實驗結果。用 `ExportAllowedRootsConfigTests`、`ManifestToolsSetEqualityTests`、`ToolCountCensusGuardTests` 驗證註冊資料。核實 Composing tools accept a format parameter、Plain mode preserves existing behavior、Signature preservation is out of scope、Composing tools input schema exposes format parameter、Composing tools never inject a body via AppleScript 和 Per-account special-mailbox name resolution，對照原生與新增模式的行為測試。
- [x] 3.4 [after: 1.4, 3.3] 執行 `make test`、`swift build -c release`、MCP 握手、`spectra validate extend-path0-and-verified-imap`、`git diff --check`，記錄成功、略過以及尚未實機驗證的範圍。

## 驗證紀錄

- 2026-12-14 在 macOS 本機執行 `make test`。Swift 共 2,650 項，2,635 項通過、15 項略過、0 項失敗。外掛 12 組全數通過。一般測試略過 1 項須指定真實郵件檔的解析、13 項原生 Mail 整合與 1 項需個別授權的 iCloud 試驗。
- 經授權的獨立試驗僅使用本次建立的 3 封本人草稿。首輪索引未能定位，沒有變更旗標。後兩輪共 8 次已讀與旗標變更均由 IMAP 和本機索引分別確認。三封都已按 UID 和 Message-ID 核對清除。沒有寄送、操作既有郵件或直接寫入正式資料庫。IMAP 搬移、複製、移到垃圾桶及缺少旗標的回應使用本機模擬伺服器，MIME 草稿使用測試替身。沒有用真實帳號驗證這些操作。
- `python3 Experiments/Path0Flags/verify.py` 以唯讀方式取得結構，在暫存資料庫重現 11 個觸發器。合成資料改寫、復原、重開和寫入鎖測試通過，未觀察到任何新增上傳動作。記錄見 `docs/path0-write-evidence.md`。
- `swift build -c release` 成功，仍有 SwiftMail 搜尋 API 等編譯警告。Debug、Release 的標準輸入輸出連線均驗過未設定、`auto`、`never`、63 個工具名稱、描述與註記，以及 6 種無效設定。MCPB 開發套件另驗證雜湊、檔案、版本、設定展開及工具呼叫。未安裝到桌面程式。執行檔為 arm64 開發版，沿用原版號，未進行公開發行簽署或發布。
- `spectra validate extend-path0-and-verified-imap`、`spectra analyze`、`git diff --check` 通過。`spectra coverage` 的 38 個情境與 12 個範例均有測試標記。以 HEAD 的規格副本比對確認，全專案的 `archive-mail-attachments` 原本就欠缺需求標題。本次沒有變更該規格。
