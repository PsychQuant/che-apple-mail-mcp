---
description: "檢查兩個安裝（Claude Code、Claude Desktop）的 Full Disk Access、Automation、Accessibility，以及因此可用的寫信路徑"
allowed-tools: Bash(/bin/bash:*), mcp__plugin_che-apple-mail-mcp_mail__check_fda, mcp__plugin_che-apple-mail-mcp_mail__check_automation, mcp__plugin_che-apple-mail-mcp_mail__check_accessibility
---

# 檢查授權與寫信路徑

使用者說「check TCC」「權限狀態」「草稿會走哪條路」「為什麼 create_draft 要開視窗」時用這個指令。它找出這台 Mac 上的兩個安裝，對每一個執行二進位檔的 `--print-tcc-path`，整理成一張表（#817）。

兩個安裝是各自授權的兩個二進位檔：

- **Claude Code**：plugin wrapper 下載的 `~/bin/CheAppleMailMCP`
- **Claude Desktop**：`.mcpb` extension 解壓在 `~/Library/Application Support/Claude/Claude Extensions/` 底下的 `server/CheAppleMailMCP`

## 1. 找出安裝並執行

照原樣執行下面這一段，不改寫、不拆開。它用 `/bin/bash` 跑，在 zsh 裡也一樣。每個二進位檔先讀 `--version`：**不比 6.0.0 新、或讀不到版本的，不執行 `--print-tcc-path`**。舊版不認得這個旗標，會把它當成啟動 stdio 伺服器。每次執行都關閉標準輸入、有時間上限（`--version` 10 秒、`--print-tcc-path` 20 秒）。這一段不跳授權視窗、不開設定面板、不啟動 Mail。

<!-- check-tcc-recipe:start -->
```bash
/bin/bash <<'CHECK_TCC'
run_with_limit() { # seconds, binary, args...: stdin closed, killed after the limit
  /usr/bin/perl -e 'alarm shift; exec @ARGV or exit 127' "$@" </dev/null
}
# No positional parameters below: Claude Code would replace them with the command's arguments (#521).
newer_than_6_0_0() { # true when VERSION is a version strictly newer than 6.0.0
  /usr/bin/awk -v version="$VERSION" 'BEGIN {
    if (version !~ /^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$/) exit 1
    split(version, part, /[-+]/); split(part[1], v, ".")
    if (v[1] != 6) exit !(v[1] > 6)
    if (v[2] != 0) exit !(v[2] > 0)
    exit !(v[3] > 0) }'
}
FOUND=0
check_install() { # LABEL and BINARY are set by the caller
  FOUND=1
  echo "=== $LABEL"
  echo "binary: $BINARY"
  VERSION=$(run_with_limit 10 "$BINARY" --version 2>/dev/null | /usr/bin/head -n 1)
  if ! newer_than_6_0_0; then
    echo "status: needs-update (version: ${VERSION:-unreadable}) — --print-tcc-path not run"
    return
  fi
  run_with_limit 20 "$BINARY" --print-tcc-path 2>&1
  STATUS=$?
  [ "$STATUS" -eq 0 ] || echo "status: run-failed (exit $STATUS)"
}
EXTENSIONS="$HOME/Library/Application Support/Claude/Claude Extensions"
if [ -d "$EXTENSIONS" ]; then
  while IFS= read -r -d '' BINARY; do
    LABEL="Claude Desktop (.mcpb)"; check_install
  done < <(/usr/bin/find "$EXTENSIONS" -mindepth 3 -maxdepth 3 -type f \
             -path '*che-apple-mail-mcp*/server/CheAppleMailMCP' -print0 2>/dev/null)
fi
if [ -f "$HOME/bin/CheAppleMailMCP" ] && [ -x "$HOME/bin/CheAppleMailMCP" ]; then
  BINARY="$HOME/bin/CheAppleMailMCP"; LABEL="Claude Code (~/bin)"; check_install
fi
[ "$FOUND" -eq 1 ] || echo "status: no-install — neither a Claude Desktop extension nor ~/bin/CheAppleMailMCP was found"
CHECK_TCC
```
<!-- check-tcc-recipe:end -->

## 2. 整理成一張表

一個安裝一列：安裝、版本、Full Disk Access、Automation (Mail)、Accessibility、Direct-write draft、GUI compose、`open_mailto`。值照報告原文（`granted`／`not granted`／`cannot tell`，`available`／`not available`／`cannot tell`）。`needs-update`、`run-failed` 的安裝整列寫那個狀態；`no-install` 就說兩個都沒找到，Claude Code 的二進位檔在第一次啟動 MCP 時由 wrapper 下載，Claude Desktop 要安裝 `.mcpb`（[releases](https://github.com/PsychQuant/che-apple-mail-mcp/releases/latest)）。

輸出含家目錄路徑時，貼到 issue 或對外的地方之前換成 `~`。

## 3. 每個狀態的下一步

| 狀態 | 下一步 |
|---|---|
| `needs-update` | Claude Code：重新啟動 Claude Code，wrapper 會下載 plugin.json `binary_version` 指定的版本；Claude Desktop：安裝新版 `.mcpb`，再完全退出（⌘Q）重開 Claude Desktop |
| `run-failed` | 把那個安裝的輸出原樣給使用者看，不猜原因 |
| Full Disk Access `not granted` | 在「系統設定 ▸ 隱私權與安全性 ▸ 完整磁碟取用權限」加入並打開啟動伺服器的 app：Claude Code 是你的終端機，Claude Desktop 是 Claude.app；直接執行二進位檔時是那個二進位檔。`CheAppleMailMCP --setup` 開設定視窗 |
| Full Disk Access `cannot tell` | 報告的說明寫著原因：沒有設定 Mail，或拒絕的 Full Disk Access 讓資料夾看不到；有設定 Mail 的話照上一列 |
| Automation `not granted` | 「系統設定 ▸ 隱私權與安全性 ▸ 自動化」裡，打開那個二進位檔底下的 Mail |
| Automation `cannot tell`，Mail 沒有在執行 | 打開 Mail 再跑一次這個指令 |
| Automation `cannot tell`，還沒有決定 | 透過那個安裝的伺服器呼叫任何會送 Apple Event 的 Mail 工具（例如 `get_mail_app_info`，不是 `open_mailto`），在跳出的視窗按「好」 |
| Accessibility `not granted` | 在「系統設定 ▸ 隱私權與安全性 ▸ 輔助使用」加入並打開啟動伺服器的 app（同 Full Disk Access 那一列）。不打開時，GUI 寫信的呼叫會具名拒絕；可以改用 `open_mailto` |

## 4. 說明這是誰的狀態

在表的下面寫一段，不能省略：

- 這些狀態是 macOS 給**這次執行**的。這個指令從 Claude Code 的 Bash 執行，Full Disk Access 與 Accessibility 由 macOS 對負責這次執行的程序判定（通常是啟動它的 app），所以兩個安裝的這兩欄看到的都是這次執行的環境，不一定是 Claude Desktop 啟動的伺服器看到的。Automation 是每個二進位檔自己的授權。
- 要知道**執行中的伺服器**自己看到什麼，透過那個伺服器呼叫 `check_fda`、`check_automation`、`check_accessibility`。從這個 session 呼叫的是 Claude Code 這個 plugin 的伺服器；Claude Desktop 的伺服器要在 Claude Desktop 裡呼叫。
- 報告看不到伺服器的環境變數：直接寫入草稿還要伺服器環境有 `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`；伺服器的 `CHE_MAIL_APP_ACCESS` 是 `never` 時，三條路徑都會被拒。

只憑這張表，不建議使用者去改系統設定裡跟失敗的伺服器無關的項目。
