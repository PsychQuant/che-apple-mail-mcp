## Summary

讀本機設定檔之後，再比對一次檔案身分與時間；`CHE_MAIL_APP_ACCESS` 的檢查移到寫入 wrapper 執行期狀態檔之前（#797）。

## Motivation

`LocalMailFile` 讀檔前後只比對長度，同一個檔案原地改寫成同樣長度時偵測不到，可能把改寫到一半的內容當成設定。另外，設定值無效的啟動會以狀態 2 結束，卻已經把執行期狀態檔寫成這次的 PID 與版本。

## Proposed Solution

- 讀完後重新查一次路徑：裝置、inode、大小、修改時間與變更時間都要和讀第一個位元組之前相同，否則當成讀不到。
- 註解與規格寫明這個檢查保證什麼、看不到什麼。
- `main.swift` 先讀設定，無效就結束，再寫狀態檔；讀到的值交給伺服器，不再讀第二次。

## Non-Goals

- 不重試。呼叫端照舊把它當成讀不到的來源處理。

## Impact

- Affected specs: `local-mail-readers`, `mail-access-policy`
- Affected code: `Sources/MailSQLite/LocalMailFile.swift`, `Sources/CheAppleMailMCP/main.swift`
