## Problem

#785 第 2 輪 verify：修正輪加的 `svg`／`math` 自閉合特例有兩種情況會讓 `style` 的內容進到純文字段（沒有引號的屬性值以 `/` 結尾；`foreignObject` 裡照 HTML 規則解析的元素）。沒有可見文字的檢查放在寄件帳號與附件的檢查之前，改變了回報的原因。一般標籤的名稱把 U+000B 當成分隔符。省略 `</head>` 時 `<body>` 之後的正文被隱藏。

## Root Cause

自閉合要知道元素所在的命名空間才判斷得對，掃描器沒有這個資訊，用祖先標籤的深度與 `>` 前一個位元組去猜。

## Proposed Solution

拿掉自閉合的特例：`script`、`style`、`title` 的起始標籤一律開始一段不輸出的內容，`template` 的起始標籤一律開始隱藏。掃描器在分不清的時候選擇隱藏，不選擇輸出。標籤名稱到 HTML 的空白、`/` 或 `>` 為止。`<body>` 起始標籤結束 `head` 的隱藏。沒有可見文字的檢查移到寄件帳號與附件的檢查之後、讀憑證之前。

## Non-Goals

- 字元參照的解碼時機、`iframe` 這類元素、沒有 `<body>` 起始標籤時省略 `</head>` 的情況：另開的 follow-up issue。

## Success Criteria

- 規格範例每一列由帶標記的測試逐列驗證。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `imap-mime-drafts`: 修改純文字替代段的 requirement

## Impact

- Affected specs: `imap-mime-drafts`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`、`IMAPMIMEDraftTool.swift`、`Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift`
