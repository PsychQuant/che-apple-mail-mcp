## Why

`create_draft` 的直接寫入（`CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`）目前只收純位址的 To：帶顯示名或 Cc 的呼叫一律退回 GUI 路徑。維護者要直接寫入能寫出完整的草稿（#473 的 Decision，2026-12-18），第一步是 To／Cc 的顯示名與 Cc 收件人（#476）。

## What Changes

- 適用條件仍是 10 項的封閉清單，三項改寫：(3) 只剩 `bcc` 非空；(5) 改為 To 或 Cc 的顯示名含控制字元；(6) 涵蓋 To 與 Cc：去掉顯示名之後不是純 addr-spec、超過 254 octets，或顯示名有引號外的 ASCII 逗號（GUI 路徑本來就拒絕這種寫法，#411）。
- `DraftStoreWriter` 依 Mail 自己的存法寫收件人：`addresses.comment` 放解碼後的顯示名（沒有名字是空字串），`recipients.type` To 是 0、Cc 是 1，`position` 從 To 起算、接著 Cc 往下編號。
- 信件的 `To:` 與 `Cc:` 標頭照同樣的順序寫出這些收件人；非 ASCII 名字寫成 RFC 2047 encoded words；沒有任何一行超過 998 octets。只有純位址 To、沒有 Cc 的呼叫，標頭與現在逐字相同。
- `create_draft` 的工具說明註明：直接寫入 Cc 與顯示名還沒有對真的 Mail store 跑過，等 #480。
- 規格裡兩條只適用 GUI 路徑的需求（顯示名以 AX 欄位填入、存檔後的收件人回讀）寫明只適用 GUI 路徑；拒絕原因第 6 項寫明草稿的顯示名也可以由直接寫入寫出。

## Non-Goals

- Bcc：Mail 的 `recipients` 表裡沒有任何 Bcc 列（2026-12-18 唯讀觀察），不知道 Mail 把它存在哪裡，含 Bcc 的呼叫照舊走 GUI 路徑（#473 已定案）。
- 不動交易保證：`attemptSteps` 從 `timer.mark("inserted")` 起的段落與 `ensureRead` 不改，仍只有一個 `DraftStoreWriter(` 與一個 `writer.insert(`。
- `rollback()` 不刪 `addresses` 列（#628 處理）。帶名字的收件人會多出 `(address, comment)` 列，與現在純位址的列同一類。
- Live 驗證（#476 驗收第 2 項）延到 #480；這次不建立、不寄出任何真的郵件。

## Assumptions

以下是無人值守時自己做的判斷，之後可以推翻：

- Mail 存草稿收件人的方式，以 2026-12-18 對維護者 Envelope Index 的唯讀觀察為準（只讀 schema 與彙總數字）：`addresses` 的唯一鍵是 `(address NOCASE, comment BINARY)`；`comment` 是解碼後的名字；`position` 在 To 與 Cc 之間連續編號。這些在收到的信與草稿上都一樣。
- 顯示名含控制字元、或有引號外逗號的呼叫，退回 GUI 路徑，不在直接寫入裡自行正規化：GUI 路徑有自己的驗證，結果與現在一致。
- `Cc:` 標頭放在 `To:` 之後。標頭順序不影響解析；Mail 自己存的草稿裡 `Cc:` 的位置沒有觀察過。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `compose-timing`: Requirement: Direct-write path marks（timing code `ccOrBcc` → `bcc`、`displayName` → `displayNameControlCharacter`）。
- `message-composition`: Requirement: Direct-write draft path（適用條件、收件人怎麼寫、工具說明的但書）；Requirement: Ineligible composing calls fail without side effects（第 6 項措辭）；Requirement: Draft display-name recipients are filled through AX-addressed fields 與 Requirement: Draft recipient receipt verifies addresses after save（限定 GUI 路徑）。

## Impact

- Affected specs: `message-composition`, `compose-timing`
- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`（`timer.mark("inserted")` 之前）, `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/CheAppleMailMCP/Server.swift`（`create_draft` 說明）, `.claude/rules/compose-wrapper-free.md`, `plugin/rules/compose-wrapper-free.md`, `CHANGELOG.md`
- Tests: `Tests/CheAppleMailMCPTests/DirectDraftMessageTests.swift`, `Tests/CheAppleMailMCPTests/DirectDraftPathTests.swift`, `Tests/MailSQLiteTests/DraftStoreWriterTests.swift`（或新檔）, 工具說明的測試
