## 1. 測試先行

- [ ] 1.1 [P] Requirement: Direct-write draft path — rich 內文帶 Bcc。驗證：`DirectDraftPathOutcomeTests.testARenderableRichBodyWithBccFailsWithTheBccReason`（spec-example: message-composition / a renderable rich body with Bcc fails with the Bcc reason in the whole attempt）。
- [ ] 1.2 [P] 渲染後超過上限。驗證：`DirectDraftPathOutcomeTests.testMarkdownThatRendersOverTheLimitIsRefusedWithTheLimit`（spec-example: message-composition / Markdown that renders over the limit is refused with the limit）。
- [ ] 1.3 [P] 998 octets 加 CR。驗證：`DirectDraftMessageTests.testAPlainLineOf998OctetsEndingInACRIs7bit`（spec-example: message-composition / a plain line of 998 octets ending in a CR is 7bit）。
- [ ] 1.4 [P] 中文解碼。驗證：`DirectDraftMessageTests.testCJKMarkdownDecodesToItsTextInBothParts`（spec-example: message-composition / CJK Markdown decodes to its text in both parts）。
- [ ] 1.5 [P] Requirement: Composing tools input schema exposes format parameter — 說明。驗證：`ServerSchemaTests.testTheFormatDescriptionNamesTheLimitAndTheLinkSchemes` 加斷言。

## 2. 實作

- [ ] 2.1 渲染後超過上限的錯誤說出上限。驗證：1.2 綠，IMAP 草稿測試綠。
- [ ] 2.2 說明、README、CHANGELOG；重生 `mcpb/manifest.json`。驗證：1.5 與 `ManifestToolsSetEqualityTests` 綠。
- [ ] 2.3 全部測試兩個 bundle 0 failures。
