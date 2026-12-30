## 1. 測試

- [x] 1.1 Requirement: Direct-write draft path：清理做完時寫入鎖還在。驗證：`DraftStoreWriterDirectoryTests.testTheFileAndDirectoriesAreGoneBeforeTheWriteLockIsReleased`（spec-example: message-composition / the file and directories are gone before the write lock is released）。
- [x] 1.2 `EEXIST` 的層不記錄。驗證：`testALevelAnotherProcessCreatedFirstSurvivesAReversal`（spec-example: message-composition / a level another process created first survives a reversal）與 `testALevelAnotherProcessCreatedFirstSurvivesAFailedWrite`。
- [x] 1.3 `mkdir` 失敗的錯誤文字與已建立的層。驗證：`testADirectoryThatCannotBeCreatedNamesItselfAndLeavesNoLevelBehind`（spec-example: message-composition / a directory that cannot be created names itself and leaves no level behind）與 `testAFileWhereADirectoryShouldGoFailsTheWriteAndStays`。
- [x] 1.4 不是空的與已不存在的目錄不寫 stderr；`ENOTDIR` 寫 stderr 並停下。驗證：兩條既有測試加上 stderr 斷言，以及 `testAFileInPlaceOfACreatedDirectoryIsNotedAndStopsTheCleanup`。

## 2. 實作

- [x] 2.1 `DraftStoreWriter.insert`：刪檔與移除目錄移到 `ROLLBACK` 之前。驗證：1.1；既有 writer 測試綠。
- [x] 2.2 `makeDirectories`：每次 `mkdir` 之前的測試掛點。驗證：1.2、1.3。
- [x] 2.3 規格與規則：清理順序、目錄身分的已知限制、三個情境的同一句措辭。驗證：內容審閱。

## 3. 留給 Mac

- [ ] 3.1 `spectra validate` 與兩個測試 bundle 在 macOS 上執行（Linux 上只跑了 MailSQLite 的測試）。
