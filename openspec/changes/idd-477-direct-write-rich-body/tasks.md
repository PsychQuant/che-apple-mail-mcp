## 1. 測試先行

- [ ] 1.1 [P] Requirement: Direct-write draft path — Markdown 的兩個部分。驗證：`DirectDraftMessageTests.testMarkdownGivesStrongTextInHTMLAndItsWordsInPlainText`（spec-example: message-composition / Markdown gives strong text in HTML and its words in plain text）。
- [ ] 1.2 [P] HTML 保留原 markup。驗證：`DirectDraftMessageTests.testHTMLKeepsTheCallersMarkupAndGetsAPlainAlternative`（spec-example: message-composition / HTML keeps the caller's markup and gets a plain alternative）。
- [ ] 1.3 [P] plain 版面不變。驗證：`DirectDraftMessageTests.testAPlainBodyKeepsItsLayout`（spec-example: message-composition / a plain body keeps its layout）。
- [ ] 1.4 [P] 只有圖片的 HTML 不適用。驗證：`DirectDraftPathTests.testAnImageOnlyHTMLBodyIsIneligible`（spec-example: message-composition / an image-only HTML body is ineligible）。
- [ ] 1.5 [P] rich 呼叫帶 Bcc 失敗、不走 GUI。驗證：`DirectDraftPathTests.testARichCallWithBccFailsNamingTheBccReason`（spec-example: message-composition / a rich call with Bcc fails naming the Bcc reason）。
- [ ] 1.6 [P] 觸發失敗並還原後失敗。驗證：`DirectDraftPathTests.testARichCallWhoseUploadRequestFailedFailsAfterTheRollback`（spec-example: message-composition / a rich call whose upload request failed fails after the rollback）。
- [ ] 1.7 [P] Requirement: Composing tools accept a format parameter — 參數解析依旗標。驗證：`ComposeRefusalTests.testMarkdownIsAcceptedWithTheDirectWriteAndRefusedWithoutIt`（spec-example: message-composition / markdown is accepted with the direct write and refused without it）。
- [ ] 1.8 [P] Requirement: Composing tools input schema exposes format parameter — schema 說明。驗證：`ServerSchemaTests.testTheFormatDescriptionOfCreateDraft`（spec-example: message-composition / the format description of create_draft）。

## 2. 實作

- [ ] 2.1 `DirectDraft`：`renderBody`、eligibility 帶 body、`buildMessage` 帶 format。驗證：1.1–1.4 綠，既有 MIME 測試綠。
- [ ] 2.2 `DirectDraftPath.createDraft` 帶 format：rich 呼叫沒建成就失敗。驗證：1.5、1.6 綠。
- [ ] 2.3 `Server.swift`：`create_draft` 依旗標接受 rich format；format 與 tool 說明、#480 caveat；重生 `mcpb/manifest.json`。驗證：1.7、1.8 綠，`ComposeDescriptionDriftTests` 綠。
- [ ] 2.4 Requirement: Ineligible composing calls fail without side effects — 失敗原因第 1 條；規則（`r-must-direct-db.md`、兩份 `compose-wrapper-free.md`）與 CHANGELOG。驗證：內容審閱；凍結段與 `ensureRead` 不動，`DirectWriteSafetyGuardTests` 不改即綠。
- [ ] 2.5 全部測試兩個 bundle 0 failures。
