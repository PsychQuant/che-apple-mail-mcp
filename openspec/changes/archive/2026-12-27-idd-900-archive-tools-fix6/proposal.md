## Summary

修正對第五輪修正的審查與完整測試找到的三處。

## Motivation

損壞的 index 若有一筆很長的路徑，snapshot 會跑好幾分鐘。`/archive-mail` 多了一項預先放行，超出守門測試規定的範圍。規格的一個情境漏寫了可讀目標的例外。

## Proposed Solution

- 先判斷路徑過長，再解析連結。
- 拿掉 `/archive-mail` 多出的預先放行，與之前相同。
- 規格補上例外。

## Impact

- Affected specs: archive-mail-tree-scope
- Affected code: Sources/ArchiveTree、plugin/commands/archive-mail.md
