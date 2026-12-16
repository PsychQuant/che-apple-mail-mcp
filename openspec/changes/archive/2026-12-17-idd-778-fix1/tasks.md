## 1. 測試先行（RED）

- [x] 1.1 fixture：專用清單只回應 `RETURN (SPECIAL-USE)` 形式的 `LIST`；加模式 `broken-capability`（一般清單之後的 `CAPABILITY` 失敗）。
- [x] 1.2 `VerifiedIMAPWireTests`：`spec-example: verified-imap-mutations / Trash marks across the two listings` 的測試逐列檢查四列；失敗列用一般清單已標 Bin 的模式，並確認專用 `LIST` 有送出；成功列從原始 trace 比對 `Bin`。
- [x] 1.3 單元測試帶標記 `spec-example: verified-imap-mutations / Names that only look alike stay distinct`。
- [x] 1.4 還原 `testAnOmittedFlagsFieldCannotProveThatAFlagIsClear` 的 `spectra-scenario` 標記。

## 2. 實作

- [x] 2.1 Trash uniqueness covers the plain and the special-use listings — `distinctNames` 看到第二個不同名稱就停。驗證：整套測試綠。
