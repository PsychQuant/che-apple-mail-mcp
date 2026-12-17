## Problem

#763 第一輪 verify（PR #803）回報 15 項 Blocking 與 3 項 In-scope fix。它們集中在四處：

- 讀取 plist 時把讀不懂的項目丟掉或當成預設值，使不標準的智慧型信箱看起來可編輯、可驗證。
- 列信時，信件所在的信箱若沒有被判定為垃圾郵件、垃圾桶或寄件備份，仍被當成一般信箱列出。
- 編輯器驅動沒有綁定自己開的視窗與面板，也把「Mail 沒有回答」當成「沒有」；按下預設按鈕前沒有再檢查時限與目標。
- 工具層把明寫的 null 當成省略、同名判定不計資料夾內的智慧型信箱、兩個寫入可以同時進行、編輯器未確認關閉而內容不同時仍回報結果。

## Root Cause

原規格只描述正常路徑與少數失敗，沒有規定「讀不到」「讀不懂」「同時發生」時要怎麼做，實作就各自選了寬鬆的預設。

## Proposed Solution

在 `smart-mailboxes` 規格補上這些情況的要求，並讓實作一律採取保守的結果：讀不懂的項目照列並標為不可編輯；無法判定的信箱讓整個呼叫失敗；視窗與面板以元件身分綁定；按預設按鈕前重讀目標並檢查時限；寫入一次一個。

## Non-Goals

- 不新增刪除智慧型信箱的功能。
- 不改變列信只走 SQLite 的決定，也不處理 #802（Mail 以標籤判定的寄件備份）。
- 不直接寫入 plist 或 Envelope Index。

## Success Criteria

- 每一項 Blocking 都有規格條文，以及在 `b37d7f3` 上會失敗的測試。
- `swift test` 兩個 bundle 全數通過。
- 實機重跑建立與修改各一次，結果為 `verified: true`。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Sources/MailSQLite/SmartMailboxModel.swift`、`SmartMailboxReadback.swift`、`SmartMailboxQuery.swift`；`Sources/CheAppleMailMCP/SmartMailboxEditor.swift`、`SmartMailboxEditorDriver.swift`、`SmartMailboxEditorPlan.swift`、`SmartMailboxLocalization.swift`、`SmartMailboxMessages.swift`、`MailUINode.swift`、`AppleScript/AccountsScriptParser.swift`、`AppleScript/MailController.swift`、`Server.swift`；`mcpb/manifest.json`
