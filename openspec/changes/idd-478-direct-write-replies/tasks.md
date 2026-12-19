## 1. 測試先行

- [x] 1.1 Requirement: Direct-write reply drafts — 標頭、引用與參數的純函式測試。驗證：`DirectDraftReplyTests`（reference chains、a long chain is cut and folded、the HTML of a plain reply、attribution lines、an HTML original is quoted without its markup、a Markdown reply quotes in both parts、the quote goes inside the body element of an HTML reply、reply parameters、a plain reply with Bcc、the reply caveat of create_draft）。
- [x] 1.2 資料列。驗證：`DraftStoreWriterReplyTests`（rows of a reply inside a longer thread、a subject without Re is stored whole、a draft that is not a reply is stored as before、a reference row that a trigger changes fails the write）。
- [x] 1.3 整條路徑。驗證：`DirectDraftReplyOutcomeTests`（rows of a reply in a one-message thread、reversing a reply removes its reference rows、include_original false quotes nothing、unusable originals、the account of from_address is preferred、an original in another account can be answered）。
- [x] 1.4 Requirement: Composing tools never inject a body via AppleScript — 回覆的內文在引用之外。驗證：`DirectDraftReplyOutcomeTests`（the supplied body of a reply stands outside the quote）。
- [x] 1.5 Requirement: Direct-write path marks — 計時代碼。驗證：`DirectDraftReplyOutcomeTests`（a reply whose original is not found records the reply_original code）。

## 2. 實作

- [x] 2.1 `DraftStoreWriter`：`message_references`、`root_status`、`subject_prefix`、讀回、還原、依呼叫檢查欄位。驗證：1.2 綠；拿掉還原的刪除會讓 1.3 轉紅。
- [x] 2.2 `DirectDraftReply.swift` 與索引查詢。驗證：1.1、1.3 綠。
- [x] 2.3 Requirement: Direct-write draft path — 第 10 道閘門與「只能直接寫入」的錯誤。驗證：1.1、1.3 綠；凍結段與 `ensureRead` 不動。
- [x] 2.4 `Server.swift` 的參數與說明、規則、README、CHANGELOG、`mcpb/manifest.json`。驗證：守門測試綠；內容審閱。
- [x] 2.5 全部測試兩個 bundle 0 failures。
