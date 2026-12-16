## Problem

#785 第 1 輪 verify：新的掃描器在 `head` 的 `title` 文字裡看到字面的 `<script>` 或 `<!--` 就跳到輸入結尾，正文消失；`script`／`style` 的結束標籤不再看引號。另有幾個規格沒有交代的情況：`head` 裡的 `template`、SVG 裡自閉合的 `style`、沒有可見文字的 HTML、空註解的寫法、`script` 的舊式註解包裝。

## Root Cause

`title` 的內容也是不解讀標記的文字，卻被當成一般標記掃描；結束標籤另寫了一段找 `>` 的程式，沒有沿用引號感知的那一段；隱藏狀態只記一個元素。

## Proposed Solution

`title` 與 `script`、`style` 一樣讀到自己的結束標籤，內容不輸出。結束標籤與一般標籤共用同一段找結尾的程式，名稱後只認 HTML 的空白字元。隱藏狀態改成堆疊。`svg`、`math` 裡自閉合的 `script`、`style`、`title` 沒有內容。規格寫明空註解、沒有可見文字時的拒絕，以及 `script` 內容在第一個結束標籤結束。

## Non-Goals

- 不實作 HTML 的 script 雙重跳脫狀態：規格改為寫明內容在第一個 `</script` 結束標籤結束。
- CDATA 區段、`<textarea>`、`<plaintext>` 仍不處理。

## Success Criteria

- 規格兩個範例的每一列都由帶標記的測試逐列驗證。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `imap-mime-drafts`: 修改純文字替代段的 requirement

## Impact

- Affected specs: `imap-mime-drafts`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`、`Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift`
