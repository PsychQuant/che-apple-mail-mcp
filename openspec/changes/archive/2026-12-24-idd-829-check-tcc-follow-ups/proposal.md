## Summary

`/check-tcc` 指令本身的後續修正：兩個時間上限不受呼叫端留下的 `SIGALRM` 狀態影響；`~/bin/CheAppleMailMCP` 是 symlink 或不是一般檔案時報 `not-run`，不報 `missing`。

## Motivation

#817 最後一輪 verify 的 In-scope fix（#829 第 1、2、4、5、7、11 列）。

- 被忽略或封鎖的 `SIGALRM` 會跟著 `exec` 傳下來。量到的結果：在這兩種狀態下 perl 的 `alarm` 都不會結束程序。
- wrapper 只在 `~/bin/CheAppleMailMCP` 不能執行、或版本對不上時才下載。指到執行檔的 symlink 與資料夾都算「可以執行」，所以「重新啟動」不一定會換掉它。

## Proposed Solution

- 兩個 perl 程式在 `alarm` 之前把 `SIGALRM` 還原成預設並解除封鎖。
- 新增一行 `check-tcc: not-run:`；下一步寫明只重新啟動不一定有用，由使用者自己移走那個檔案。
- 指令寫明 120 秒可能被卡住的 `posix_spawn` 超過；開頭不再說兩個安裝「各自授權」。
- 測試：相對 `HOME` 的替身放在拿掉檢查後真的會被執行的位置；兩個時間上限各在三種 `SIGALRM` 狀態下實際跑過。

## Non-Goals

- 不改 Swift：#829 第 3、6、8、9、10 列留在 issue。
- 不改 wrapper 保留或替換檔案的規則。

## Impact

- Affected specs: permission-check
- Affected code: plugin/commands/check-tcc.md、plugin/tests/test-check-tcc-command.py
