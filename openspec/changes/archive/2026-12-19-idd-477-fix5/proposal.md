## Summary

#477 選定 A 之後第 1 輪 verify 的修正：README 與行為矛盾的敘述，以及五個 LOW。

## Motivation

報告 https://github.com/PsychQuant/che-apple-mail-mcp/issues/477#issuecomment-7862345080：0 Blocking，1 個 MEDIUM（README 仍說產品只收純文字、任何不符條件的呼叫都走 GUI），5 個 LOW。

## Proposed Solution

- README：只收純文字、需要 Accessibility、一定開視窗這三件事限定為 GUI 路徑；rich 呼叫不符條件時失敗。
- 渲染後的上限在加上 Mail 的文件外殼之前計算，寫進規格與說明；超過時錯誤說出上限，並讓這個原因走完整條路徑的測試。
- CHANGELOG：`7bit` 規則改稱修訂，寫明 998 octets 加 CR 的情形。
- 測試：可渲染的 rich 內文帶 Bcc；兩個部分解碼後的中文；998 octets 加 CR。

## Non-Goals

- MIME 邊界碰撞檢查（Follow-up）；區塊 Markdown（#842）；不改凍結段與 `ensureRead`。

## Impact

- Affected specs: `message-composition`
- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`, `Sources/CheAppleMailMCP/Server.swift`, `README.md`, `CHANGELOG.md`, `mcpb/manifest.json`, tests
