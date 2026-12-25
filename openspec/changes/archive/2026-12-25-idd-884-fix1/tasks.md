## 1. 登錄表與規劃

- [x] 1.1 An unreadable target is left out together with its mail：補齊讀不到的判定（權限、編碼、過深、資料夾）、config 讀不到即停止、固定原因代碼、被略過目標的 index 還列得出的信由 planner 扣住；沒有旗標時輸出與 base 相同；驗證：`python3 plugin/tests/test-archive-registry.py`
- [x] 1.2 The executor refuses a plan whose skipped targets changed：規劃後才壞的目標也算過期計畫、不寫進被略過的目標、結果列出略過與扣住的信；驗證：`python3 plugin/tests/test-archive-distribution.py`

## 2. 指令文件

- [x] 2.1 A run without a filter covers the registered tree：起點與其他目標可以沒有選信條件；`registry_absent` 的提示只給零參數執行；驗證：`python3 plugin/tests/test-archive-registry.py` 的文件守門測試
- [x] 2.2 A target owns the mail its own configuration selects：歸屬規則只用於整棵樹的執行，沒有人認領的信不寫入；驗證：同上，排除的情形另以隨附的 refinement recipe 實跑
- [x] 2.3 A run with a filter keeps its own routing and authorisation：帶 filter 的執行回到 base 的規則；驗證：同上的文件守門測試
- [x] 2.4 Mail that the tree already holds is not a candidate：去重來源以整棵樹為單位；驗證：同上的文件守門測試
- [x] 2.5 One confirmation and one report cover the tree：每個出口都有報告、起點被略過先說、`confirmation: skip` 的範圍；驗證：同上的文件守門測試
- [x] 2.6 README、CLAUDE.md、CHANGELOG、`confirmation-triggers.md`、`archive-mail-registry.md` 與尚未封存的 `archive-target-registry` 說法一致；驗證：逐段讀過，舊句子由文件守門測試擋下
