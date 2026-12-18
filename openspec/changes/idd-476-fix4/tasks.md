## 1. 測試先行

- [x] 1.1 [P] Requirement: Direct-write draft path — REPLACE 鍵讓寫入失敗。驗證：`DraftStoreWriterRecipientTests.testAReplaceKeyOnRecipientsFailsTheWrite`（spec-example: message-composition / a REPLACE key on recipients fails the write）。
- [x] 1.2 [P] Cc 寫入失敗時整筆還原。驗證：`DraftStoreWriterRecipientTests.testAFailingCcInsertAfterTheToInsertLeavesNothing`（spec-example: message-composition / a failing Cc insert after the To insert leaves nothing）。
- [x] 1.3 [P] 具名位址括號內邊緣的換行走 GUI 路徑。驗證：`DirectDraftPathTests.testANamedAddressWithALineBreakInsideTheBrackets`（spec-example: message-composition / a named address with a line break inside the brackets）。
- [x] 1.4 [P] round trip 比對 UTF-8 位元組；條件 6 的說明含空引號名字；說明的 #480 但書。驗證：`DirectDraftMessageTests.testHostileDisplayNamesRoundTripWithinTheLineLimits`、`DirectDraftPathTests.testIneligibleCodesMatchTheSpecList`、`DirectDraftPathTests.testTheCreateDraftDescriptionCarriesThe480Caveat`。
- [x] 1.5 Requirement: Draft display-name recipients are filled through AX-addressed fields 與 Requirement: Draft recipient receipt verifies addresses after save — 情境寫明 GUI 路徑（No executable check，GUI 路徑行為不變）。驗證：`RecipientDisplayNameTests`、`DraftRecipientReceiptTests` 不改即綠。

## 2. 實作

- [x] 2.1 `DraftStoreWriter.insert`：`recipients` 以 `INSERT OR ABORT` 寫入。驗證：1.1、1.2 綠。
- [x] 2.2 `DirectDraft.Ineligible.unsupportedAddress` 的說明加上空引號名字；`Server.swift` 說明的斷句；重產 manifest。驗證：1.4 綠、`ManifestToolsSetEqualityTests` 綠。
- [x] 2.3 CHANGELOG；全部測試兩個 bundle 0 failures；DirectWriteSafetyGuardTests 不改即綠。
