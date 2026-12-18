## 1. 報告

- [ ] 1.1 Each grant line names the probe result：每列授權在狀態後加上 probe 結果代碼。驗證：`PermissionReportTests.testUnexpectedOpenErrorIsNotMissingMailData`（spec-example: permission-check / Unexpected open error is not missing Mail data）、`testMailNotRunningHasItsOwnCode`（spec-example: permission-check / Mail not running has its own code）通過。
- [ ] 1.2 The report says whose states it shows：Full Disk Access 與 Accessibility 的判定對象改成「often the app that started it, and this binary only when it is its own responsible process」，不再寫 `not this binary`。驗證：`PermissionReportTests.testResponsibleProcessIsNotRuledOut`（spec-example: permission-check / Responsible process is not ruled out）與既有的 `testReportNamesTheCheckTools` 通過。

## 2. Plugin 指令

- [ ] 2.1 The plugin command checks both installs without running an old binary's server：recipe 改用 Perl supervisor（獨立 process group、stdin 關閉、輸出寫檔、逾時殺整個 group）；`--version` 要結束碼 0、恰好一行完整 SemVer 且比 6.0.0 新；Claude Desktop 只認名稱以 `.che-apple-mail-mcp` 結尾且 manifest `name` 相符的資料夾；資料夾讀不到報 `search-failed`；frontmatter 不預先核准 Bash；表格與下一步依新規則。驗證：`plugin/tests/test-check-tcc-command.py` 的 `test_version_printed_then_failure_is_not_run`（spec-example: permission-check / Version printed then failure is not run）、`test_prerelease_with_build_metadata_is_run`（spec-example: permission-check / Prerelease with build metadata is run）、`test_malformed_version_is_not_run`（spec-example: permission-check / Malformed version is not run）、`test_hanging_helper_does_not_stall_the_next_install`（spec-example: permission-check / Hanging helper does not stall the next install）、`test_lookalike_extension_is_not_run`（spec-example: permission-check / Lookalike extension is not run）、`test_unreadable_extensions_directory_is_reported`（spec-example: permission-check / Unreadable extensions directory is reported）、`test_command_does_not_preapprove_bash`（spec-example: permission-check / Command does not preapprove Bash）與既有三個測試通過；表格與下一步文字以內容審查確認。

## 3. 文件

- [ ] 3.1 README、伺服器與 plugin 的 CHANGELOG、plugin README 跟著新行為更新（結果代碼、版本規則、Desktop 辨識、不預先核准 Bash）。驗證：內容審查。
