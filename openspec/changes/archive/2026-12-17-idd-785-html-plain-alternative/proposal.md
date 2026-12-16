## Problem

IMAP 的 `create_draft` 在 `format: "html"` 時自己從 HTML 產生純文字替代段。掃描器把註解當成一般標籤，用第一個沒被引號包住的 `>` 當結尾：註解裡有 `>` 時後半段變成可見文字，註解裡單獨一個撇號會吃掉後面的可見文字；`<template>` 的內容沒有被隱藏。

## Root Cause

`plainAlternative` 沒有區分註解、原始文字元素（`script`、`style`）與一般標籤，三者共用同一套「名稱加引號」的掃描。

## Proposed Solution

註解讀到 `-->` 為止，沒有結尾就到輸入結束。`script` 與 `style` 的內容讀到對應的結束標籤為止，不解讀裡面的 `<` 與引號。`template` 與 `head` 一樣隱藏，`template` 可以巢狀。一般標籤照舊用引號感知的方式找結尾。

## Non-Goals

- 不做完整的 HTML 解析：CDATA 區段、`<textarea>`、`<title>` 在 `head` 以外的情況、`<plaintext>` 不處理。
- 不改 HTML 部分本身：它照呼叫端給的內容原樣放進草稿。

## Success Criteria

- 規格範例的每一列，輸入的 HTML 產生的純文字替代段正好是該列的預期值。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `imap-mime-drafts`: 新增純文字替代段不含註解與隱藏元素內容的 requirement

## Impact

- Affected specs: `imap-mime-drafts`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`、`Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift`、`CHANGELOG.md`
