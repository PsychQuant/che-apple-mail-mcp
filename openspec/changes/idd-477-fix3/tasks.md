## 1. 測試先行

- [ ] 1.1 [P] Requirement: Direct-write draft path — 過大的 Markdown 不交給 parser。驗證：`DirectDraftMessageTests.testATooLargeMarkdownSourceIsRefusedBeforeParsing`（spec-example: message-composition / a too-large Markdown source is refused before parsing）。
- [ ] 1.2 [P] Requirement: Composing tools accept a format parameter — 未知 format 列出三個值。驗證：`ComposeRefusalTests.testAnUnknownFormatWithTheDirectWriteNamesAllThreeValues`（spec-example: message-composition / an unknown format with the direct write names all three values）。
- [ ] 1.3 [P] schema 說明釘住變數只管 Mail 路徑。驗證：`ServerSchemaTests.testTheFormatDescriptionOfCreateDraft` 加斷言。
- [ ] 1.4 [P] `plain` 內文結尾的 CR 仍是 `7bit`。驗證：`DirectDraftMessageTests.testATrailingCRInAPlainBodyStaysSevenBit`。

## 2. 實作

- [ ] 2.1 `renderBody` 的大小檢查與可注入 parser；`isSevenBitSafe` 一次掃過。驗證：1.1、1.4 綠，既有 NUL／CR／998 測試綠。
- [ ] 2.2 `parseCreateDraftBodyFormat` 的錯誤訊息。驗證：1.2 綠。
- [ ] 2.3 規則、註解、CHANGELOG。驗證：內容審閱；凍結段不動。
- [ ] 2.4 全部測試兩個 bundle 0 failures。
