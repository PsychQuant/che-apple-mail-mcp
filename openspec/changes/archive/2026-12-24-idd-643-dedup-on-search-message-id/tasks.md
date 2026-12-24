## 1. 測試先行

- [x] 1.1 Requirement: Step 3 asks search_emails for the Message-ID。驗證：`ArchiveStep4Tests.test_every_step_3_search_asks_for_the_message_id`、`test_rows_that_all_lack_the_key_are_explained`
- [x] 1.2 Requirement: One row per Message-ID, and a different mail under the same id is named。驗證：`ArchiveMergeRecipeTests`
- [x] 1.3 Requirement: A row without a usable Message-ID is held out, not archived。驗證：`ArchiveStep4Tests.test_a_row_without_a_usable_message_id_is_held_out_under_every_strategy`、`test_every_row_ends_in_exactly_one_place`、`test_the_boundary_day_in_the_report_still_finds_the_held_out_mail`
- [x] 1.4 Requirement: Under last_archived the top-level files say what is archived。驗證：`ArchiveStep4Tests.test_a_mail_with_an_unreadable_date_is_written_once_under_last_archived`、`test_only_usable_top_level_files_count`、`test_a_scan_that_fails_is_named_and_the_run_goes_on`

## 2. 實作

- [x] 2.1 Step 3 的搜尋、Step 3d 的合併鍵、Step 4.1 的 `archive-mail-dedup-recipe`
- [x] 2.2 Step 1.6、2.1、4.5、7 與 `plugin/CLAUDE.md` 的文字

## 3. 實機確認（合併前）

- [ ] 3.1 在 Mac 上以 6.2.0 跑一次 `/archive-mail`：列帶有 `message_id`；`last_archived` 連跑兩次，第二次不寫新檔
