## Context

`archive_registry.py` 的 `snapshot` 讀整棵樹的 index，`plan` 依 `matched_target_ids` 決定目的地，`archive_distribution.py execute` 寫入並留 tombstone。`/archive-mail-tree` 沒有另限 filter 時，各目標已經依自己的 config 搜尋。`/archive-mail` 轉入時卻保留單一目標的範圍，而且 filter 命中不算歸屬證據。

根目標的 filter 通常最寬（例如本人的全部帳號），所以任何沒有被子目標認領的信都會落到根目標的 intake。這讓「認領」的判準與「略過」的處理變得重要：少認領一封，那封就會被根目標收走。

## Goals / Non-Goals

**Goals:**

- 在任何一個已登錄目標跑一次零參數歸檔，整棵樹都收到。
- 一個目標壞掉不擋住其他目標，也不造成重複歸檔。

**Non-Goals:**

- 沒有登錄表時的替代流程。使用者決定先建登錄表（#884）。
- 一封信寫進兩個平行目標，或替平行目標設優先順序。照現有規則留在共同祖先的 intake。
- 既有 intake 項目的再次分派（#595）。
- `threads.json` 損壞的處理。它只在 filter 模糊、需要列候選時才讀，讀到損壞仍照 #558 停止。
- 轉換既有 index 裡以 `../` 指向外部的舊分派紀錄。登錄前要先轉成 `distributed_to`，否則那個目標會被判定讀不到。

## Decisions

### 零參數才擴大到整棵樹

零參數的意思是「照設定收」，在樹裡就是照每個目標的設定收。帶 filter 是使用者限定了對象，擴大它會違背指令。只給 `--no-confirm` 仍是零參數。

替代方案：每次先列出會多收哪些目標再問。使用者選擇不問；預覽仍在，只是不多一道。

### 歸屬看 config 判準，不看搜尋界線

各目標的 `last_archived` 不同。若只以「T 的搜尋有沒有回傳」判斷，比 T 的界線舊、但比根目標界線新的信，會只被根目標搜到而落進 intake。所以對聯集裡的每一封，用每個目標的 `filters`、`subject_keywords` 與 refinement 逐一判定。

### 略過的目標由 planner 扣住它的信

只從樹裡拿掉壞掉的目標，它的信會以「沒有人認領」落進根目標的 intake，而它已經歸過的信因為讀不到歷史，也會被當成新信再收一次。所以被略過的目標仍要參與認領（它的 config 還讀得到），planner 對這些信輸出 `withheld`。它的 Markdown 若還讀得到，裡面的 Message-ID 也算它認領。

平行目標的共同祖先若剛好被略過，同樣 `withheld`，不往更上層送。

### 根目標與 config 不能略過

每封新信都先捕捉到根目標，根目標讀不到就沒有地方放。config 檔不在就無法判斷哪些信是它的，略過會變成重複歸檔。這兩種照舊停止。

### 執行前重驗略過的目標

`execute` 依 plan 是否列出略過的目標決定快照模式，並比對略過的 id 集合。目標在預覽之後修好、或又有另一個壞掉，都是 stale plan，要重新規劃。plan 沒有列出略過的目標時，行為與以前相同。

## Implementation Contract

- `snapshot(target)` 預設行為不變：任何目標讀不到就 `RegistryError`。輸出多一個 `skipped_targets: []`。
- `snapshot(target, skip_unreadable=True)`／CLI `--skip-unreadable`：讀不到的非根目標不進 `target_ids`、`index_sha256`、`history`，改列在 `skipped_targets`，每項是 `{"target_id", "reason"}`。根目標讀不到或任何目標缺 config 檔時仍是 `RegistryError`。
- `plan` 輸出帶 `skipped_targets`。候選已在歷史裡時是 `already_archived`；否則，命中任何被略過的目標、或目的地是被略過的目標時，項目是 `{"message_id", "action": "withheld", "skipped_target_ids": [...]}`。
- `execute` 不寫 `withheld` 的信，manifest 也不得包含它們。略過集合與 plan 不同時以 `stale plan` 拒絕，不寫任何檔。
- 驗收：三支 plugin 測試全過；文件守門測試鎖住零參數範圍、歸屬判準、單次確認與報告。

範圍內：上述兩支腳本、三份 command 文件、README、CLAUDE.md、CHANGELOG。範圍外：MCP server（Swift）、登錄表的建立、Codex 版 plugin 的同步（發布時做）。

## Risks / Trade-offs

- [以前在子目標跑會直接收進子目標的信，若另一個平行目標也認領，現在會留在 intake] → 預覽與報告列出每一封留在 intake 的原因。
- [被略過的目標若一直沒修，它的信會一直不收] → 報告每次都具名列出目標、原因與扣住的封數。
- [被略過目標的 Markdown 也讀不到時，手動放進去、config 選不中的信可能被重複收進 intake] → 報告註明這個限制；修好 index 後重跑。

## Migration Plan

沒有登錄表的機器行為不變。已有登錄表的使用者升級後，零參數執行的範圍變大；要維持單一目標，改帶 filter 參數。回復方式是還原這個 change 的 commit。

## Open Questions

(none)
