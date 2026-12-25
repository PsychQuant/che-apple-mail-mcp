---
description: "檢查兩個安裝（Claude Code、Claude Desktop）的 Full Disk Access、Automation、Accessibility，以及因此可用的寫信路徑"
allowed-tools: mcp__plugin_che-apple-mail-mcp_mail__check_fda, mcp__plugin_che-apple-mail-mcp_mail__check_automation, mcp__plugin_che-apple-mail-mcp_mail__check_accessibility
---

# 檢查授權與寫信路徑

使用者說「check TCC」「權限狀態」「草稿會走哪條路」「為什麼 create_draft 要開視窗」時用這個指令。它請 Claude Code 的二進位檔用 `--check-installs` 找出這台 Mac 上的兩個安裝、檢查每一個，再把結果整理成一張表（#817）。

兩個安裝是兩個不同的二進位檔（表裡的授權是誰的，見第 4 節）：

- **Claude Code**：plugin wrapper 下載的 `~/bin/CheAppleMailMCP`
- **Claude Desktop**：`.mcpb` extension 解壓在 `~/Library/Application Support/Claude/Claude Extensions/` 底下的 `server/CheAppleMailMCP`

找安裝、確認執行的是檢查過的同一個檔案、限制每次執行的時間、收掉留下的子程序，這些都在二進位檔裡做（Swift，有 unit test）。這個指令只負責呼叫它、畫表。

## 1. 執行

照原樣執行下面這一段，不改寫。這個指令沒有預先核准 Bash，執行前會照常請使用者允許。

<!-- check-tcc-call:start -->
```bash
B="$HOME/bin/CheAppleMailMCP"
case "$HOME" in /*) HOME_OK=yes ;; *) HOME_OK=no ;; esac
if [ "$HOME_OK" != yes ]; then
  echo "check-tcc: missing: HOME is not an absolute path, so ~/bin cannot be located; nothing is run"
elif [ -L "$B" ] || { [ -e "$B" ] && [ ! -f "$B" ]; }; then
  echo "check-tcc: not-run: ~/bin/CheAppleMailMCP is a symbolic link or not a regular file, so it is not run; restarting Claude Code alone may leave it in place"
elif [ ! -f "$B" ] || [ ! -x "$B" ]; then
  echo "check-tcc: missing: ~/bin/CheAppleMailMCP is missing or not executable"
elif ! /usr/bin/perl -e 'use POSIX (); $SIG{ALRM} = "DEFAULT"; POSIX::sigprocmask(POSIX::SIG_UNBLOCK(), POSIX::SigSet->new(POSIX::SIGALRM())); alarm 30; open(my $f, "<", $ARGV[0]) or exit 2; binmode $f; my ($n, $tail, $buf) = (0, "", ""); while (1) { my $want = 536870913 - $n; $want = 1048576 if $want > 1048576; my $r = sysread($f, $buf, $want); exit 2 unless defined $r; exit 1 if $r == 0; $n += $r; exit 3 if $n > 536870912; my $w = $tail . $buf; exit 0 if index($w, $ARGV[1]) >= 0; $tail = length($w) > length($ARGV[1]) ? substr($w, 1 - length($ARGV[1])) : $w }' "$B" 'che-apple-mail-mcp/check-installs/1' 2>/dev/null; then
  echo "check-tcc: needs-update: ~/bin/CheAppleMailMCP does not have --check-installs (or could not be read within 30 s and 512 MB), so it is not run"
else
  /usr/bin/perl -e 'use POSIX (); $SIG{ALRM} = "DEFAULT"; POSIX::sigprocmask(POSIX::SIG_UNBLOCK(), POSIX::SigSet->new(POSIX::SIGALRM())); alarm 120; exec { $ARGV[0] } @ARGV or exit 127' "$B" --version --check-installs </dev/null
fi
```
<!-- check-tcc-call:end -->

這一段先在二進位檔裡找 `--check-installs` 的標記字串（有這個旗標的版本都編進了它；用 perl 從開啟的檔案讀，最多讀 512 MB、30 秒，讀不了也算沒有），找到才執行：舊版不認得 `--check-installs`，有些連 `--version` 都不認得而直接啟動伺服器，從 2.1.0 到 6.0.0 的版本啟動時還會請 Mail 收信。wrapper 記的版本檔不能當證據：二進位檔與版本檔是分開換的，可能對不上。執行時兩個旗標一起給，`--check-installs` 優先，印出一個 JSON 物件；標準輸入關閉，外層時間上限 120 秒（時間到時二進位檔會先殺掉它正在執行的安裝，再結束；它正在用 `posix_spawn` 啟動安裝而這個呼叫卡住時，要等呼叫返回才會結束，所以可能超過 120 秒）。兩個時間上限都先把 `SIGALRM` 還原成預設並解除封鎖：呼叫端留下的「忽略」或「封鎖」會跟著 exec 傳下來，讓時間上限失效（#829）。它不跳授權視窗、不開設定面板、不啟動 Mail；Mail 關著時的情況還沒有實跑驗證過（[#819](https://github.com/PsychQuant/che-apple-mail-mcp/issues/819)）。

這一段對 `~/bin/CheAppleMailMCP` 的檢查只看最後一段路徑：`~/bin` 本身若是 symlink 不會被擋下，檢查與執行之間檔案被換掉也擋不住。二進位檔對另一個安裝做的是同一類檢查再加一步：執行前重新解析路徑、比對檔案身分並確認標記，縮小但沒有消除這段空窗；它同樣接受 symlink 的 `~/bin` 資料夾（解析後的檔案本身不能是 symlink）。

## 2. 讀結果、畫表

輸出只有下面三種：

- **`check-tcc:` 開頭的一行**：沒有執行二進位檔。`missing` 照第 3 節的 `binary-missing`、`not-run` 照 `not-run`、`needs-update` 照 `needs-update` 處理，並把那一行原樣告訴使用者。
- **JSON**：只有帶齊 `capability`、`installs`（陣列）與 `search_failures`（陣列）的物件，才照下面的規則畫表；缺任何一個，照下一點處理。
- **其他任何輸出**（沒有輸出、只有一行版本號、結束碼不是 0）：說檢查沒有完成，把輸出原樣給使用者看，不推論原因，不執行別的東西。

JSON 的 `installs` 一個元素一列，只用 JSON 的欄位，不從別的地方抄值。從檔案系統來的字串（`binary`、`extension_name`、`reason`、`place`）可能含換行、表格符號、Markdown 或 HTML：照原始 JSON 裡的寫法，連同前後的雙引號（保留 `\n` 這類跳脫），放進行內程式碼格式顯示；雙引號讓字串不會以反引號開頭或結尾，字串本身含反引號時改用比它更長的反引號包住；表格裡的 `|` 寫成 `\|`；不讓任何一格跨行，也不讓其中的 Markdown 或 HTML（例如 `<br>`）生效。

| 欄 | 取自 |
|---|---|
| 安裝 | `install`（`claude-code` 或 `claude-desktop`），加上 `extension_name` |
| 版本 | `version`（沒有就留白） |
| 狀態 | `status`，不是 `checked` 時附上 `reason` |
| Full Disk Access、Automation (Mail)、Accessibility | `grants` 裡同名項目的 `state` 與 `[code]`，例如 `cannot tell [mail-not-running]` |
| Direct-write draft、GUI compose、`open_mailto` | `paths` 裡同名項目的 `availability` |

授權與路徑欄依 `status` 填，只有這六種（封閉列舉）：

| `status` | 授權欄 | 路徑欄 |
|---|---|---|
| `checked` | 照 `grants` | 照 `paths` |
| `needs-update` | 留白 | 留白 |
| `not-run` | 留白 | 留白 |
| `binary-missing` | 留白 | 留白 |
| `changed` | 留白 | 留白 |
| `run-failed` | 三欄都寫 `cannot tell` | Direct-write draft、GUI compose 寫 `cannot tell`，`open_mailto` 寫 `available`（它不需要任何授權） |

- `ran_in_process: true` 的那一列是執行這次檢查的二進位檔自己，它的狀態是在同一個程序裡讀的。
- `search_failures` 每一項照 `place` 與 `reason` 列在表下；有它時，不能說那個地方沒有安裝，其他列照常顯示。
- 沒有 `install` 是 `claude-desktop` 的列：`search_failures` 是空的，就說 Claude Desktop 的 extension 沒找到，要用的話安裝 `.mcpb`（[releases](https://github.com/PsychQuant/che-apple-mail-mcp/releases/latest)）；`search_failures` 不是空的，就說沒辦法確認，原因見表下。

表的下面一定寫出 `available` 的兩個限制，不能省略：路徑欄只依讀到的授權判定；GUI compose 還需要 System Events 的 Automation，這裡沒有讀；Direct-write draft 還需要伺服器環境有 `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`，而且那次呼叫符合直接寫入的條件。伺服器的 `CHE_MAIL_APP_ACCESS` 是 `never` 時，三條路徑都會被拒。

輸出含家目錄路徑時，貼到 issue 或對外的地方之前換成 `~`。

## 3. 每個狀態的下一步

**改系統設定之前，先確認失敗的那個伺服器自己看到什麼**：透過它呼叫 `check_fda`、`check_automation`、`check_accessibility`（從這個 session 呼叫的是 Claude Code 這個 plugin 的伺服器；Claude Desktop 的伺服器要在 Claude Desktop 裡呼叫）。那個工具也回報拒絕時，照它的指引列出的對象去開系統設定；只憑這張表，不建議改任何系統設定項目。

| 狀態或代碼 | 下一步 |
|---|---|
| `needs-update` | Claude Code：更新 plugin，再重新啟動 Claude Code；wrapper 下載的是 plugin 的 `binary_version` 指定的版本，plugin 仍指向 6.0.0 時，更新 plugin 也拿不到這個旗標。Claude Desktop：`.mcpb` 是另外安裝的，到 releases 頁看有沒有比 6.0.0 新的版本，有的話安裝它，再完全退出（⌘Q）重開 |
| `run-failed` | 把那個安裝的 `reason` 原樣給使用者看，不猜原因 |
| `binary-missing`（含 `check-tcc: missing`） | 把 `reason` 給使用者看，再依安裝給復原步驟：Claude Code 重新啟動 Claude Code，讓 plugin 的 wrapper 重新下載 `~/bin/CheAppleMailMCP`（`HOME` 不是絕對路徑時先修正它）；Claude Desktop 重新安裝 `.mcpb` 再完全退出（⌘Q）重開。完成後再跑一次這個指令 |
| `changed` | 找到之後到執行之前，那個檔案變了（例如 wrapper 剛更新）；再跑一次這個指令 |
| `not-run`（含 `check-tcc: not-run`） | `check-tcc: not-run`：`~/bin/CheAppleMailMCP` 是 symlink、資料夾或其他不是一般檔案的東西。只重新啟動不一定會換掉它：wrapper 看到那裡有可以執行的東西時可能會留著它。請使用者看它是什麼、是不是自己放的；確定不要了，由使用者自己把它移到別的地方，再重新啟動 Claude Code 讓 wrapper 下載，然後再跑一次這個指令。JSON 裡的 `not-run`：照 `reason` 說明為什麼不執行，只有這三種：(1) 檔案或 extension 解析 symlink 後落在 extension 或 extensions 資料夾外面、`~/bin` 的是 symlink：請使用者自己看那個檔案；(2) 讀不了二進位檔、沒辦法確認它有沒有 `--check-installs`：把 `reason` 給使用者看，請他確認那個檔案；(3) 其他：把 `reason` 原樣給使用者看。三種都不建議改系統設定 |
| `search_failures` 的一項 | 照 `place` 與 `reason` 說明哪裡讀不到，不推論那裡沒有安裝 |
| 任何 `[granted]` | 這次執行看到的授權不需要改；寫信仍然失敗時，在失敗的伺服器上跑 `check_*`，並看報告寫明它沒有讀的前提（System Events 的 Automation、直接寫入的 opt-in 與條件） |
| Full Disk Access `[denied]` | 先在失敗的伺服器上跑 `check_fda`；它也是 denied，就照它的指引加入它列出的對象 |
| Full Disk Access `[no-mail-data]` | 這台 Mac 沒有設定 Mail，或拒絕的 Full Disk Access 讓資料夾看不到；有設定 Mail 的話，在失敗的伺服器上跑 `check_fda` 確認 |
| Full Disk Access `[undetermined]` | 開啟時出現預期外的錯誤，不代表被拒；重跑一次，仍然出現就把輸出給使用者，不要改授權 |
| Automation `[denied]` | 先在失敗的伺服器上跑 `check_automation`；它也是 denied，就照它的指引（系統設定 ▸ 隱私權與安全性 ▸ 自動化） |
| Automation `[mail-not-running]` | 打開 Mail 再跑一次這個指令 |
| Automation `[not-determined]` | 先在失敗的伺服器上跑 `check_automation`；它也還沒有決定時，透過那個伺服器呼叫一個只讀的 Mail 工具（例如 `get_mail_app_info`，不是 `open_mailto`），跳出授權視窗就按「好」 |
| Automation `[unknown …]` | 預期外的狀態碼：把輸出給使用者，請他在失敗的伺服器上跑 `check_automation` |
| Accessibility `[denied]` | 先在失敗的伺服器上跑 `check_accessibility`；它也是 denied，就照它的指引。不打開時 GUI 寫信會具名拒絕，可以改用 `open_mailto` |
| Accessibility `[unsupported]` | 不是 macOS 環境，這個伺服器本來就不支援 |

## 4. 說明這是誰的狀態

在表的下面寫一段，不能省略：

- 6.1.0 之後的版本：這些狀態是**每個安裝自己的授權**（檢查時各自當自己的負責程序）。執行中的伺服器不一定用的是這一份：啟動它的 app 有、而它自己沒有的授權，換過去會少掉時，它會留用那個 app 的授權。6.1.0（含）以前的版本：狀態是 macOS 給這次執行的，三項都對負責這次執行的程序判定，通常是啟動它的 app。
- 要知道**執行中的伺服器**自己看到什麼，透過那個伺服器呼叫 `check_fda`、`check_automation`、`check_accessibility`。
