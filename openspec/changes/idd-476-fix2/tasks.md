## 1. 測試先行

- [ ] 1.1 [P] Requirement: Direct-write draft path — 括號內有空白的位址。驗證：`DirectDraftPathTests.testAPaddedBareAngleAddressIsEligibleAndWrittenTrimmed`（spec-example: message-composition / a padded bare angle address is eligible and written trimmed）。
- [ ] 1.2 [P] 名字有兩個連續空白時加引號，以 RFC 5322 phrase 解析驗證。驗證：`DirectDraftMessageTests.testANameWithTwoSpacesIsQuoted`（spec-example: message-composition / a name with two spaces is quoted）。
- [ ] 1.3 [P] `comment` 欄為 NOCASE 的 store 拒絕大小寫不同的名字。驗證：`DraftStoreWriterRecipientTests.testANocaseCommentColumnRefusesADifferentlyCasedName`（spec-example: message-composition / a NOCASE comment column refuses a differently cased name）。
- [ ] 1.4 [P] 200／201 octets 的邊界。驗證：`DirectDraftMessageTests.testNamesOf200And201Octets`（spec-example: message-composition / names of 200 and 201 octets）。
- [ ] 1.5 [P] Bcc 呼叫的 CSV 兩列與 `=?utf-8?B?QW5u?=` 的外層編碼。驗證：`DirectDraftPathOutcomeTests.testABccCallEndsWithTheBccFallbackNote`、`DirectDraftMessageTests.testHostileDisplayNamesRoundTripWithinTheLineLimits`。

## 2. 實作

- [ ] 2.1 `DirectDraft.recipientProblem`：沒有名字時，`<` 與 `>` 之間的空白不算位址。驗證：1.1 綠。
- [ ] 2.2 `DirectDraft.renderMailbox`：名字有兩個連續空白時寫成 quoted string；`encodedWords` 逐字元送進 chunk。驗證：1.2、1.4、1.5 綠，既有測試綠。
- [ ] 2.3 `DraftStoreWriter.insert`：`comment` 以 `COLLATE BINARY` 查詢。驗證：1.3 綠。
- [ ] 2.4 CHANGELOG；全部測試兩個 bundle 0 failures；DirectWriteSafetyGuardTests 不改即綠。
