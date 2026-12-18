## 1. 測試先行

- [x] 1.1 [P] Requirement: Direct-write draft path — 惡意名字表的三項不變式。驗證：`DirectDraftMessageTests.testHostileDisplayNamesRoundTripWithinTheLineLimits`（spec-example: message-composition / hostile display names round-trip within the line limits）。
- [x] 1.2 [P] 短 encoded 名字與裸位址分行。驗證：`DirectDraftMessageTests.testAShortEncodedNameAndABareAddressGoOnSeparateLines`（spec-example: message-composition / a short encoded name and a bare address go on separate lines）。
- [x] 1.3 [P] 條件 5 先於條件 6。驗證：`DirectDraftPathTests.testAControlCharacterInACcNameOutranksABadToAddress`（spec-example: message-composition / a control character in a Cc name outranks a bad To address）。
- [x] 1.4 [P] 位址去空白、quoted-pair 名字解碼後存。驗證：`DirectDraftPathTests.testAPaddedBareToIsStoredWithoutItsSpaces`（spec-example: message-composition / a padded bare To is stored without its spaces）與 `DirectDraftPathTests.testAQuotedNameWithQuotedPairsIsStoredDecoded`（spec-example: message-composition / a quoted name with quoted-pairs is stored decoded）。
- [x] 1.5 帶名 To／Cc 的草稿在上傳請求失敗後於 GUI 路徑前已還原。驗證：`DirectDraftPathOutcomeTests.testNamedToAndCcRowsAreGoneWhenTheGuiPathStarts`（spec-example: message-composition / named To and Cc rows are gone when the GUI path starts）。
- [x] 1.6 Bcc 呼叫的 GUI 結果字尾。驗證：`DirectDraftPathOutcomeTests.testABccCallEndsWithTheBccFallbackNote`（spec-example: message-composition / a Bcc call ends with the Bcc fallback note）。
- [x] 1.7 寫入失敗測試改在 `.filePlaced` 丟出指定錯誤。驗證：`DraftStoreWriterRecipientTests.testAFailedWriteLeavesNoNewAddressRow`。

## 2. 實作

- [x] 2.1 `DirectDraft`：`renderMailbox` 回傳是否編碼；`addressHeader` 依此分行；`encodedWords` 對超過 45 octets 的單一字元在 scalar 間切開；條件 5、6 依序。驗證：1.1–1.4 綠，既有 `DirectDraftMessageTests` 綠。
- [x] 2.2 `Server.swift` 的 `create_draft` 說明限定 GUI 路徑行為；重新產生 `mcpb/manifest.json`。驗證：`ManifestToolsSetEqualityTests` 綠。
- [x] 2.3 `.claude/rules/r-must-direct-db.md` 例外段寫明 #476；CHANGELOG 修正折行描述。驗證：內容審閱。
- [x] 2.4 全部測試兩個 bundle 0 failures；DirectWriteSafetyGuardTests 不改即綠。
