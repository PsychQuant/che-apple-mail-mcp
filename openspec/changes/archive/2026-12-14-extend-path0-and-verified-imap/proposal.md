## Summary

沿用 Path 0 優先、Path 4 補足的決定，完成第一階段之後的讀取、寫入查證與撰寫工作。帳號、信箱、信件及伺服器識別資訊對不上時拒絕變更。只有呼叫端明確選擇 IMAP 才能直接修改伺服器。

## Motivation

第一階段的 61 個工具名稱仍有 35 個依賴 Mail。兩個地址解析工具根本不需要開啟 Mail。本機設定、智慧型信箱與草稿查詢可在資料足夠時直讀。已讀狀態則同時出現在資料列、位元旗標、計數與遠端紀錄，必須確認同步機制。檢查 macOS 27 的 V10 結構後，11 個觸發器中沒有一個寫入同步佇列。直接修改正式資料庫無法因此得到上傳保證。

## Proposed Solution

- 用 Swift 處理地址。優先讀取可驗證的本機規則、簽名、SMTP 設定與 Mail 版本。補上 #763 的兩個智慧型信箱讀取工具及明確指定的帳號信箱角色，避免猜測。
- 在隔離的 SQLite 資料庫重現已讀、旗標、未讀數與同步佇列的變化。逐項記錄可以直接寫與必須保留原路徑的原因。
- `mark_read`、`flag_email`、`move_email`、`copy_email`、`delete_email` 支援明確的 `transport: "imap"`。透過 Path 0 取得本機與遠端的身分證據，經 Path 4 再次比對、執行一次並回讀。刪除只移到已核實的垃圾桶。
- 試點草稿已在伺服器確認，本機索引 60 秒內仍無法定位。只在明確要求時，已讀與旗標可改用完整草稿收據，仍須查回伺服器核實身分。
- `create_draft` 可明確選用 IMAP，支援顯示名稱、副本、純文字或 HTML、附件與回覆串連。保留現有 `append_draft` 的介面，以及確認後另行呼叫 `send_draft` 的界線。採用 #756 已有的收件人處理成果，不放寬未核實的正式資料庫寫入。
- 整合測試涵蓋 `auto`、`never`、舊版呼叫、失敗時不重試，以及不含個資的實驗結果。

## Impact

- Affected specs: `mail-access-policy`、`local-mail-readers`、`verified-imap-mutations`、`imap-mime-drafts`、`message-composition`、`special-mailbox-resolution`。
- Affected code:
  - Modified: `Sources/CheAppleMailMCP/Server.swift`、`Sources/CheAppleMailMCP/ToolAccess.swift`、`Sources/CheAppleMailMCP/MailAccessPolicy.swift`、`Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift`、`Sources/MailSQLite/EnvelopeIndexReader.swift`、`Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift`、`mcpb/manifest.json`、`server.json`、`README.md`、`README_zh-TW.md`、`CHANGELOG.md`、`.claude/rules/r-must-direct-db.md`、`.claude/rules/direct-transport.md`。
  - New: 本機讀取、智慧型信箱、遠端操作與 MIME 草稿的 Swift 實作及測試，隔離實驗與判定紀錄。
