---
description: "檢查兩個安裝（Claude Code、Claude Desktop）的 Full Disk Access、Automation、Accessibility，以及因此可用的寫信路徑"
allowed-tools: mcp__plugin_che-apple-mail-mcp_mail__check_fda, mcp__plugin_che-apple-mail-mcp_mail__check_automation, mcp__plugin_che-apple-mail-mcp_mail__check_accessibility
---

# 檢查授權與寫信路徑

使用者說「check TCC」「權限狀態」「草稿會走哪條路」「為什麼 create_draft 要開視窗」時用這個指令。它找出這台 Mac 上的兩個安裝，對每一個執行二進位檔的 `--print-tcc-path`，整理成一張表（#817）。

兩個安裝是各自授權的兩個二進位檔：

- **Claude Code**：plugin wrapper 下載的 `~/bin/CheAppleMailMCP`
- **Claude Desktop**：`.mcpb` extension 解壓在 `~/Library/Application Support/Claude/Claude Extensions/` 底下的 `server/CheAppleMailMCP`

## 1. 找出安裝並執行

照原樣執行下面這一段，不改寫、不拆開。這個指令沒有預先核准 Bash，執行前會照常請使用者允許。它用 `/bin/bash` 跑，在 zsh 裡也一樣。這一段不跳授權視窗、不開設定面板、不啟動 Mail。

- 每個二進位檔都在自己的 process group 裡執行，標準輸入關閉，輸出寫進暫存檔；到時間（`--version` 10 秒、`--print-tcc-path` 20 秒）就殺掉整個 group，不等任何程序關閉輸出。
- 先讀 `--version`：結束碼要是 0，輸出恰好一行，是完整的版本號（可以帶 prerelease 與 build），而且比 6.0.0 新，才執行 `--print-tcc-path`。其他情況一律 `needs-update`：舊版不認得這個旗標，會把它當成啟動 stdio 伺服器。
- Claude Desktop 只認 extensions 資料夾底下、名稱以 `.che-apple-mail-mcp` 結尾、`manifest.json` 的 `name` 是 `che-apple-mail-mcp` 的資料夾；其他檔案一律不執行。

<!-- check-tcc-recipe:start -->
```bash
/bin/bash <<'CHECK_TCC'
# No positional parameters below: Claude Code would replace them with the command's arguments (#521).
WORK=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/check-tcc.XXXXXX") || { echo "status: run-failed (no temporary directory)"; exit 0; }
trap '/bin/rm -rf "$WORK"' EXIT
# Supervisor: LIMIT OUTFILE MERGE_STDERR COMMAND... The command runs in its own process group with stdin
# closed and its output in OUTFILE; at the limit the whole group is killed and the exit status is 124.
SUPERVISOR='
use POSIX ();
my ($limit, $out, $merge, @cmd) = @ARGV;
my $pid = fork();
exit 125 unless defined $pid;
if ($pid == 0) {
  setpgrp(0, 0);
  open(STDIN, "<", "/dev/null");
  open(STDOUT, ">", $out) or POSIX::_exit(126);
  if ($merge) { open(STDERR, ">&", \*STDOUT) } else { open(STDERR, ">", "/dev/null") }
  exec { $cmd[0] } @cmd;
  POSIX::_exit(127);
}
my $deadline = time() + $limit;
while (1) {
  my $done = waitpid($pid, POSIX::WNOHANG());
  if ($done == $pid) { my $s = $?; exit(($s & 127) ? 128 + ($s & 127) : ($s >> 8)) }
  if (time() >= $deadline) { kill("KILL", -$pid); kill("KILL", $pid); waitpid($pid, 0); exit 124 }
  select(undef, undef, undef, 0.1);
}'
run_limited() { /usr/bin/perl -e "$SUPERVISOR" "$@"; }
version_ok() { # reads VERSION_STATUS and the version file; sets VERSION and WHY
  VERSION=unreadable; WHY=""
  if [ "$VERSION_STATUS" -eq 124 ]; then WHY="--version timed out after 10 s"; return 1; fi
  if [ "$VERSION_STATUS" -ne 0 ]; then WHY="--version exited $VERSION_STATUS"; return 1; fi
  LINES=$(/usr/bin/awk 'END { print NR }' "$WORK/version")
  if [ "$LINES" != 1 ]; then WHY="--version printed $LINES lines"; return 1; fi
  V=$(/usr/bin/head -c 200 "$WORK/version")
  if ! V="$V" /usr/bin/awk 'BEGIN { v = ENVIRON["V"]
      exit !(v ~ /^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$/) }'; then
    WHY="--version did not print a version"; return 1
  fi
  VERSION="$V"
  V="$V" /usr/bin/awk 'BEGIN { split(ENVIRON["V"], part, /[-+]/); split(part[1], n, ".")
    if (n[1] != 6) exit !(n[1] > 6)
    if (n[2] != 0) exit !(n[2] > 0)
    exit !(n[3] > 0) }'
}
FOUND=0
check_install() { # LABEL, BINARY and EXT_NAME are set by the caller
  FOUND=1
  echo "=== $LABEL"
  [ -z "$EXT_NAME" ] || echo "extension: $EXT_NAME"
  echo "binary: $BINARY"
  run_limited 10 "$WORK/version" 0 "$BINARY" --version
  VERSION_STATUS=$?
  if ! version_ok; then
    echo "status: needs-update (version: $VERSION)${WHY:+ — $WHY}; --print-tcc-path not run"
    return
  fi
  run_limited 20 "$WORK/report" 1 "$BINARY" --print-tcc-path
  STATUS=$?
  /usr/bin/head -c 65536 "$WORK/report"
  if [ "$STATUS" -eq 124 ]; then echo; echo "status: run-failed (timed out after 20 s)"
  elif [ "$STATUS" -ne 0 ]; then echo; echo "status: run-failed (exit $STATUS)"; fi
}
SEARCH_FAILED=0
EXTENSIONS="$HOME/Library/Application Support/Claude/Claude Extensions"
if [ -e "$EXTENSIONS" ]; then
  if [ ! -d "$EXTENSIONS" ] || [ ! -r "$EXTENSIONS" ] || [ ! -x "$EXTENSIONS" ]; then
    SEARCH_FAILED=1
    echo "status: search-failed — the Claude Desktop extensions folder cannot be listed"
  else
    for DIR in "$EXTENSIONS"/*.che-apple-mail-mcp; do
      [ -d "$DIR" ] || continue
      NAME=$(/usr/bin/plutil -extract name raw -o - "$DIR/manifest.json" 2>/dev/null)
      [ "$NAME" = che-apple-mail-mcp ] || continue
      BINARY="$DIR/server/CheAppleMailMCP"
      LABEL="Claude Desktop (.mcpb)"; EXT_NAME="${DIR##*/}"
      if [ -f "$BINARY" ] && [ -x "$BINARY" ]; then
        check_install
      else
        FOUND=1
        echo "=== $LABEL"
        echo "extension: $EXT_NAME"
        echo "status: binary-missing — server/CheAppleMailMCP is not an executable file"
      fi
    done
  fi
fi
if [ -f "$HOME/bin/CheAppleMailMCP" ] && [ -x "$HOME/bin/CheAppleMailMCP" ]; then
  BINARY="$HOME/bin/CheAppleMailMCP"; LABEL="Claude Code (~/bin)"; EXT_NAME=""; check_install
fi
if [ "$FOUND" -eq 0 ] && [ "$SEARCH_FAILED" -eq 0 ]; then
  echo "status: no-install — neither a Claude Desktop extension nor ~/bin/CheAppleMailMCP was found"
fi
CHECK_TCC
```
<!-- check-tcc-recipe:end -->

## 2. 整理成一張表

一個安裝一列：安裝、版本、Full Disk Access、Automation (Mail)、Accessibility、Direct-write draft、GUI compose、`open_mailto`。授權欄照報告寫狀態與方括號裡的代碼（例如 `cannot tell [mail-not-running]`），路徑欄照報告寫 `available`／`not available`／`cannot tell`。

- `needs-update`、`binary-missing` 的安裝，授權與路徑欄留白，狀態欄寫那個狀態與原因。
- `run-failed` 的安裝，三個授權欄與 Direct-write draft、GUI compose 兩欄寫 `cannot tell`，`open_mailto` 寫 `available`（它不需要任何授權），另寫 `run-failed` 的原因。
- `search-failed`：說 Claude Desktop 的 extensions 資料夾讀不到，所以不知道有沒有 Claude Desktop 安裝。
- `no-install`：說兩個都沒找到。Claude Code 的二進位檔在第一次啟動 MCP 時由 wrapper 下載；Claude Desktop 要安裝 `.mcpb`（[releases](https://github.com/PsychQuant/che-apple-mail-mcp/releases/latest)）。

表的下面一定寫出 `available` 的兩個限制，不能省略：路徑欄只依讀到的授權判定；GUI compose 還需要 System Events 的 Automation，這裡沒有讀；Direct-write draft 還需要伺服器環境有 `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`，而且那次呼叫符合直接寫入的條件。伺服器的 `CHE_MAIL_APP_ACCESS` 是 `never` 時，三條路徑都會被拒。

輸出含家目錄路徑時，貼到 issue 或對外的地方之前換成 `~`。

## 3. 每個狀態的下一步

**改系統設定之前，先確認失敗的那個伺服器自己看到什麼**：透過它呼叫 `check_fda`、`check_automation`、`check_accessibility`（從這個 session 呼叫的是 Claude Code 這個 plugin 的伺服器；Claude Desktop 的伺服器要在 Claude Desktop 裡呼叫）。那個工具也回報拒絕時，照它的指引列出的對象去開系統設定；只憑這張表，不建議改任何系統設定項目。

| 狀態或代碼 | 下一步 |
|---|---|
| `needs-update` | 更新 plugin（plugin 的 `binary_version` 決定 wrapper 下載哪一版），再重新啟動 Claude Code；Claude Desktop 安裝新版 `.mcpb`，再完全退出（⌘Q）重開。最新的 plugin 若仍指向 6.0.0，表示還沒有任何發布的二進位檔有這個旗標 |
| `run-failed`、`binary-missing` | 把那個安裝的輸出原樣給使用者看，不猜原因 |
| `search-failed` | 說明讀不到 extensions 資料夾，不推論 Claude Desktop 沒有安裝 |
| Full Disk Access `[denied]` | 先在失敗的伺服器上跑 `check_fda`；它也是 denied，就照它的指引加入它列出的對象 |
| Full Disk Access `[no-mail-data]` | 這台 Mac 沒有設定 Mail，或拒絕的 Full Disk Access 讓資料夾看不到；有設定 Mail 的話，在失敗的伺服器上跑 `check_fda` 確認 |
| Full Disk Access `[undetermined]` | 開啟時出現預期外的錯誤，不代表被拒；重跑一次，仍然出現就把輸出給使用者，不要改授權 |
| Automation `[denied]` | 先在失敗的伺服器上跑 `check_automation`；它也是 denied，就照它的指引（系統設定 ▸ 隱私權與安全性 ▸ 自動化） |
| Automation `[mail-not-running]` | 打開 Mail 再跑一次這個指令 |
| Automation `[not-determined]` | 透過失敗的伺服器呼叫任何會送 Apple Event 的 Mail 工具（例如 `get_mail_app_info`，不是 `open_mailto`），在跳出的視窗按「好」 |
| Automation `[unknown …]` | 預期外的狀態碼：把輸出給使用者，請他在失敗的伺服器上跑 `check_automation` |
| Accessibility `[denied]` | 先在失敗的伺服器上跑 `check_accessibility`；它也是 denied，就照它的指引。不打開時 GUI 寫信會具名拒絕，可以改用 `open_mailto` |
| Accessibility `[unsupported]` | 不是 macOS 環境，這個伺服器本來就不支援 |

## 4. 說明這是誰的狀態

在表的下面寫一段，不能省略：

- 這些狀態是 macOS 給**這次執行**的。Full Disk Access 與 Accessibility 由 macOS 對負責這次執行的程序判定，通常是啟動它的 app，只有二進位檔是自己的負責程序時才是它自己。這個指令從 Claude Code 的 Bash 執行，所以兩個安裝的這兩欄看到的都是這次執行的環境，不一定是 Claude Desktop 啟動的伺服器看到的。Automation 是每個二進位檔自己的授權。
- 要知道**執行中的伺服器**自己看到什麼，透過那個伺服器呼叫 `check_fda`、`check_automation`、`check_accessibility`。
