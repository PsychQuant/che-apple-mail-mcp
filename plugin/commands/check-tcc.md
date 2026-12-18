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

照原樣執行下面這一段，不改寫、不拆開。這個指令沒有預先核准 Bash，執行前會照常請使用者允許。整段是一支 Perl 程式（`/usr/bin/perl`），在 zsh 裡也一樣；檢查過的路徑原樣拿去執行，不經過 shell。這一段不跳授權視窗、不開設定面板、不啟動 Mail。Mail 關著時的情況沒有實跑驗證過（[#819](https://github.com/PsychQuant/che-apple-mail-mcp/issues/819)）。

- 每次執行前，在 fork 出來的子程序裡、exec 之前，用同樣的規則重新解析一次安裝位置，解析出的路徑與它的 `lstat`（device、inode、大小、精確到小數的修改與變更時間）都要跟檢查時一樣才執行；路徑最後一段不能是 symlink。
- 每個二進位檔都在自己的 process group 裡執行，標準輸入關閉，stdout 與 stderr 各寫進這次執行專用的檔案，寫入時就限制在 64 KB。時限（`--version` 10 秒、`--print-tcc-path` 20 秒，用 monotonic clock 計時）是硬上限：時限之後才結束也算逾時；逾時與二進位檔自己的結束碼分開回報。程式結束或逾時都殺掉整個 process group，不等任何程序；這段程式收到 INT、TERM、HUP 時也會殺掉它（fork 與建立 group 的期間先擋住這三個訊號）。用 `setsid` 脫離 group 的程序不在此限。
- 先讀 `--version`：結束碼要是 0、stderr 要是空的，stdout 最多 32 bytes、恰好一行，是沒有前導零的 `x.y.z`（不接受 pre-release 或 build），而且大於 6.0.0，才印出 `version:` 並執行 `--print-tcc-path`。版本是 6.0.0 以下的已知發布版不認得這個旗標，會改成啟動 stdio 伺服器；其他沒通過的情況是無法確認支援。兩種都回報 `needs-update`，並寫明是哪一種。
- 執行前比對二進位檔的 device、inode、大小與修改時間；`--version` 之後變了（例如 wrapper 剛更新），就不執行 `--print-tcc-path`，回報 `not-run`。
- `--print-tcc-path` 結束碼不是 0，或 stdout 的 `Grants:` 底下少了任何一列授權（狀態與代碼要是允許的組合，例如 `granted [granted]`、`cannot tell [mail-not-running]`），`Compose paths:` 底下少了任何一列路徑，或同一列出現兩次，算 `run-failed`。stderr 另外印在 `stderr:` 底下，不算報告。檔名與輸出裡的控制字元以 `\xNN` 印出。
- Claude Desktop：extensions 資料夾到不了、列不出、無法搜尋，或讀取時出錯，都回報 `search-failed`；某個項目解析不了也回報，但繼續看其他項目。只認名稱以 `.che-apple-mail-mcp` 結尾的項目；`manifest.json` 必須是 1 MB 以內的一般檔案（不會卡在 named pipe 上），`name` 逐字是 `che-apple-mail-mcp`。解析所有 symlink 之後，那個資料夾要直接位在 extensions 資料夾底下（先檢查這一點才讀 manifest），`server/CheAppleMailMCP` 要是那個資料夾裡的一般執行檔；執行的是解析後的路徑。其他檔案一律不執行。
- Claude Code：`~/bin/CheAppleMailMCP` 是 symlink 時不執行，回報出來（wrapper 放在那裡的是一般檔案）。

<!-- check-tcc-recipe:start -->
```bash
/usr/bin/perl - <<'CHECK_TCC'
# No positional parameters below: Claude Code would replace them with the command's arguments (#521).
use strict;
use warnings;
use Cwd qw(realpath);
use Fcntl qw(O_RDONLY O_NONBLOCK);
use File::Temp qw(tempdir);
use JSON::PP ();
use POSIX ();
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

$| = 1;
my $work = tempdir("check-tcc.XXXXXX", TMPDIR => 1, CLEANUP => 1);
my $group;   # the process group of the binary being run
for my $signal (qw(INT TERM HUP)) {
  $SIG{$signal} = sub { kill("KILL", -$group) if $group; exit 130 };
}
my $home = $ENV{HOME};
my $root = "$home/Library/Application Support/Claude/Claude Extensions";

# A path or name as text that cannot start a new line or carry control characters.
sub shown {
  return join("", map { my $o = ord($_); ($o < 32 || $o == 127 || $_ eq "\\") ? sprintf("\\x%02x", $o) : $_ }
    split(//, shift));
}

# Read at most LIMIT bytes of a regular file without blocking; undef when it is not a regular file or too long.
sub read_bounded {
  my ($path, $limit) = @_;
  sysopen(my $fh, $path, O_RDONLY | O_NONBLOCK) or return undef;
  return undef unless -f $fh && (-s $fh) <= $limit;
  my $data = "";
  while (length($data) <= $limit) {
    my $got = sysread($fh, my $chunk, 65536);
    return undef unless defined $got;
    last if $got == 0;
    $data .= $chunk;
  }
  return length($data) <= $limit ? $data : undef;
}

# The identity of the file at PATH itself (not following a final symbolic link): device, inode, size,
# modification and change times with sub-second precision. Empty when it is not a regular file.
sub identity {
  my @s = Time::HiRes::lstat(shift);
  return "" unless @s && -f _;
  return join(":", @s[0, 1, 7, 9, 10]);
}

# Resolve the Claude Desktop entry NAME. Returns (status, binary, extension folder): "ok" with the resolved
# binary inside the resolved folder; "skip" (not our extension); "outside"; "missing"; "error".
sub resolve_desktop {
  my ($name) = @_;
  my $entry = "$root/$name";
  my $root_real = realpath($root);
  my $dir_real = realpath($entry);
  if (!defined $root_real || !defined $dir_real) {
    return ("skip") if !lstat($entry) && $!{ENOENT};
    return ("error");
  }
  return ("skip") unless -d $dir_real;
  my $parent = $dir_real;
  $parent =~ s{/[^/]+\z}{};
  return ("outside") unless $parent eq $root_real;
  my $text = read_bounded("$dir_real/manifest.json", 1048576);
  return ("skip") unless defined $text;
  my $manifest = eval { JSON::PP::decode_json($text) };
  return ("skip") unless ref($manifest) eq "HASH" && defined $manifest->{name} && !ref($manifest->{name})
    && $manifest->{name} eq "che-apple-mail-mcp";
  my $path = "$dir_real/server/CheAppleMailMCP";
  return ("missing") unless lstat($path);
  my $real = realpath($path);
  return ("missing") unless defined $real;
  return ("outside") unless index($real, "$dir_real/") == 0;
  return ("missing") unless identity($real) ne "" && -x $real;
  return ("ok", $real, $dir_real);
}

# Resolve the Claude Code install: the regular file ~/bin/CheAppleMailMCP that is not a symbolic link.
sub resolve_code {
  my $path = "$home/bin/CheAppleMailMCP";
  return ("absent") unless lstat($path);
  return ("symlink") if -l _;
  return ("absent") unless -f _ && -x _;
  my $real = realpath($path);
  return ("missing") unless defined $real && identity($real) ne "";
  return ("ok", $real);
}

# Run COMMAND in its own process group: stdin closed, stdout and stderr in new files of at most 64 KB, a hard
# limit on a monotonic clock, the group killed when the leader exits, at the limit and on INT/TERM/HUP.
# CHECK runs in the child immediately before exec; the child runs only when it returns true.
# Returns (outcome, exit status, stdout file, stderr file); outcome is "exit", "signal", "timeout",
# "changed" or "fork-failed".
my $runs = 0;
sub supervise {
  my ($limit, $check, @command) = @_;
  $runs++;
  my ($out, $err) = ("$work/out.$runs", "$work/err.$runs");
  my $blocked = POSIX::SigSet->new(POSIX::SIGINT(), POSIX::SIGTERM(), POSIX::SIGHUP());
  my $previous = POSIX::SigSet->new();
  POSIX::sigprocmask(POSIX::SIG_BLOCK(), $blocked, $previous);
  # A failure before exec is reported on this pipe; Perl marks it close-on-exec, so a successful exec closes it.
  pipe(my $failure_read, my $failure_write) or do { POSIX::sigprocmask(POSIX::SIG_SETMASK(), $previous); return ("fork-failed", undef, $out, $err) };
  my $pid = fork();
  if (!defined $pid) {
    POSIX::sigprocmask(POSIX::SIG_SETMASK(), $previous);
    return ("fork-failed", undef, $out, $err);
  }
  if ($pid == 0) {
    close($failure_read);
    my $fail = sub { syswrite($failure_write, shift() . " ($!)"); POSIX::_exit(127) };
    $SIG{$_} = "DEFAULT" for qw(INT TERM HUP);
    # The parent sets the group too; whichever runs second may get EPERM, which is fine once the group is ours.
    POSIX::setpgid(0, 0) or getpgrp() == $$ or $fail->("S setpgid");
    POSIX::sigprocmask(POSIX::SIG_SETMASK(), $previous);
    open(STDIN, "<", "/dev/null") or $fail->("S stdin");
    open(STDOUT, ">", $out) or $fail->("S stdout");
    open(STDERR, ">", $err) or $fail->("S stderr");
    $check->() or $fail->("C");
    exec { "/bin/sh" } "sh", "-c", 'ulimit -f 64 && exec "$@"', "sh", @command or $fail->("S exec");
  }
  close($failure_write);
  POSIX::setpgid($pid, $pid);   # both sides set the group, so it exists before signals are let through
  $group = $pid;
  POSIX::sigprocmask(POSIX::SIG_SETMASK(), $previous);
  my $deadline = clock_gettime(CLOCK_MONOTONIC) + $limit;
  my ($outcome, $code);
  while (1) {
    if (clock_gettime(CLOCK_MONOTONIC) >= $deadline) {
      $outcome = "timeout";
      kill("KILL", -$pid);
      kill("KILL", $pid);   # not reaped yet, so the PID is still this child
      last;
    }
    if (waitpid($pid, POSIX::WNOHANG()) == $pid) {
      my $wait = $?;
      my $failure = "";
      sysread($failure_read, $failure, 512);
      if (substr($failure, 0, 1) eq "C") { $outcome = "changed" }
      elsif (substr($failure, 0, 1) eq "S") { $outcome = "setup-failed:" . substr($failure, 1) }
      elsif (clock_gettime(CLOCK_MONOTONIC) >= $deadline) { $outcome = "timeout" }
      elsif ($wait & 127) { ($outcome, $code) = ("signal " . ($wait & 127), undef) }
      else { ($outcome, $code) = ("exit", $wait >> 8) }
      last;
    }
    select(undef, undef, undef, 0.05);
  }
  kill("KILL", -$pid);   # helpers left in the group; the reaped leader itself is not signalled by PID
  waitpid($pid, POSIX::WNOHANG());
  $group = undef;
  return ($outcome, $code, $out, $err);
}

my %allowed = (
  "Full Disk Access" => qr/\A(?:granted \[granted\]|not granted \[denied\]|cannot tell \[(?:no-mail-data|undetermined)\]) — /,
  "Automation (Mail)" => qr/\A(?:granted \[granted\]|not granted \[denied\]|cannot tell \[(?:not-determined|mail-not-running|unknown -?[0-9]+)\]) — /,
  "Accessibility" => qr/\A(?:granted \[granted\]|not granted \[denied\]|cannot tell \[unsupported\]) — /,
);
my $availability = qr/\A(?:available|not available|cannot tell)(?: — |\z)/;
my @grants = ("Full Disk Access", "Automation (Mail)", "Accessibility");
my @paths = ("Direct-write draft", "GUI compose", "open_mailto");

# The validated result lines of a report, or undef when a line is missing, repeated, out of its section,
# or carries a value outside the allowed pairs.
sub validate_report {
  my ($report) = @_;
  my ($section, %value, %count) = ("");
  for my $line (split(/\n/, $report)) {
    if ($line eq "Grants:") { $section = "grants"; next }
    if ($line eq "Compose paths:") { $section = "paths"; next }
    for my $label (@grants, @paths) {
      next unless index($line, "  $label: ") == 0;
      my $rest = substr($line, length("  $label: "));
      $count{$label}++;
      my $is_grant = exists $allowed{$label};
      return undef if ($is_grant ? "grants" : "paths") ne $section;
      return undef unless $rest =~ ($is_grant ? $allowed{$label} : $availability);
      my $shown = $rest;
      $shown =~ s/ — .*\z//;
      $value{$label} = $shown;
    }
  }
  for my $label (@grants, @paths) { return undef unless ($count{$label} || 0) == 1 }
  return [map { "result: $_: $value{$_}" } (@grants, @paths)];
}

sub print_prefixed {
  my ($prefix, $text) = @_;
  print "$prefix" . shown($_) . "\n" for split(/\n/, $text);
}

my ($found, $search_failed) = (0, 0);
sub search_failed { $search_failed = 1; print "status: search-failed — " . shift() . "\n" }

sub check_install {
  my ($label, $binary, $extension, $resolve) = @_;
  $found = 1;
  print "=== $label\n";
  print "extension: " . shown($extension) . "\n" if defined $extension;
  print "binary: " . shown($binary) . "\n";
  my $id = identity($binary);
  # In the child, right before exec: the same resolution must give the same file with the same identity.
  my $still = sub { my (undef, $now) = $resolve->(); defined $now && $now eq $binary && identity($binary) eq $id };
  my ($outcome, $code, $out, $err) = supervise(10, $still, $binary, "--version");
  my ($version, $why) = ("unreadable", "");
  if ($outcome eq "changed") {
    print "status: not-run — the binary changed before its --version run; run this command again\n";
    return;
  }
  if ($outcome eq "timeout") { $why = "--version timed out after 10 s" }
  elsif ($outcome ne "exit") { $why = "--version did not run to an exit status ($outcome)" }
  elsif ($code != 0) { $why = "--version exited $code" }
  else {
    my $stdout = read_bounded($out, 32);
    my $stderr = read_bounded($err, 0);
    if (!defined $stderr) { $why = "--version wrote to standard error" }
    elsif (!defined $stdout) { $why = "--version printed more than 32 bytes" }
    else {
      my $line = $stdout;
      $line =~ s/\n\z//;
      if ($line !~ /\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\z/) {
        $why = "--version did not print a plain x.y.z version on one line";
      } else {
        $version = $line;
        my @n = split(/\./, $line);
        my $newer = $n[0] > 6 || ($n[0] == 6 && ($n[1] > 0 || $n[2] > 0));
        $why = "releases up to 6.0.0 do not know --print-tcc-path and would start the stdio server" unless $newer;
      }
    }
  }
  if ($why ne "") {
    my $prefix = $version eq "unreadable" ? "support for --print-tcc-path could not be confirmed, so " : "";
    print "status: needs-update (version: $version) — $why; $prefix--print-tcc-path not run\n";
    return;
  }
  print "version: $version\n";
  ($outcome, $code, $out, $err) = supervise(20, $still, $binary, "--print-tcc-path");
  if ($outcome eq "changed") {
    print "status: not-run — the binary changed after its --version run; run this command again\n";
    return;
  }
  my $report = read_bounded($out, 65536);
  print_prefixed("  | ", $report) if defined $report;
  my $diagnostics = read_bounded($err, 65536);
  if (defined $diagnostics && $diagnostics ne "") { print "stderr:\n"; print_prefixed("  ! ", $diagnostics) }
  if ($outcome eq "timeout") { print "status: run-failed (timed out after 20 s)\n"; return }
  if ($outcome ne "exit") { print "status: run-failed ($outcome)\n"; return }
  if ($code != 0) { print "status: run-failed (exit $code)\n"; return }
  my $result = validate_report(defined $report ? $report : "");
  if (!defined $result) { print "status: run-failed (the report is incomplete or has an unexpected value)\n"; return }
  print "$_\n" for @$result;
}

if (!stat($root)) {
  search_failed("the Claude Desktop extensions folder cannot be reached") unless $!{ENOENT};
} elsif (!-d _ || !-r _ || !-x _) {
  search_failed("the Claude Desktop extensions folder cannot be listed or searched");
} elsif (!opendir(my $dir, $root)) {
  search_failed("the Claude Desktop extensions folder cannot be listed");
} else {
  my @names;
  while (1) {
    $! = 0;
    my $name = readdir($dir);
    if (!defined $name) {
      search_failed("reading the Claude Desktop extensions folder failed") if $! != 0;
      last;
    }
    push(@names, $name) if $name =~ /\.che-apple-mail-mcp\z/;
  }
  closedir($dir) or search_failed("reading the Claude Desktop extensions folder failed");
  for my $name (sort @names) {
    my ($status, $binary) = resolve_desktop($name);
    next if $status eq "skip";
    if ($status eq "error") { search_failed("the entry " . shown($name) . " cannot be resolved"); next }
    if ($status eq "ok") {
      check_install("Claude Desktop (.mcpb)", $binary, $name, sub { resolve_desktop($name) });
      next;
    }
    $found = 1;
    print "=== Claude Desktop (.mcpb)\nextension: " . shown($name) . "\n";
    print $status eq "outside"
      ? "status: not-run — the extension folder or server/CheAppleMailMCP resolves outside the extension\n"
      : "status: binary-missing — server/CheAppleMailMCP is not an executable file\n";
  }
}

my ($code_status, $code_binary) = resolve_code();
if ($code_status eq "symlink") {
  $found = 1;
  print "=== Claude Code (~/bin)\n";
  print "status: not-run — ~/bin/CheAppleMailMCP is a symbolic link; the plugin's wrapper puts a regular file there\n";
} elsif ($code_status eq "ok") {
  check_install("Claude Code (~/bin)", $code_binary, undef, \&resolve_code);
}
print "status: no-install — neither a Claude Desktop extension nor ~/bin/CheAppleMailMCP was found\n"
  if !$found && !$search_failed;
exit 0;
CHECK_TCC
```
<!-- check-tcc-recipe:end -->

## 2. 整理成一張表

一個安裝一列：安裝、版本、Full Disk Access、Automation (Mail)、Accessibility、Direct-write draft、GUI compose、`open_mailto`。授權與路徑欄只照 `result:` 開頭的六行抄（例如 `result: Automation (Mail): cannot tell [mail-not-running]`）：那是檢查過狀態與代碼組合之後才印出的欄位。前面加了 `  | ` 的是二進位檔的原始輸出、`  ! ` 是它的 stderr，只當參考，不從那裡抄值。

- `needs-update`、`binary-missing`、`not-run` 的安裝，授權與路徑欄留白，狀態欄寫那個狀態與原因。
- `run-failed` 的安裝，三個授權欄與 Direct-write draft、GUI compose 兩欄寫 `cannot tell`，`open_mailto` 寫 `available`（它不需要任何授權），另寫 `run-failed` 的原因。
- `search-failed`：說 Claude Desktop 的 extensions 資料夾讀不到，所以不知道有沒有 Claude Desktop 安裝。
- `no-install`：說兩個都沒找到。Claude Code 的二進位檔在第一次啟動 MCP 時由 wrapper 下載；Claude Desktop 要安裝 `.mcpb`（[releases](https://github.com/PsychQuant/che-apple-mail-mcp/releases/latest)）。

表的下面一定寫出 `available` 的兩個限制，不能省略：路徑欄只依讀到的授權判定；GUI compose 還需要 System Events 的 Automation，這裡沒有讀；Direct-write draft 還需要伺服器環境有 `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`，而且那次呼叫符合直接寫入的條件。伺服器的 `CHE_MAIL_APP_ACCESS` 是 `never` 時，三條路徑都會被拒。

輸出含家目錄路徑時，貼到 issue 或對外的地方之前換成 `~`。

## 3. 每個狀態的下一步

**改系統設定之前，先確認失敗的那個伺服器自己看到什麼**：透過它呼叫 `check_fda`、`check_automation`、`check_accessibility`（從這個 session 呼叫的是 Claude Code 這個 plugin 的伺服器；Claude Desktop 的伺服器要在 Claude Desktop 裡呼叫）。那個工具也回報拒絕時，照它的指引列出的對象去開系統設定；只憑這張表，不建議改任何系統設定項目。

| 狀態或代碼 | 下一步 |
|---|---|
| `needs-update` | Claude Code：更新 plugin，再重新啟動 Claude Code；wrapper 下載的是 plugin 的 `binary_version` 指定的版本，plugin 仍指向 6.0.0 時，更新 plugin 也拿不到這個旗標。Claude Desktop：`.mcpb` 是另外安裝的，到 releases 頁看有沒有比 6.0.0 新的版本，有的話安裝它，再完全退出（⌘Q）重開。原因是「無法確認支援」時，把那一行給使用者看，不推論它是舊版 |
| `run-failed`、`binary-missing` | 把那個安裝的輸出原樣給使用者看，不猜原因 |
| `not-run` | 說明為什麼不執行（symlink 指向 extension 外面、`~/bin` 的是 symlink，或二進位檔在兩次執行之間變了）；最後一種就再跑一次這個指令，其他請使用者自己看那個檔案；不建議改系統設定 |
| `search-failed` | 說明讀不到 extensions 資料夾，不推論 Claude Desktop 沒有安裝 |
| 任何 `[granted]` | 這次執行看到的授權不需要改；寫信仍然失敗時，在失敗的伺服器上跑 `check_*`，並看報告寫明它沒有讀的前提（System Events 的 Automation、直接寫入的 opt-in 與條件） |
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
