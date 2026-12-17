## Problem

#763 第三輪 verify（PR #803）回報 23 項 Blocking、4 項 In-scope fix，其中一項是第二輪修正引入的回歸：列信的交易開在 server 共用的 SQLite 連線上。

三輪審查沒有收斂：規格寫的是「凡是讀不到、判定不了的都要拒絕」，沒有終點。

## Root Cause

- 回歸：`EnvelopeIndexReader` 的連線由並行的請求共用，在上面開交易會讓第二個列信失敗，也會把其他讀取捲進同一個快照。
- 同類缺口：排除信箱的 ROWID 沒有都帶 URL；型別錯誤的 wrapper 仍被拆開；按選單前沒有再確認視窗；側邊欄列、選單標題、popup 的讀取仍有「讀不到當成沒有」或讀兩次的地方。
- 規格沒有寫的行為：`limit` 的下限、相對日期的範圍、讀回的 5 秒從何時起算。
- 規格沒有界定哪些限制是接受的。

## Proposed Solution

修正上述缺口，並在規格新增一條封閉列舉的「本版接受的限制」，讓審查的判準是「列舉的有沒有做到」。

## Non-Goals

- #804、#805、#806 另案處理。
- 不新增刪除功能，不直接寫入 plist 或 Envelope Index。

## Success Criteria

- 每一項修正都有規格條文與先失敗的測試。
- `swift test` 兩個 bundle 全數通過；實機建立、修改、列信各一次成功。

## Impact

- Affected specs: `smart-mailboxes`
- Affected code: `Sources/MailSQLite/EnvelopeIndexReader.swift`、`SmartMailboxModel.swift`、`SmartMailboxStore.swift`、`SmartMailboxQuery.swift`；`Sources/CheAppleMailMCP/SmartMailboxEditorDriver.swift`、`SmartMailboxLocalization.swift`、`SmartMailboxMessages.swift`、`AppleScript/AccountsScriptParser.swift`
