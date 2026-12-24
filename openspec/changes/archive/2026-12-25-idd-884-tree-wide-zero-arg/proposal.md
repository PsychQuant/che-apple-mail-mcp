## Why

在一個歸檔目標跑零參數 `/archive-mail`，只收那個目標的信。同一段期間屬於上層 intake 或其他目標的信，要使用者記得到每個資料夾各跑一次；漏跑時沒有任何提示（#884）。樹狀流程（#363）大部分已經有這個能力，擋住它的是三條文件規則，加上「任一目標的 index 壞掉就整棵樹停止」。

## What Changes

- **BREAKING**：在已登錄目標跑零參數 `/archive-mail`，範圍是整棵登錄樹，每個目標用自己的 config 搜尋；不另外詢問是否擴大範圍。帶 filter 參數的執行維持原本範圍。
- 目標 T 的歸屬證據改成「T 自己的 config 選中這封信，而且通過 T 的 refinement」。日期界線只決定搜尋範圍，不是歸屬判準。
- `archive_registry.py snapshot`／`plan` 新增 `--skip-unreadable`：index 或資料夾讀不到的非根目標被略過並具名列出，屬於它的信標成 `withheld`，不寫進任何目標。根目標讀不到、或任何目標的 config 檔不在時，照舊停止。
- `archive_distribution.py execute` 接受帶有略過目標的 plan，並在執行前確認略過的目標沒有改變。
- 整棵樹只有一次預覽與確認，門檻與單一目標相同；報告逐一列出每個目標的封數與被略過的目標。

## Capabilities

### New Capabilities

- `archive-mail-tree-scope`：零參數執行涵蓋整棵登錄樹、信件歸屬的判準、讀不到的目標怎麼處理、確認與報告的單位。

### Modified Capabilities

(none)

## Impact

- Affected specs: `archive-mail-tree-scope`（新增）
- Affected code:
  - Modified: plugin/scripts/archive_registry.py, plugin/scripts/archive_distribution.py, plugin/commands/archive-mail.md, plugin/commands/archive-mail-tree.md, plugin/commands/archive-mail-registry.md, plugin/README.md, plugin/CLAUDE.md, plugin/CHANGELOG.md
  - Tests: plugin/tests/test-archive-registry.py, plugin/tests/test-archive-distribution.py, plugin/tests/test-archive-mail-recipes.py
