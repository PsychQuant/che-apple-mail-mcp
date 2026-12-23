## 1. 二進位檔

- [x] 1.1 The server uses its own grants only when that loses none：`OwnGrants.decide`（純函式）與啟動時的兩次 spawn
- [x] 1.2 The report says whose states it shows：`--print-tcc-path` 多一行 `Responsible process:`
- [x] 1.3 `--check-installs` 以各自的授權執行其他安裝
- [x] 1.4 授權指引改為授權這個二進位檔，並印出目前的負責程序

## 2. 文件

- [x] 2.1 README、CHANGELOG、`/check-tcc` 的說明

## 3. 實機確認（發布後）

- [ ] 3.1 以簽章過的發布版，從沒有 Accessibility 的 host 啟動，確認 `check_accessibility` 為 GRANTED，且負責程序是二進位檔自己
