## 1. 程式

- [x] 1.1 create_draft opens Mail when it is not running：`MailLauncher`（清單重讀、背景開啟、20 秒上限、等到 Mail 啟動完、Apple Event 找得到它）
- [x] 1.2 直接寫入：在第一次問 Mail 之前打開；開不起來就結束，不走撰寫視窗
- [x] 1.3 撰寫視窗：在所有拒絕之後、第一個 script 之前打開
- [x] 1.4 結果與之後的錯誤寫明 Mail 是這次打開的

## 2. 文件

- [x] 2.1 工具說明、`mcpb/manifest.json`、README、CHANGELOG、`access-routes.md`

## 3. 實機確認

- [ ] 3.1 Mail 關著時各建一封草稿（直接寫入、撰寫視窗），只寄給維護者自己，記進 `docs/live-checks.csv`
