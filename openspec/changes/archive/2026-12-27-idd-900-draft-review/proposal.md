## Summary

`/review-draft-render` 的助手由 Python 改成 Swift，成為伺服器執行檔的 `--draft-review`；外掛以新的 `mail-tool.sh` 呼叫它。

## Motivation

#900：這個 repo 的 Python 全部改成 Swift。裝外掛的人不一定有 Swift 工具鏈，但外掛本來就會下載簽章過的伺服器執行檔，所以外掛附的工具放進同一個執行檔。

## Proposed Solution

- 模組 `Sources/DraftReview`：讀取信件、指紋、準備與比對。它的行為寫在還開著的 change `draft-render-review`，這次一起更新。
- `plugin/scripts/mail-tool.sh --NAME …`：先在執行檔裡找這個工具的標記，找到才執行。舊的執行檔遇到不認得的旗標會啟動伺服器。之後的外掛工具也走這一支。
- 指令檔預先核准的範圍由任何 `python3` 程式縮小成這一個工具。

與 Python 版的差別：

1. 看不懂的輸入更常拒絕：標頭裡的非 ASCII 原字元、缺最後分隔線的 multipart、寫了兩次的參數。
2. 不影響內容的標頭（例如 `MIME-Version`、`Date`）寫錯，不再是拒絕的理由。
3. 內含信件的標頭照原文比對，不先解開 RFC 2047 編碼。
4. 封包資料夾不沿用上層資料夾的 ACL；重複的 `Content-Language`、不是 multipart 的 `boundary` 參數不再被忽略。
5. 指紋的算法不同，Python 版準備的封包要重新準備。

## Non-Goals

- 不改 `archive_registry.py` 與 `archive_distribution.py`（同一張 issue 的後續 PR）。

## Impact

- Affected specs: plugin-mail-tools（新）
- Affected code: Sources/DraftReview、Sources/CheAppleMailMCP（RunMode、main）、plugin/scripts/mail-tool.sh、plugin/commands/review-draft-render.md
