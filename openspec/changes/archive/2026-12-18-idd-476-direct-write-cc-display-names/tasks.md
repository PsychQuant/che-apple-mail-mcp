## 1. 測試先行（RED）

- [x] 1.1 [P] Requirement: Direct-write draft path — Eligibility keeps a closed list of ten：表格裡七種收件人寫法的判定。驗證：`DirectDraftMessageTests.testRecipientFormsAndTheirEligibility`（spec-example: message-composition / recipient forms and their eligibility），在實作前轉紅。
- [x] 1.2 [P] Recipient model carries address, display name and kind 與 Insert writes addresses by address and comment：兩個 To、一個 Cc 寫出的 `recipients` 與 `addresses` 列。驗證：`DraftStoreWriterRecipientTests.testRowsForTwoToRecipientsAndOneCcRecipient`（spec-example: message-composition / rows for two To recipients and one Cc recipient），測試 store 帶真的 `UNIQUE(address COLLATE NOCASE, comment COLLATE BINARY)` 與 `UNIQUE(message, type, position)`。
- [x] 1.3 [P] 同名同位址重用既有列。驗證：`DraftStoreWriterRecipientTests.testAnAddressAlreadyKnownUnderTheSameNameIsReused`（spec-example: message-composition / an address already known under the same name is reused）。
- [x] 1.4 [P] Address headers fold one mailbox per line：帶名 To 與非 ASCII Cc 的標頭。驗證：`DirectDraftMessageTests.testHeadersForANamedToAndANonAsciiCc`（spec-example: message-composition / headers for a named To and a non-ASCII Cc）。
- [x] 1.5 [P] 純位址 To、沒有 Cc 的標頭不變。驗證：`DirectDraftMessageTests.testABareToWithNoCcKeepsItsHeader`（spec-example: message-composition / a bare To with no Cc keeps its header）。
- [x] 1.6 [P] 長 Cc 清單每行一個 mailbox。驗證：`DirectDraftMessageTests.testALongCcListFoldsOneMailboxPerLine`（spec-example: message-composition / a long Cc list folds one mailbox per line）。
- [x] 1.7 [P] Tool description names the pending live check。驗證：`DirectDraftPathTests.testTheCreateDraftDescriptionCarriesThe480Caveat`（spec-example: message-composition / the create_draft description carries the #480 caveat）。
- [x] 1.9 [P] Requirement: Direct-write path marks：含 bcc 的呼叫記下 `enter`、`returned`，outcome `not_attempted:bcc`。驗證：`DirectDraftPathTests.testIneligibleCallRecordsExactlyEnterAndReturned`（spec-example: compose-timing / a bcc call records enter and returned with the bcc code）。
- [x] 1.8 Path passes cc through before the frozen section：帶名 To 與 Cc 的呼叫走完直接寫入，store 裡的收件人列與 Example 相同；含 Bcc 的呼叫回 `notAttempted(.ineligible(.bcc))`、timing code `not_attempted:bcc`。驗證：`DirectDraftPathOutcomeTests.testANamedToAndCcAreWrittenDirectly` 與 `DirectDraftPathTests` 中改寫的 bcc 測試。

## 2. 實作（GREEN）

- [x] 2.1 `DraftStoreWriter`：`Recipient`（address、displayName、kind）、`Draft.recipients`、保留 `toAddresses:` 便利建構式；`insert` 依 address 與 comment 寫入並查回，`type` 與 `position` 照清單。驗證：1.2、1.3 綠；`DraftStoreWriterTests`、`DraftStoreWriterDirectoryTests` 仍綠。
- [x] 2.2 `DirectDraft.eligibility`：`.bcc`、`.displayNameControlCharacter`、條件 6 涵蓋 To 與 Cc 與未加引號的逗號；`recipients(to:cc:)` 解析出 `Recipient` 清單。驗證：1.1 綠。
- [x] 2.3 `DirectDraft.buildMessage` 改收 `Recipient` 清單並以 `addressHeader` 寫 `To:` 與 `Cc:`；`formatMailbox` 對超長 ASCII 名字改用 encoded words。驗證：1.4、1.5、1.6 綠，既有 `DirectDraftMessageTests` 仍綠。
- [x] 2.4 `DirectDraftPath.attemptSteps`：只改 `timer.mark("inserted")` 之前，把收件人清單交給 `buildMessage` 與 `Draft`。驗證：1.8 綠；`DirectWriteSafetyGuardTests` 不改即綠。
- [x] 2.5 `Server.swift` 的 `create_draft` 說明加上 #480 但書。驗證：1.7 綠。

## 3. 文件與收尾

- [x] 3.0 規格措辭：Requirement: Ineligible composing calls fail without side effects 第 6 項、Requirement: Draft display-name recipients are filled through AX-addressed fields 與 Requirement: Draft recipient receipt verifies addresses after save 限定 GUI 路徑（delta spec 已寫，三者皆 No executable check，GUI 路徑行為不變）。驗證：既有 GUI 路徑測試（`RecipientDisplayNameTests`、`DraftRecipientReceiptTests`）不改即綠，並確認直接寫入的結果不含 `recipients_verified`（1.8 一併斷言）。
- [x] 3.1 `.claude/rules/compose-wrapper-free.md` 與 `plugin/rules/compose-wrapper-free.md`：直接寫入那一列與「兩項能力損失」第 2 項寫明直接寫入可以寫 Cc 與顯示名（Bcc 除外）。驗證：兩份內容相同的段落用 `diff` 比對。
- [x] 3.2 `CHANGELOG.md` 的 Unreleased 加 #476 條目，含 timing code 改名。驗證：內容審閱。
- [x] 3.3 全部測試：`swift test`，分別讀 CheAppleMailMCPTests 與 MailSQLiteTests 兩個 bundle 的 `Executed N tests` 行，都是 0 failures；對 1.2 與 1.4 各做一次 mutation（改回 `type 0` 或拿掉 `Cc:` 標頭）確認轉紅。
