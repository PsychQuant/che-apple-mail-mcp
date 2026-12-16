## 1. 測試先行（RED）

- [x] 1.1 `Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift` 新增對照表測試，帶標記 `spec-example: imap-mime-drafts / HTML to plain alternative`（同時帶 `spectra-scenario:` 寫法）。驗證：實作前註解與 `template` 的幾列失敗。

## 2. 實作（GREEN）

- [x] 2.1 The plain-text alternative leaves out comments and hidden elements — 改寫 `IMAPMIMEDraftBody.plainAlternative`。驗證：1.1 轉綠，整套測試綠。

## 3. 文件

- [x] 3.1 `CHANGELOG.md` Unreleased。
