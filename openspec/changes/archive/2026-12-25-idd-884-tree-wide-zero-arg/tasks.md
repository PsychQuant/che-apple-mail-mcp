## 1. 登錄表與規劃

- [x] 1.1 An unreadable target is left out together with its mail（略過的目標由 planner 扣住它的信；根目標與 config 不能略過）：`snapshot`／`plan --skip-unreadable` 列出 `skipped_targets`、屬於它的信輸出 `withheld`，沒有這個旗標時行為不變；驗證：`python3 plugin/tests/test-archive-registry.py`
- [x] 1.2 The executor refuses a plan whose skipped targets changed（執行前重驗略過的目標）：帶略過目標的 plan 可以執行、不寫 `withheld` 的信，略過集合改變時以 `stale plan` 拒絕且不寫檔；驗證：`python3 plugin/tests/test-archive-distribution.py`

## 2. 指令文件

- [x] 2.1 A run without a filter covers the registered tree（零參數才擴大到整棵樹）：`archive-mail.md` 與 `archive-mail-tree.md` 寫明零參數涵蓋整棵樹、帶 filter 維持原範圍，沒有登錄表而有 `distributed_archives` 時提示建登錄表；驗證：`python3 plugin/tests/test-archive-mail-recipes.py` 的文件守門測試
- [x] 2.2 A target owns the mail its own configuration selects（歸屬看 config 判準，不看搜尋界線）：`archive-mail-tree.md` 第 2 節定義命中的判準；驗證：同上的文件守門測試
- [x] 2.3 One confirmation and one report cover the tree：預覽、確認與報告以整棵樹為單位，逐一列出每個目標與被略過的目標；驗證：同上的文件守門測試
- [x] 2.4 `archive-mail-registry.md`、README、CLAUDE.md、CHANGELOG 與上述行為一致，沒有留下「保留原 filter」的舊說法；驗證：`grep` 舊句子為零筆，並逐段讀過
