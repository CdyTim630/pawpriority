# PawPriority

收容所的照護調度系統。志工用說的回報，AI 聽懂後變成規則，程式算出誰帶哪隻狗，獸醫看到排好的案件。最後都由人決定。

目前是**示範版**，狗、人、醫院和電話都是虛構的，也不會真的撥號。

| 端 | 誰用 | 在哪裡看 |
|---|---|---|
| 志工端 | 志工 | iPhone 模擬器裡的 App |
| 管理端 | 帶班者阿芳 | 瀏覽器 |
| 獸醫端 | 林獸醫 | 瀏覽器（和管理端同一個網址，選不同身分） |

## 要先裝什麼
以下步驟在 Mac 上測過。Windows 看[最後面](#windows)。

| 工具 | 用途 |
|---|---|
| [OrbStack](https://orbstack.dev) 或 [Docker Desktop](https://www.docker.com/products/docker-desktop/) | 跑後端和資料庫 |
| [Flutter](https://docs.flutter.dev/get-started/install) 3.47 以上 | 跑 App 和網頁 |
| Chrome | 看網頁 |
| Xcode（要含 iOS 模擬器） | 跑志工端，只看網頁可以不裝 |

這個 repo 是私人的，要先請 repo 擁有者把你的 GitHub 帳號加進來，才下載得到。

## 第一次跑

**1. 下載**
```bash
git clone https://github.com/CdyTim630/pawpriority.git
cd pawpriority
```

**2. 啟動後端**（先打開 OrbStack 或 Docker Desktop；第一次要下載，會比較久）
```bash
docker compose up -d --build --wait
```
打開 <http://localhost:8000/health> 有回應就是成功。示範資料和第一版班表會自動放好。

**3. 開網頁**（管理端和獸醫端）
```bash
tools/flutter.sh staff_web run -d chrome --web-port 8080
```

**4. 開志工端**（另開一個終端機視窗，一樣先 `cd pawpriority`）
```bash
open -a Simulator
tools/flutter.sh volunteer_app run
```
問你要用哪個裝置時，選 iPhone。

請用 `tools/flutter.sh`，不要直接打 `flutter`，否則專案放在桌面時 iPhone 版可能編譯失敗。

## 試試看
不用任何金鑰就能走完，這時 AI 用的是事先寫好的答案。

1. 手機選**阿傑**，按中間的麥克風，挑「阿財今天有拉稀」送出，再回答「沒有」。
2. 網頁選**阿芳**，班表會提醒要重排。按「重排」，看完變動後按「發布給志工」。
3. 手機換成**小安**，按右上角「急件」，3 秒後會通知帶班者。接著選大雄，沒看到就按「是別隻」。網頁會跳出警示。
4. 網頁換成**林獸醫**，大雄排在案件第一個。打開豆豆，先按「開始看診」，再按「可以放風」。

也可以試**放風單**：
1. 手機選阿傑，按「帶布丁出門」。換成小安，會看到「布丁已出門，可以跟上」。
2. 換回阿傑，按「布丁回籠了」→「填布丁的放風單」→「用說的，AI 幫你填」，挑「布丁今天在草地走…」送出。
3. 按「看放風單」：只有「要鼓勵」標出來，因為上次是「主動走」。按「沒問題，送出」。
4. 網頁選阿芳，班表頁按「列印放風單」。布丁已經填好，其他的是空白，可以手寫。

手機下方的「班表」是未來七天的班。

也可以試**拍便便**：手機的任務卡按「拍便便」，選一張示範照片，回答是不是稀的。林獸醫的「便便紀錄」會看到照片和分數。

**拍傷口**也在任務卡：選一張示意圖，在狗的身上點部位、選大小。林獸醫打開案件會看到照片。

想看規模大一點的，在選身分的畫面切到「中型收容所」（150 隻狗）。切換會清掉剛才的操作。

## 常用指令
```bash
curl -X POST localhost:8000/api/v1/demo/reset   # 示範資料回到一開始
docker compose down                             # 關掉後端，資料會留著
python3 tools/rehearse.py                       # 上台前彩排：示範劇本自動走兩次
tools/test_backend.sh                           # 後端測試（要裝 uv，後端也要開著）
tools/test_flutter.sh                           # App 和網頁的測試
```

## 用真的 AI（選用）
要自己打字或說話回報時才需要。

1. 到 [Google AI Studio](https://aistudio.google.com/apikey) 申請自己的 Gemini 金鑰，按複製。
2. 執行 `tools/set_ai_key.sh gemini`，它會把剪貼簿的金鑰存進 `.env`，不會顯示出來。
3. 打開 `.env`，把 `AI_MODE=mock` 改成 `AI_MODE=gemini`。
4. 執行 `docker compose up -d --wait`。

Gemini 失敗時可以自動改用 Groq：複製 Groq 金鑰後，執行 `tools/set_ai_key.sh groq`，再做一次第 4 步。

- **金鑰不要傳到 GitHub 或群組。** `.env` 已經設定成不會上傳。
- **只能用虛構資料。** 免費方案的內容可能會被 Google 拿去改進產品。

## 跑不起來
| 狀況 | 怎麼辦 |
|---|---|
| `Cannot connect to the Docker daemon` | OrbStack 或 Docker Desktop 還沒打開 |
| `port is already allocated` | 8000 或 5433 被別的程式占用，先關掉它 |
| 畫面說連不上伺服器 | 再跑一次 `docker compose up -d --wait`，確認 <http://localhost:8000/health> 打得開 |
| 更新程式後，後端出現資料庫錯誤 | `docker compose down -v` 清掉示範資料庫，再重新啟動後端 |
| 找不到 iPhone | 先跑 `open -a Simulator`，等手機開好再試 |

還是不行的話，用 `docker compose logs api --tail 50` 看後端的錯誤訊息。

## 想改程式
先看 [CLAUDE.md](CLAUDE.md)，裡面有不能違反的規則和慣例。用 Claude Code 開這個資料夾，它會自動讀。

| 想知道 | 看哪裡 |
|---|---|
| 每個畫面和流程 | [docs/1-product.md](docs/1-product.md) |
| 資料表和 API | [docs/2-data-api.md](docs/2-data-api.md) |
| AI 怎麼聽懂話 | [docs/3-ai.md](docs/3-ai.md) |
| 班表怎麼算 | [docs/4-scheduling.md](docs/4-scheduling.md) |
| 做到哪裡、示範劇本 | [docs/5-milestones.md](docs/5-milestones.md) |

傷病分級表還是草案，沒有獸醫審過；要請獸醫填的是 [docs/獸醫審核表.pdf](docs/獸醫審核表.pdf)。

## Windows
還沒有在 Windows 上測過，志工端的 iPhone 版也只能在 Mac 上跑。可以試試只開後端和網頁：
```bash
docker compose up -d --build --wait
cd apps/staff_web
flutter run -d chrome --web-port 8080
```
`tools/` 裡的 `.sh` 工具是給 Mac 用的。要用真的 AI，就把 `.env.example` 複製成 `.env`，自己填金鑰。

## 待辦
### 便便拍照回報的判分
拍照、存照片、獸醫看照片和改分數都做好了。**AI 判分還不準**，所以目前要不要暫停看志工按的「是不是稀的？」，AI 分數只給獸醫參考，或讓處理變嚴。

用 50 張公開照片試過一次 Gemini：偏軟的會漏，也還沒測過水便。不要對外寫準確率。

- [ ] 兩位組員各自標分數，再和 AI 比
- [ ] 補測偏稀的照片（4 分以上）
- [ ] 請獸醫確認幾分要做什麼（`mock/stool_scores.json`）。暫定：2 到 3 只記錄；1 和 3.5 請獸醫看一眼；4 以上當成拉稀
- [ ] 判分夠準之前，不要改成只靠 AI 決定

飼料空碗拍照也是之後再說。

### 傷口照片和綠級
- [ ] 請獸醫確認多大算大傷口（`mock/wound_form.json`）。暫定：大約掌心大以上、看不清楚多大，都當大傷口
- [ ] 請獸醫確認綠級「排進下次看診」可不可以，以及看診日（`mock/triage.json` 的 `vet_visits`，暫定週一到週五）
- [ ] 模糊的門檻只用程式畫的圖試過，要用真的照片再調

### 放風單
- [ ] 請收容所確認欄位和選項（`mock/walk_form.json`）
- [ ] 請獸醫確認：精神不振、皮膚異常、血尿目前都當成「說不清楚」（黃級）
- [ ] 組員複核 `mock/walk_utterances.json` 的答案
- [ ] 便便照片併進放風單

## 照片來源
`mock/stool/` 的示範照片來自 [ScatSpotter](https://huggingface.co/datasets/erotemic/shitspotter)（Jonathan Crall 等人，CC BY 4.0），已裁切並移除位置資訊。

`mock/wound/` 的兩張是程式畫的示意圖，不是真的傷口。
