## 1. 測試先行

- [x] 1.1 `AttachmentDegradedNameTests`：找得到的情況在 main 上失敗；不該用的情況維持原來的回答
- [x] 1.2 `AttachmentPartNumberTests`：編號與檔名比對

## 2. 實作

- [x] 2.1 `MIMEParser.numberedAttachments`：編號不確定時整封信不給編號
- [x] 2.2 `EmlxParser` 的列表、批次列表與存檔用同一個判斷

## 3. 實機確認

- [ ] 3.1 用真實信件確認：Big5 檔名的損壞寫法對得上；巢狀 multipart 的目錄名是不是 `1.2` 這種形式
