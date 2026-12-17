## Problem

#763 第五輪 verify（PR #803）回報 1 項 Blocking、14 項 In-scope fix，每一項都對應到規格的一句條文。

## Root Cause

- Blocking：規格同時要求「視窗檢查緊接在按鍵之前」與「選單項目的啟用狀態是按鍵前最後讀的東西」，兩者不可能都是最後一個；程式照後者做，所以找選單項目、等它回報狀態的那幾秒內開的視窗看不到。
- 重試：checkbox、popup、文字欄位在每次重試時重讀「舊值」，下一次嘗試一開始才出現的第三個值被當成新的基準。
- 選單：只有同一次開啟的第二、三次嘗試才確認選單已關；辨識語言時開的 popup 沒有先讀現值。
- 列信：專用連線在排除信箱解析之後才開；帳號 id 相同的本機信箱被一起排除；NUL 檢查用解碼後的長度比對；URL 用字元等價比較。
- 其他：格式不對的 wrapper 不計數；讀回在時限後仍會開始一次讀取；列出的條件省略欄位而規格沒有寫；三個測試沒有走到它標記的情境。

## Proposed Solution

逐項修正。開啟視窗或編輯器的按鍵固定順序為：找到選單項目並確認可用，讀 Mail 的視窗，按下。視窗檢查與按鍵是兩次 Accessibility 呼叫，中間開的視窗看不到，寫進「本版接受的限制」。

## Non-Goals

- #804 到 #811 另案處理。
- 不新增刪除功能，不直接寫入 plist 或 Envelope Index。

## Success Criteria

- 每一項修正都有規格條文與測試，測試先在修正前的程式上失敗。
- `swift test` 兩個 bundle 全數通過；實機建立與修改各一次為 `verified: true`。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Sources/MailSQLite/SmartMailboxModel.swift`、`SmartMailboxQuery.swift`、`SmartMailboxReadback.swift`；`Sources/CheAppleMailMCP/SmartMailboxEditorDriver.swift`、`SmartMailboxMessages.swift`
