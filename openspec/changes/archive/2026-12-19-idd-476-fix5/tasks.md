## 1. 測試先行

- [x] 1.1 [P] Requirement: Direct-write draft path — 略過 Cc 的 trigger 讓寫入失敗。驗證：`DraftStoreWriterRecipientTests.testATriggerThatIgnoresCcRowsFailsTheWrite`（spec-example: message-composition / a trigger that ignores Cc rows fails the write）。
- [x] 1.2 [P] 同一個 trigger 經直接寫入路徑。驗證：`DirectDraftPathOutcomeTests.testAnIgnoredCcRowSendsTheCallToTheGuiPathWithoutAnUploadRequest`（spec-example: message-composition / an ignored Cc row sends the call to the GUI path without an upload request）。
- [x] 1.3 [P] Cc 回滾測試的 trigger 先確認 To 列。驗證：`DraftStoreWriterRecipientTests.testAFailingCcInsertAfterTheToInsertLeavesNothing`。
- [x] 1.4 [P] `He said "hi" \ ok` 的 quoted 寫法。驗證：`DirectDraftMessageTests.testHostileDisplayNamesRoundTripWithinTheLineLimits`。

## 2. 實作

- [x] 2.1 `DraftStoreWriter.insert`：commit 前讀回並比對收件人列。驗證：1.1、1.2 綠；既有 writer 測試綠。
- [x] 2.2 CHANGELOG 的空白說明限定可照原樣寫的名字。驗證：內容審閱。
- [x] 2.3 全部測試兩個 bundle 0 failures；DirectWriteSafetyGuardTests 不改即綠。
