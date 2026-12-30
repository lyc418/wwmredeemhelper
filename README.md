# wwmredeemhelper

《燕雲十六聲》國際服兌換碼助手，自動抓取有效的兌換碼並在遊戲內逐組填入。支援 Windows 10 和 11，不需要安裝其他軟體。

## 使用方式

1. 開啟 `wwmredeemhelper.exe`，允許系統管理員權限。遊戲以管理員身分執行，工具需要相同權限才能輸入。
2. 在遊戲中打開「設定 → 其他」，停在看得到「兌換碼」的畫面。
3. 回到工具，按「抓取 Active」，或自行貼上兌換碼後按「建立佇列」。
4. 選擇模式並開始，工具會在 5 秒後切回遊戲執行。第一次建議選「只填目前一組，不送出」。

要中止時，按「停止」或切離遊戲。已送出的兌換碼無法撤回。

## 注意事項

- 請使用視窗或無邊框模式，執行時不要移動滑鼠或遮住遊戲。
- 工具無法判斷兌換是否成功，請以遊戲訊息為準。確認後按「標為已使用」，下次就會略過。
- 已送出但還沒確認的碼，可按「載入待核對」查看。
- 清單來自 [WWM Tools](https://wwmtools.com/codes/)，不保證每組都能領取。

紀錄都存在程式旁邊的 `wwmredeemhelper.json`，換資料夾時一起帶走即可。

## 開發

```powershell
# 從原始碼執行（請用系統管理員身分）
.\start.cmd

# 測試，不會操作遊戲
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\verify.ps1

# 打包 exe，輸出到上一層資料夾
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build-exe.ps1
```
