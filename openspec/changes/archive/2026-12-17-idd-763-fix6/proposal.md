## Problem

#763 第六輪 verify（PR #803）回報 2 項 Blocking、13 項 In-scope fix。維護者決定修完這 15 項後合併，不再跑下一輪。

## Root Cause

- Blocking 1：編輯器內容在重讀 store 之前驗證，讀 store 期間面板裡的變動不會再被讀到。
- Blocking 2：角色解析以帳號 id 取候選，沒有排除同 id 的本機（`local`）信箱。
- 上一輪引入的兩項：規格寫「列出的條件可原樣傳回」，但寫入工具拒絕列出時附帶的 `editable`；事先開的專用連線檢查完就關掉，讀信時另開一條。
- 其餘：選取列在另一份側邊欄讀取上記錄；popup 重按前沒有重讀現值；選單擁有者在按下前就記錄；結束一次嘗試的那次讀取只接受舊值；編輯器關閉時的讀回被報成不相符；帳號清單最後一筆空白紀錄被當成結尾；兩個測試沒有走到它標記的情境。

## Proposed Solution

逐項修正，規格同步寫明：確認前在 store 檢查之後再讀回一次編輯器內容；本機信箱不參與帳號的角色解析；專用連線先開、讀信用同一條；寫入工具接受 `editable: true`。

## Non-Goals

- #804 到 #811 另案處理。
- 不新增刪除功能，不直接寫入 plist 或 Envelope Index。

## Success Criteria

- 每一項修正都有規格條文；有測試的項目，測試先在修正前的程式上失敗。
- `swift test` 兩個 bundle 全數通過；實機建立與修改各一次為 `verified: true`。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Sources/MailSQLite/SmartMailboxQuery.swift`；`Sources/CheAppleMailMCP/SmartMailboxEditorDriver.swift`、`SmartMailboxMessages.swift`、`SmartMailboxEditor.swift`、`AppleScript/AccountsScriptParser.swift`
