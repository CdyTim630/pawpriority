# PawPriority

收容所的照護調度系統。志工用說的回報，AI 聽懂後變成規則，程式算出誰帶哪隻狗，獸醫看到排好的案件。最後都由人決定。

目前是**示範版**：全部用 `mock/` 的虛構資料。進度：里程碑 0（骨架）、1（排班與任務）、2（說話回報）、3（急件）、4（獸醫端）、5（離線與示範）、6（提問）完成，另外加了排班依據頁、動物身分卡、收容編號、便便和傷口拍照回報，以及志工端的放風單（AI 先填、志工確認、可列印）和一週班表。評估和放寬規則還沒做。

## 三端
| 端 | 誰用 | 技術 | 位置 |
|---|---|---|---|
| 志工端 | 志工 | Flutter App（iOS、Android） | `apps/volunteer_app` |
| 管理端 | 帶班者 | Flutter Web | `apps/staff_web`（依角色分頁） |
| 獸醫端 | 獸醫 | Flutter Web | `apps/staff_web`（同一個專案） |

共用：`packages/paw_core`（資料格式、API 連線、共用元件）、`backend/`（FastAPI、PostgreSQL、OR-Tools、Gemini，失敗時用 Groq 備援）。

## 先讀哪份
- 畫面和流程：`docs/1-product.md`
- 資料表、狀態、API：`docs/2-data-api.md`
- Gemini 和語音：`docs/3-ai.md`
- 排班：`docs/4-scheduling.md`
- **做事順序和驗收**：`docs/5-milestones.md`

只讀目前里程碑需要的那幾份。文件互相衝突時，停下來問，不要自己選。

## 絕對不能違反
1. **急件不等 AI。** 急件頁和撥號按鈕不能依賴網路、後端或 Gemini。
2. **語言模型不排班、不決定傷病級別、不診斷。** 它只把話轉成固定欄位、寫摘要、把問題講成口語。級別查 `mock/triage.json`，班表由 OR-Tools 算。
3. **變嚴可以自動，放寬一定要人。** 只有獸醫能解除傷病暫停。
4. **班表發布前必須通過獨立的規則檢查**（`violations()`），違規數要是 0。帶班者只能換目標的先後（`scheduling.GOALS`），一定要守的規則不能調。
5. **Gemini 和 Groq 的金鑰只放後端 `.env`。** 不進 Flutter、不進 git、不印在 log。
6. **只送 mock data 給 Gemini 和 Groq。** 免費方案的內容可能被 Google 用來改進產品，也可能有人工審閱。
7. **示範模式不真的撥號。** `mock/hospitals.json` 的電話是假的，按下後顯示「示範：會撥給 ○○」。
8. **權限由後端檢查**，不能只把按鈕藏起來。
9. 獸醫端和所有顯示傷病級別的畫面，都要顯示 `docs/1-product.md` 的獸醫聲明。

## 慣例
- 介面文字用台灣繁體中文；程式碼、欄位、API 用英文。
- 程式用整數 `id` 認狗；畫面一律顯示名字和收容編號（`DogName`、`ShelterTag`），不顯示 `id`。
- 收容編號是「民國入所日期－性別 F／M－當天第幾隻」，例如 `1150622-F-001`。這是示範格式，只寫在 `backend/app/shelter_no.py`，畫面和其他程式不要自己拆或組。不要加真的所碼（例如中和的 AAAEG），假資料會和真的狗撞號。
- 志工的到班時段在 `mock/shifts.json` 的 `shifts`。求解器和 `violations()` 都要求整輪在時段內。沒有 `rounds` 的日子是志工說好會來、但還沒排狗，志工端顯示「還沒排狗」。
- 時間一律帶時區（Asia/Taipei）。「今天」用 `mock/shifts.json` 的 `demo_now`，不要用系統時間。
- 會影響班表的修改（到場、規則、傷病）要先呼叫 `writes.serialize(db)`，並用 `writes.audit()` 寫 `audit_log`。
- 資料表改欄位後，示範資料庫不會自動更新：`docker compose down -v` 清掉再啟動。
- 放風單：欄位和選項只寫在 `mock/walk_form.json`。志工送出才算數，沒說到的留白，不可以拿上次的來補；傷病不等確認就先暫停。`WalkRecord.draft` 是 AI 填的，`cells` 才是確認過的。
- 便便照片：要不要暫停看志工的回答，AI 分數只能讓處理變嚴；分數對應的動作查 `mock/stool_scores.json`。判分還不準，不要對外寫準確率。
- 傷口照片不送 AI：部位和大小志工選，對應的症狀查 `mock/wound_form.json`；選項要和 `packages/paw_core/lib/src/wound_models.dart` 一樣。
- 綠級沒有時限（`see_within_min` 是 null），顯示 `next_visit`；看診日在 `mock/triage.json` 的 `vet_visits`。
- `mock/` 是起始資料，程式不要寫回去；要改就改完後重跑檢查。`mock/medium/` 是中型收容所，由 `python3 tools/make_medium.py` 產生，不要手改；改了 `mock/` 的狗、人、時段、規則或傷病就重跑一次。
- 新畫面要在 150 隻狗時也放得下：清單用 `ShowMore`，選狗用 `pickDog`（都在 `apps/staff_web/lib/section.dart`）。
- 問 AI 之前要先放掉資料庫交易，不然還原示範資料和所有畫面都會卡住（`deps.Db` 用 `scope="function"`，背景工作自己開 session 並先 `rollback()`）。
- 新增套件前先確認現有的做不到。版本用當下的穩定版並鎖定。後端加了套件要 `docker compose up -d --build --wait`，不然容器裡沒有。

## 指令
```bash
# 啟動資料庫和後端（需要 Docker；API 在 localhost:8000，資料庫在 5433）
docker compose up -d --build --wait
# 把示範資料還原成 mock/ 的樣子，並發布第一版班表
curl -X POST localhost:8000/api/v1/demo/reset      # 中型收容所（150 隻）：網址加 ?size=medium
# 志工端：先開 iPhone 模擬器
tools/flutter.sh volunteer_app run
# 管理端與獸醫端
tools/flutter.sh staff_web run -d chrome --web-port 8080
# 把剪貼簿裡的 Gemini 金鑰存進 .env（由使用者自己執行，不會顯示金鑰）
tools/set_ai_key.sh gemini   # 備援用的 Groq：tools/set_ai_key.sh groq
# 上台前彩排：把示範劇本連續走兩次並檢查（會還原示範資料）
python3 tools/rehearse.py
# 停止後端（資料會留著）
docker compose down

# 測試
tools/test_backend.sh                 # 分三份同時跑，用獨立的 paw_test 資料庫，要先啟動 docker
(cd backend && uv run pytest -q tests/test_cases.py)      # 只跑一個檔
tools/test_flutter.sh                 # 三個 Flutter 專案的 analyze 和 test
(cd backend && uv run python ../tools/eval_ai.py)                        # 真的問 Gemini 15 句，約 3 分鐘，會用掉額度；加 --groq 改測備援，加 --sheet 改測填放風單（8 句）
uv run --no-project --with ortools python tools/check_mock.py            # mock data 和標準答案
uv run --no-project --with ortools python tools/reference_scheduler.py   # 四個情境的班表
(cd backend && uv run python ../tools/benchmark.py)                      # 求解器和一隻一隻排的比較（虛構資料）
```
- `.env` 的 `AI_MODE` 是 `mock` 或 `gemini`，改完要 `docker compose up -d`。自動測試永遠用 mock，不會連到 Gemini。
- **Flutter 指令一律用 `tools/flutter.sh`**，不要直接打 `flutter`。桌面由 iCloud 管理，輸出放在專案裡時 iOS 簽章會失敗；電腦的全域 `build-dir` 也指向別的專案。
- 志工端用手機或手機模擬器測，不要用網頁代替。實體手機要連電腦的後端：`API_BIND=0.0.0.0 docker compose up -d --wait`，再加 `--dart-define=API_BASE=http://<電腦的區網 IP>:8000`。

## 設計風格
- 元件和色票都在 `packages/paw_core`，先找現有的再新增。
- 主色藍、粉彩底色、圓角 24。**紅色只用在傷病和急件。**
- 志工端照 iOS 的習慣做，標題列、分頁列、確認視窗、提示都用 `apps/volunteer_app/lib/ios.dart`，不要用 Material 的 SnackBar 和 FAB。
- 網頁端也不要 Android 的感覺：`PawApp(web: true)`；分段切換用 `Segmented`（`section.dart`），通知用 `showNotice`（`actions.dart`），圖示用 `CupertinoIcons`。
- 狗的插圖是程式畫的（`DogAvatar`），不用網路上的照片。
- 按鈕至少 48 高，字放大 1.6 倍不能破版。沒做好的功能不要先放按鈕。

## 做事方式
- 一次只做一個里程碑。做完跑它的驗收，把結果告訴我，等我說繼續。
- 驗收沒過就說沒過，附上輸出。不要為了過關去改 `mock/expected.json` 或 `mock/utterances.json` 的答案。
- `docs/5-milestones.md` 最後的「還沒決定」不要自己決定；用寫明的暫定做法，並在程式裡集中成一個設定。
