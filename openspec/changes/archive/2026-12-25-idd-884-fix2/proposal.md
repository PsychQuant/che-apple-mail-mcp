## Problem

第二輪審查（#884，PR #885）有 18 列要修。讀不到的判定在 `match`、`list` 與不帶旗標的路徑上不一致：同一棵樹，有的指令停下，有的照常回答，有的做到一半才失敗。歸屬與授權的文字在邊界上有兩種讀法：使用者指定的目的地不算數、refinement 用在哪些信上沒有寫、兩封信會不經詢問寫進別的目標。文件測試只比對片語，規則改成相反的意思仍然通過。

## Root Cause

`Path.exists` 與 `Path.is_dir` 遇到沒有權限的資料夾，Python 3.13 以前會丟出錯誤，3.14 起回答 False，所以每個呼叫點各有各的結果。規則寫在文字裡，但只寫了結果，沒有寫條件。

## Proposed Solution

- 看路徑只用一個 helper，答案有三種：在、不在、無法判斷。`match`、`list`、`resume` 與路徑檢查都用它；無法判斷時指出是哪個目標，不當成「不是」。
- 不帶旗標時，登錄的資料夾不能列出就在寫入前失敗。
- 能由程式擋下的改由程式擋：帶旗標的 `plan` 拒絕沒有目標的候選；executor 用最近的登錄資料夾判斷路徑屬於誰。
- 其餘規則把條件寫完整：先選信再跑一次 refinement、使用者指定的目的地取代其他認領、帶 filter 時寫進別的目標一律先問、`--no-confirm` 只有從 `/archive-mail` 轉入才算。
- 文件測試改為比對整句與每一個提到同一個詞的句子；指令檔附的程式直接執行。

## Non-Goals

- 自動修復讀不到的目標，或在 `threads.json` 損壞時略過該目標。
- 不帶旗標時健康的樹：結果與 base 相同，只有 `match` 多一個 `config_file`。

## Success Criteria

18 列各有對應的改動；程式能檢查的列有一個在 `e4f449ce` 上失敗、現在通過的測試；三個 Python 版本（3.9、3.13、3.14）結果相同。

## Impact

- Affected specs: `archive-mail-tree-scope`（修改）；尚未封存的 `archive-target-registry` 加一個例外
- Affected code:
  - Modified: plugin/scripts/archive_registry.py, plugin/scripts/archive_distribution.py, plugin/commands/archive-mail.md, plugin/commands/archive-mail-tree.md, plugin/commands/archive-mail-registry.md, plugin/rules/confirmation-triggers.md, plugin/README.md, plugin/CLAUDE.md, plugin/CHANGELOG.md
  - Tests: plugin/tests/test-archive-registry.py, plugin/tests/test-archive-distribution.py
