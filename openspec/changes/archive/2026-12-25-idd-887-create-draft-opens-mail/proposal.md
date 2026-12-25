## Why

建草稿的兩條做法（直接寫進本機資料庫、操作 Mail 的撰寫視窗）都要 Mail 在執行。Mail 沒開時，`create_draft` 現在只回「先打開 Mail 再試」（2026-12-25 實測，#729）。維護者決定：Mail 沒開就直接把它打開（#887）。

## What Changes

- `create_draft`（`transport: "mail"`）需要 Mail 而 Mail 沒開時，在背景打開它、不切到前景，最多等 20 秒，然後照常進行。
- 不需要 Mail 就能判斷的條件先檢查；在那裡就被拒絕的呼叫不會打開 Mail。
- Mail 沒有在時限內可用時呼叫失敗，不寫入，也不改走別的做法。
- 結果與之後的錯誤都寫明 Mail 是這次打開的。

## Non-Goals

- 其他工具不自動打開 Mail，照舊拒絕：查詢不應該讓 Mail 跳出來（維護者 2026-12-25 決定）。`open_mailto` 照舊由系統開啟撰寫視窗。
- `check_automation`、`--setup` 與授權報告不打開 Mail。
- `CHE_MAIL_APP_ACCESS=never` 的行為不變。
- 建完草稿後不關閉 Mail。

ASSUMPTION: 時限 20 秒是選定的值，不是量出來的下限。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `message-composition`: 新增「Mail 沒開時 `create_draft` 打開它」。

## Impact

- 新增 `Sources/CheAppleMailMCP/MailLauncher.swift`；`MailController`、`DirectDraftPath`、`Server` 各加一步。
- 直接寫入的交易、上傳請求與還原不變（`.claude/rules/direct-write-transaction-safety.md` 八項）。
