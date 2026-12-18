## 1. 測試先行

- [x] 1.1 [P] Requirement: Composing tools accept a format parameter — 解析測試移進 `ComposeRefusalTests` 類別、涵蓋 HTML。驗證：`ComposeRefusalTests.testMarkdownIsAcceptedWithTheDirectWriteAndRefusedWithoutIt` 出現在測試輸出中（spec-example: message-composition / markdown is accepted with the direct write and refused without it）。
- [x] 1.2 [P] Requirement: Direct-write draft path — NUL。驗證：`DirectDraftMessageTests.testANulInCallerHTMLMakesTheHTMLPartQuotedPrintable`（spec-example: message-composition / a NUL in caller HTML makes the HTML part quoted-printable）。
- [x] 1.3 [P] 單獨 CR 與 CRLF。驗證：`DirectDraftMessageTests.testABareCRIsEncodedAndACRLFLineOf998OctetsStays7bit`（spec-example: message-composition / a bare CR is encoded and a CRLF line of 998 octets stays 7bit）。
- [x] 1.4 [P] 整條路徑。驗證：`DirectDraftPathOutcomeTests.testAMarkdownDraftWrittenThroughTheWholeAttemptCarriesBothParts`（spec-example: message-composition / a Markdown draft written through the whole attempt carries both parts）。
- [x] 1.5 [P] Markdown 上限。驗證：`DirectDraftPathTests.testAMarkdownBodyOverTheLimitIsIneligible`（spec-example: message-composition / a Markdown body over the limit is ineligible）。
- [x] 1.6 [P] 還原後的措辭。驗證：`DirectDraftPathTests.testARichCallWhoseUploadRequestFailedFailsAfterTheRollback` 加斷言。
- [x] 1.7 [P] plain 版面逐位元組。驗證：`DirectDraftMessageTests.testAPlainBodyKeepsItsLayout` 改為比對字面值。

## 2. 實作

- [x] 2.1 `textPart` 的 `7bit` 判斷；eligibility 不渲染 `plain`。驗證：1.2、1.3、1.5 綠，既有 MIME 測試綠。
- [x] 2.2 `richFormatRefusal` 依情況措辭。驗證：1.6 綠，1.5 原有 Bcc 測試綠。
- [x] 2.3 工具說明、規則、CHANGELOG；重生 `mcpb/manifest.json`。驗證：`ComposeDisclosureGuardTests`、`ManifestToolsSetEqualityTests` 綠；兩份 `compose-wrapper-free.md` 的改動相同。
- [x] 2.4 全部測試兩個 bundle 0 failures；`DirectWriteSafetyGuardTests` 不改即綠。
