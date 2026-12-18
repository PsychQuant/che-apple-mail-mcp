## 1. 測試先行

- [ ] 1.1 [P] Requirement: Direct-write draft path — 沒有唯一鍵的 store 不多一列。驗證：`DraftStoreWriterRecipientTests.testNoDuplicateAddressRowWithoutAUniqueKey`（spec-example: message-composition / no duplicate address row without a unique key）。
- [ ] 1.2 [P] 附件與 Bcc 同時出現時回報附件。驗證：`DirectDraftPathTests.testABccCallWithAnAttachmentNamesTheAttachmentReason`（spec-example: message-composition / a bcc call with an attachment names the attachment reason）。
- [ ] 1.3 [P] 名字結尾有空白時加引號。驗證：`DirectDraftMessageTests.testANameWithATrailingSpaceIsQuoted`（spec-example: message-composition / a name with a trailing space is quoted）。
- [ ] 1.4 [P] 括號內有換行時走 GUI 路徑。驗證：`DirectDraftPathTests.testAFoldedBareAngleAddressTakesTheGuiPath`（spec-example: message-composition / a folded bare angle address takes the GUI path）。
- [ ] 1.5 NOCASE store：writer 的錯誤訊息，以及經 path 時沒有上傳請求、GUI 路徑跑一次。驗證：`DraftStoreWriterRecipientTests.testANocaseCommentColumnRefusesADifferentlyCasedName`、`DirectDraftPathOutcomeTests.testANocaseCommentColumnSendsTheCallToTheGuiPathWithoutAnUploadRequest`（spec-example: message-composition / a NOCASE comment column sends the call to the GUI path without an upload request）。
- [ ] 1.6 Requirement: Direct-write path marks — 情境加上 format plain 與沒有附件的前提；既有測試照舊。驗證：`DirectDraftPathTests.testIneligibleCallRecordsExactlyEnterAndReturned`（spec-example: compose-timing / a bcc call records enter and returned with the bcc code）。

## 2. 實作

- [ ] 2.1 `DraftStoreWriter.insert` 先查再寫。驗證：1.1、1.5 綠；既有 writer 測試綠。
- [ ] 2.2 `DirectDraft.renderMailbox` 名字前後有空白時加引號。驗證：1.3 綠。
- [ ] 2.3 CHANGELOG 修正 loose collation 的寫法；Bcc 測試註明 store 沒有開啟的理由。驗證：內容審閱。
- [ ] 2.4 全部測試兩個 bundle 0 failures；DirectWriteSafetyGuardTests 不改即綠。
