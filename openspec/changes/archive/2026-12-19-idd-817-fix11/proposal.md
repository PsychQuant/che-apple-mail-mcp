## Summary

這個 run 的第 2 輪修正：相對的 `HOME` 不執行任何東西；`homeFolder()` 以位元組判斷；capture 以 `openat` 的結果決定要刪的檔；寫明 `posix_spawn` 本身中斷不了；測試與下一步補強。

## Motivation

verify 報告 https://github.com/PsychQuant/che-apple-mail-mcp/issues/817#issuecomment-7846476111（0 Blocking、9 In-scope fix）。

## Proposed Solution

- 指令：`HOME` 不以 `/` 開頭時印 `check-tcc: missing:` 並不執行；Swift 以第一個位元組判斷。
- spec 與註解：訊號等 `posix_spawn` 回來；capture 建立中被中斷可能留下空檔。
- capture：以 `openat` 的回傳判斷是否建立；`run(captureBase:)` 給測試用。
- 測試：extension 項目解析到資料夾外；非 UTF-8 測試比對位元組；指令替身印完整 JSON；相對 `HOME`。
- `binary-missing` 依安裝給復原步驟。

## Non-Goals

- 不讓訊號中斷 `posix_spawn` 本身。
- 不改 `AccessibilityStatus`（#481）。

## Impact

- Affected specs: permission-check
- Affected code: Sources/CheAppleMailMCP/InstallCheck/InstallSupervisor.swift、InstallCheck.swift、plugin/commands/check-tcc.md、plugin/tests/test-check-tcc-command.py、Tests/CheAppleMailMCPTests/InstallCheckTests.swift
