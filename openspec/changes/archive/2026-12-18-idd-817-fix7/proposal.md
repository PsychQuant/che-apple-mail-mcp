## Summary

第 7 輪修正：執行中的二進位檔在讀完狀態後再確認自己的檔案沒被換掉；路徑一律以位元組比對、不做替換解碼；訊號改由單一 dispatch queue 處理並與監督程式共用一把鎖；其餘 13 項小修。

## Motivation

verify 報告 https://github.com/PsychQuant/che-apple-mail-mcp/issues/817#issuecomment-7842511612：(1) 程序內回報的那一列比對的是兩個在任何安裝執行前就取的快照，Desktop 執行期間 `~/bin` 被換掉時仍回報舊映像的狀態；(2) 以 Swift 字串比對路徑會把正規等價的拼法當成相同；(3) 非 UTF-8 名稱以替換字元解碼會變成另一個檔案的拼法。另有訊號跨執行緒的交接、期限與結束的先後、掃描上限、懸空的 symlink 根目錄、被關閉的 fd 0 等。

## Proposed Solution

- 程序內回報後以 `stillTheSame` 再確認一次。
- 路徑比較以位元組進行；`realpath` 結果與項目名稱必須是合法 UTF-8。
- 五個訊號在程序層級設為忽略，由 dispatch source 送到一個序列 queue；處理時取得與監督程式共用的鎖，殺掉已公開的 group 後以 130 結束。capture 的建立、spawn 與公開、殺 group 與收回都在鎖內。
- 期限先於結束；掃描以實際讀到的位元組為限；指令的 grep 有 512 MB 與 30 秒上限；capture 描述元在 3 以上；懸空的根目錄 symlink 算搜尋失敗；段落標題只能出現一次；sidecar 去頭尾空白含 VT、FF。
- 測試：記錄每個引數的邊界、跨讀取邊界的標記、失敗時收掉 helper；spec 情境排除兩個新旗標。

## Non-Goals

- 不關閉身分檢查到 `posix_spawn` 之間、以及 exec 到第一次讀取身分之間的空窗。
- 不改 `AccessibilityStatus`（#481）。

## Impact

- Affected specs: permission-check
- Affected code: Sources/CheAppleMailMCP/InstallCheck/*.swift、Sources/CheAppleMailMCP/main.swift、plugin/commands/check-tcc.md、plugin/tests/test-check-tcc-command.py、Tests/CheAppleMailMCPTests/InstallCheckTests.swift
