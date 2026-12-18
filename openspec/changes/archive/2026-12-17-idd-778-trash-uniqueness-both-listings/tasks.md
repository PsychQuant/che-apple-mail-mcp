## 1. 測試先行（RED）

- [x] 1.1 `Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py` 加模式 `second-trash`、`same-trash`（都宣告 SPECIAL-USE；專用清單分別標 Archive、Bin）。
- [x] 1.2 `Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift` 新增測試，帶標記 `spec-example: verified-imap-mutations / Trash marks across the two listings`（同時帶 `spectra-scenario:` 寫法）：逐列檢查 Example。驗證：實作前 `second-trash` 那一列失敗（送出了 `UID MOVE`）。

## 2. 實作（GREEN）

- [x] 2.1 Trash uniqueness covers the plain and the special-use listings — `SwiftMailSession.mutationMailboxes(needTrash:)` 需要垃圾桶時一律讀能力清單，宣告 SPECIAL-USE 時合併兩份清單並逐 scalar 去重。驗證：1.2 轉綠，既有 wire 測試維持綠。

## 3. 文件

- [x] 3.1 `CHANGELOG.md` Unreleased。
