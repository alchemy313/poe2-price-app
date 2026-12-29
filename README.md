# <img src="docs/screenshots/icon.png" width="40" align="top"> PoE2 估價小幫手

給《流亡黯道 2》裝備估價的桌面小工具(Windows / macOS)。在遊戲裡對一件裝備截圖或按 Ctrl+C,它會讀出完整屬性、標出值錢的詞綴、去官方集市找相近的掛單,然後給出建議掛價。

![估價結果](docs/screenshots/result.png)

## 下載

到 [Releases](../../releases/latest) 下載 **`PoE2Price.exe`**,雙擊就能用,不用安裝。

- 它是自解壓的單一檔案:每次啟動會先把程式解到暫存資料夾再開,所以啟動比一般程式慢一兩秒
- 程式沒有數位簽章,第一次開如果被 Windows 安全中心攔住,點「其他資訊 → 仍要執行」;少數防毒軟體會對自解壓程式誤報
- 不想用自解壓版的話,下載 `PoE2Price-windows.zip`,整個解壓後雙擊裡面的 `poe2_price.exe`(旁邊的 dll 和 `data` 資料夾不能刪)
- macOS 版要自己編譯,見最下面

## 怎麼用

1. 第一次開,到右上角「設定」貼上 [DeepSeek](https://platform.deepseek.com/) 的 API 金鑰
2. 把裝備交給它,三種方式擇一:
   - **讀剪貼簿**(預設 F9):在遊戲裡把滑鼠移到裝備上按 Ctrl+C,再按 F9,會先跳出裝備內容讓你確認。最準也最省
   - **截圖框選**(預設 F8):拖曳框住裝備的屬性框
   - **選圖片檔**:用一張存好的截圖
3. 屬性讀出來後,用 ▲▼ 調整優先級、✕ 拿掉、＋ 加回,再按「搜尋集市」
4. 右邊出現建議掛價、速賣價、可信度和集市掛單

遊戲要開「視窗化全螢幕」,估價視窗和截圖框選才蓋得到遊戲上面。如果遊戲是用系統管理員身分執行的,這個程式也要用管理員身分開,快捷鍵才會生效。

| 讀出屬性後,先確認優先級 | 設定 |
|---|---|
| ![屬性](docs/screenshots/item.png) | ![設定](docs/screenshots/settings.png) |

按 F9 讀剪貼簿時,會先把裝備內容排好讓你確認:

<img src="docs/screenshots/confirm.png" width="560">

截圖裡的裝備和價格是示範資料。

## 它怎麼估價

1. **讀屬性**:DeepSeek 讀截圖或文字,繁體、簡體、英文介面都可以
2. **對詞綴、算階級**:程式把每條詞綴對到集市的詞綴編號(中文原文直接對繁中集市的詞綴表,不靠 AI 翻譯),並從 poe2db 的詞綴表查出階級(T1 最好)
3. **算武器 DPS 和防具防禦值**:公式和官方集市一致——物理 DPS、護甲、閃避、能量護盾一律換算成 20% 品質,元素 DPS 另計
4. **挑關鍵屬性**:AI 參考內建的賽季知識庫(熱門配置要什麼、每個部位哪些詞綴值錢),挑出 1–3 條決定價格的詞綴
5. **搜集市**:鎖定同一種底材,按優先級搜;結果太少會放寬,太多會收緊;練級裝只和需求等級相近的比
6. **下結論**:根據由低到高的掛單給出掛價

一次估價大約花 0.003 美元的 DeepSeek 費用,結果頁最下面會顯示實際用量。

## 要知道的限制

- **掛單是開價,不是成交價**。設定選「可直接購買」時掛單都是真能買到的價格,比較可信
- **同一件裝備每次估的價會有浮動**,因為 AI 每次挑的附加條件可能不同,搜到的對照樣本就不同
- **知識庫來自攻略,不是成交數據**,而且會過時。目前是 2026-12-29 針對 1.0.1(Conquerors of Wraeclast)整理的,內容在 [`lib/knowledge.dart`](lib/knowledge.dart)
- **匯率要自己維護**:設定裡填 1 神聖石、1 混沌石各等於幾崇高石。填了集市的登入 Cookie(POESESSID)才會自動用即時匯率
- 程式只截圖和讀剪貼簿,不會對遊戲送任何按鍵或滑鼠操作

## 隱私

- API 金鑰和登入 Cookie 只存在你電腦上的設定檔(明文),金鑰只送給 DeepSeek,Cookie 只送給 pathofexile.com
- 截圖或裝備文字會上傳給 DeepSeek 做辨識
- 登入 Cookie 等同你的帳號登入狀態,不要給別人;不填也能估價

## 自己編譯

需要 [Flutter](https://docs.flutter.dev/get-started/install) 3.47 以上。

```
flutter pub get
flutter build windows --release   # 要在 Windows 上
flutter build macos --release     # 要在 macOS 上
```

程式分三塊:[`lib/engine.dart`](lib/engine.dart) 是估價引擎(不依賴 Flutter),[`lib/knowledge.dart`](lib/knowledge.dart) 是賽季知識庫,[`lib/main.dart`](lib/main.dart) 是介面。

這是玩家自製的工具,和 Grinding Gear Games 沒有關係。
