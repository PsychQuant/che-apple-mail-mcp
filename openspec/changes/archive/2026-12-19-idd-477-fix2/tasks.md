## 1. 測試先行

- [x] 1.1 [P] Requirement: Direct-write draft path — `plain` 帶 NUL。驗證：`DirectDraftMessageTests.testAPlainBodyHoldingANulIsQuotedPrintable`（spec-example: message-composition / a plain body holding a NUL is quoted-printable）。
- [x] 1.2 [P] 區塊記號。驗證：`DirectDraftMessageTests.testHeadingAndListMarkersStayLiteral`（spec-example: message-composition / heading and list markers stay literal）。
- [x] 1.3 [P] 渲染後超過上限。驗證：`DirectDraftPathTests.testMarkdownWhoseRenderedHTMLExceedsTheLimitIsIneligible`（spec-example: message-composition / Markdown whose rendered HTML exceeds the limit is ineligible）。
- [x] 1.4 [P] 真的上傳失敗。驗證：`DirectDraftPathOutcomeTests.testAFailedUploadRequestReversesARichWriteAndFails`（spec-example: message-composition / a failed upload request reverses a rich write and fails）。
- [x] 1.5 [P] 條件 1 的錯誤。驗證：`DirectDraftPathTests.testABodyTheRendererRefusesIsNotSentToIMAPAsARemedy`（spec-example: message-composition / a body the renderer refuses is not sent to IMAP as a remedy）。
- [x] 1.6 [P] Requirement: Composing tools input schema exposes format parameter — 說明的警語。驗證：`ServerSchemaTests.testTheFormatDescriptionOfCreateDraft` 加斷言（spec-example: message-composition / the format description of create_draft）。

## 2. 實作

- [x] 2.1 `eligibility` 接受渲染結果；`attemptSteps` 只渲染一次。驗證：既有 eligibility 與 MIME 測試綠；凍結段不動。
- [x] 2.2 `richFormatRefusal` 依原因措辭。驗證：1.4、1.5 綠。
- [x] 2.3 說明文字、`r-must-direct-db.md`、CHANGELOG；重生 `mcpb/manifest.json`。驗證：1.6 綠，`ManifestToolsSetEqualityTests` 綠。
- [x] 2.4 全部測試兩個 bundle 0 failures。
