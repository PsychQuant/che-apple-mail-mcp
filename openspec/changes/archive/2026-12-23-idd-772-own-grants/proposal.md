## Why

macOS 檢查 Full Disk Access 與 Accessibility 時，看的是「負責程序」，而它取決於 session 怎麼啟動。同一台 Mac 上量到三種：伺服器自己、Claude Code、終端機的 host app（#772）。只授權其中一個，換一種方式啟動就又被拒；而且指引固定寫「加你的終端機」，在背景 session 是錯的。

## What Changes

- 伺服器啟動時，若換成自己的授權「多得到至少一項、而且一項都不少」，就以 disclaim 方式原地重新執行自己，之後 macOS 檢查的是這個二進位檔。
- 比較之前，先由一個 disclaim 過的子程序讀出二進位檔自己的三項授權。啟動它的 app 三項都有時不讀。
- `CHE_MAIL_OWN_GRANTS` 可設 `auto`（預設）、`always`、`never`。
- `--setup` 視窗一律顯示二進位檔自己的授權。
- `check_fda`、`check_accessibility` 與其他授權指引改為「授權這個二進位檔」，並印出 macOS 目前檢查的是哪一個程序；`--print-tcc-path` 多一行負責程序。

## Non-Goals

- 不照 che-ical-mcp 的規則「host 授權不齊就換」。那裡只看兩項同類授權；這裡 host 可能有 Full Disk Access、二進位檔只有 Accessibility，換過去會讀不到信。
- 兩邊各有一項時不換，只在 stderr 說明缺哪一項。
- 不改寫信路徑的選擇，也不請求授權：Full Disk Access 沒有請求的 API。

ASSUMPTION: 二進位檔自己的授權無法判定（例如 Mail 沒開）而 host 確定有時，視為會失去，不換。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `permission-check`: 啟動時選擇用誰的授權；報告多一行負責程序。

## Impact

- 新增 `Sources/CheAppleMailMCP/OwnGrants.swift`、`Sources/MailSQLite/ResponsibleProcess.swift`。
- 用到兩個未公開的 libSystem 函式，以 `dlsym` 尋找；沒有就照原本的方式執行。
- 啟動它的 app 授權不齊時，啟動多一次子程序，上限 3 秒。
