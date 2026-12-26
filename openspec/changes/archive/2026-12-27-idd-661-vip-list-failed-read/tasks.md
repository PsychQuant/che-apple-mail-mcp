## 1. 測試先行

- [x] 1.1 四種讀取失敗都丟出各自的原因，空陣列照舊是空清單。驗證：`FilesystemQueryTests.testAVIPListThatWasNotReadIsNotAnEmptyList`
- [x] 1.2 `auto` 記下原因並問 Mail，`never` 回具名失敗。驗證：`HandlerVIPListTests`（要在 macOS 上執行）

## 2. 實作

- [x] 2.1 `EnvelopeIndexReader.listVIPSenders()` 與 `VIPListFailure`
- [x] 2.2 `list_vip_senders` 的處理程式
- [x] 2.3 規格
