## Problem

第一輪審查（#884，PR #885）有 25 列要修。整棵樹的執行擴大了歸屬與略過的範圍，周圍的規則沒有一起收緊：使用者設定排除的信會被收進根目標的 intake；沒有新信時不給報告，壞掉的目標沒有人知道；帶 filter 的執行也換了歸屬規則，少了寫入前的授權；被略過目標已歸檔的信可能再收一份；有幾種讀不到的情形仍讓整棵樹停下，或到執行中途才失敗。

## Root Cause

第一個 change 只寫了「收得到」的情形：誰認領、略過誰。沒有寫沒有人認領、沒有新信、沒有選信條件、帶 filter，以及 index 還解析得了但不合格式時怎麼辦。

## Proposed Solution

- 歸屬、共同預覽與略過只適用整棵樹的執行；帶 filter 的執行回到原本的規則與授權。
- 搜到它的目標都排除、又沒有目標認領的信不寫入，只列在摘要。
- 去重來源以整棵樹為單位：任何可讀目標的資料夾、任何目標的 `distributed_archives` 已有的信都不是候選。
- 讀不到的判定補齊權限、編碼與資料夾；原因改成固定代碼；被略過目標的 index 還列得出的信一律扣住。
- executor 認出「規劃時沒有略過、之後才壞」的過期計畫，不寫進被略過的目標，結果列出略過與扣住的信。
- 整棵樹的執行不論怎麼結束都給報告；使用者所在的目標被略過時先說。`confirmation: skip` 要每個會被寫入的目標都有才算。

## Non-Goals

- 自動修復讀不到的目標。
- 沒有旗標時的 `snapshot`、`plan` 與 `execute`：輸出不變。

## Success Criteria

25 列各有對應的改動；行為改變的列有一個在 `cc529d8` 上失敗、現在通過的測試。沒有旗標時的輸出與 base 相同。

## Impact

- Affected specs: `archive-mail-tree-scope`（修改）；尚未封存的 `archive-target-registry` 加一個例外
- Affected code:
  - Modified: plugin/scripts/archive_registry.py, plugin/scripts/archive_distribution.py, plugin/commands/archive-mail.md, plugin/commands/archive-mail-tree.md, plugin/commands/archive-mail-registry.md, plugin/rules/confirmation-triggers.md, plugin/README.md, plugin/CLAUDE.md, plugin/CHANGELOG.md
  - Tests: plugin/tests/test-archive-registry.py, plugin/tests/test-archive-distribution.py
