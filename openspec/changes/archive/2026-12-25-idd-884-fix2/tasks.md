## 1. 登錄表與規劃

- [x] 1.1 One unreadable target does not hide the others：`match` 與 `list` 遇到別的目標讀不到時仍回答，無法判斷時指出目標；驗證：`python3 plugin/tests/test-archive-registry.py`
- [x] 1.2 An unreadable target is left out together with its mail：不帶旗標時資料夾不能列出即失敗、不開啟不是一般檔案的 index 與 config、沒有角括號的鍵也扣住；驗證：同上
- [x] 1.3 A target owns the mail its own configuration selects：帶旗標的 plan 拒絕空的 `matched_target_ids`；驗證：同上
- [x] 1.4 The executor refuses a plan whose skipped targets changed：用最近的登錄資料夾判斷路徑屬於誰、別的樹讀不到時 resume 照常完成；驗證：`python3 plugin/tests/test-archive-distribution.py`

## 2. 指令文件

- [x] 2.1 A target owns the mail its own configuration selects：先選信再跑一次 refinement、使用者指定的目的地取代其他認領；驗證：`python3 plugin/tests/test-archive-registry.py` 的文件守門測試，refinement 另以隨附的 recipe 實跑
- [x] 2.2 A run with a filter keeps its own routing and authorisation：寫進目前目標以外的目的地一律先問；驗證：同上的文件守門測試
- [x] 2.3 A run without a filter covers the registered tree：定義整棵樹的執行、沒有 `filters` 的 intake 看得到建登錄表的提示；驗證：直接執行 `archive-mail.md` Step 1 與 1.3 的程式段落
- [x] 2.4 One confirmation and one report cover the tree：`--no-confirm` 的範圍與揭露、thread 擴展的限制；驗證：同上的文件守門測試
- [x] 2.5 Mail that the tree already holds is not a candidate：只算開頭是 frontmatter 的檔案，不讀暫存與附件資料夾；驗證：同上的文件守門測試
- [x] 2.6 README、CLAUDE.md、CHANGELOG、`confirmation-triggers.md`、`archive-mail-registry.md` 與尚未封存的 `archive-target-registry` 說法一致；驗證：逐段讀過，舊句子由文件守門測試擋下
