## 1. 測試先行

- [ ] 1.1 [P] Requirement: Direct-write draft path — `type` 為 NULL 讓寫入失敗。驗證：`DraftStoreWriterRecipientTests.testANullTypeOnTheFirstToRowFailsTheWrite`（spec-example: message-composition / a NULL type on the first To row fails the write）。
- [ ] 1.2 [P] 後面的 insert 刪掉收件人列讓寫入失敗。驗證：`DraftStoreWriterRecipientTests.testARecipientRemovedByALaterInsertFailsTheWrite`（spec-example: message-composition / a recipient removed by a later insert fails the write）。
- [ ] 1.3 [P] 位址列被改寫讓寫入失敗。驗證：`DraftStoreWriterRecipientTests.testARewrittenAddressRowFailsTheWrite`（spec-example: message-composition / a rewritten address row fails the write）。
- [ ] 1.4 [P] Cc 先傳仍排在 To 之後。驗證：`DraftStoreWriterRecipientTests.testCcPassedFirstStillGetsTheLaterPosition`（spec-example: message-composition / Cc passed first still gets the later position）。

## 2. 實作

- [ ] 2.1 `DraftStoreWriter.insert`：讀回移到 `COMMIT` 前、檢查型別、join `addresses`。驗證：1.1–1.3 綠；既有 writer 測試綠。
- [ ] 2.2 `DraftStoreWriter.Draft.init(recipients:)`：To 在前、Cc 在後。驗證：1.4 綠。
- [ ] 2.3 規格的範圍句、已知限制與三處措辭（delta spec 已寫）；CHANGELOG。驗證：`spectra validate`；內容審閱。
- [ ] 2.4 全部測試兩個 bundle 0 failures；DirectWriteSafetyGuardTests 不改即綠。
