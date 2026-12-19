## 1. 測試先行

- [x] 1.1 [P] Requirement: Direct-write draft path — 還原後的錯誤。驗證：`DirectDraftPathTests.testARichCallWhoseUploadRequestFailedFailsAfterTheRollback` 與 `DirectDraftPathOutcomeTests.testAFailedUploadRequestReversesARichWriteAndFails` 加斷言（不含 `did not create`）。
- [x] 1.2 [P] 過大的 HTML。驗證：`DirectDraftPathOutcomeTests.testAnOversizedHTMLBodyIsRefusedWithTheLimit`（spec-example: message-composition / an oversized HTML body is refused with the limit）。
- [x] 1.3 [P] 渲染原因先於 Bcc。驗證：`DirectDraftPathOutcomeTests.testTheRenderReasonWinsOverBccInTheWholeAttempt`（spec-example: message-composition / the render reason wins over Bcc in the whole attempt）。
- [x] 1.4 [P] 上傳請求之前的寫入失敗。驗證：`DirectDraftPathOutcomeTests.testAFailedStoreWriteIsRolledBackBeforeAnyUploadRequest`（spec-example: message-composition / a failed store write is rolled back before any upload request）。
- [x] 1.5 [P] 關閉時不渲染。驗證：`DirectDraftPathTests.testADisabledDirectWriteDoesNotRenderTheBody`（spec-example: message-composition / a disabled direct write does not render the body）。
- [x] 1.6 [P] Requirement: Composing tools accept a format parameter — 空字串與非字串。驗證：`ComposeRefusalTests.testAnEmptyFormatIsPlainAndANumberNamesAllThreeValues`（spec-example: message-composition / an empty format is plain and a number names all three values）。
- [x] 1.7 [P] Requirement: Composing tools input schema exposes format parameter — 上限與 scheme。驗證：`ServerSchemaTests.testTheFormatDescriptionNamesTheLimitAndTheLinkSchemes`（spec-example: message-composition / the format description names the limit and the link schemes）。

## 2. 實作

- [x] 2.1 `richFormatRefusal` 依階段措辭；`Gate` 帶 renderer 的原因。驗證：1.1–1.4 綠；計時代碼不變。
- [x] 2.2 `eligibility` 關閉時不渲染；`parseCreateDraftBodyFormat`。驗證：1.5、1.6 綠。
- [x] 2.3 說明與 CHANGELOG；重生 `mcpb/manifest.json`。驗證：1.7 與 `ManifestToolsSetEqualityTests` 綠。
- [x] 2.4 全部測試兩個 bundle 0 failures；`DirectWriteSafetyGuardTests` 不改即綠。
