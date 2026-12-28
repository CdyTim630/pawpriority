# 資料、狀態與 API

## 資料表
起始資料從 `mock/*.json` 匯入，欄位名稱相同。

| 表 | 重點欄位 |
|---|---|
| `animals` | id, shelter_no(唯一，格式見 `backend/app/shelter_no.py`), name, species, sex, zone, cage, last_walk, note, breed, coat, birth_year（估計）, weight_kg, neutered, intake_date, intake_from |
| `users` | id, name, role(`volunteer` `lead` `vet`), senior |
| `rounds` | 日期、第幾輪、起訖、場地上限。示範資料每天四輪，上午下午各兩輪 |
| `shifts` | user_id + date（主鍵）、start、end、absent。志工某天從幾點待到幾點；說不來時只改 `absent`，時段留著 |
| `reports` | id, client_id(唯一), user_id, animal_hint_id, text, created_at, ai_status(`pending` `done` `needs_human`), emergency, results（給志工看的處理結果）, resolved_by, disputed（志工說 AI 聽錯了） |
| `stool_photos` | id, client_id(唯一), report_id(唯一), animal_id, user_id, taken_at, jpeg（已縮小、去掉拍攝地點）, loose(`yes` `no` `unsure`), state(`pending` `scored` `unclear` `failed`), ai_score, vet_score, vet_id, treated（已經當成拉稀處理過，不重複做） |
| `rule_sources` | rule_id, report_id, quote, basis。同一條規則每次被提到都記一筆 |
| `evaluation_requests` | rule_id(唯一), report_id 或 question_id（二選一，說話回報或回答提問來的）, quote。有人覺得可以放寬，等評估 |
| `rules` | id, type(`needs` `conflict` `handler`), animal_id, with_id, handler(`senior`), status, source, report_id, quote, confirmed_by |
| `evaluations` | rule_id, evaluator_id, date, passed。放寬規則前的評估。**還沒做** |
| `health_events` | id, animal_id(可為 null), symptoms[], level, infectious, status, report_quotes[], opened_at, manual_order（null 是自動排）, summary, summary_key（摘要根據哪些紀錄；對不上就重寫）, released_at, released_by |
| `health_event_reports` | 案件和回報的對應；同一隻狗的未結案案件只開一筆，後續回報併入 |
| `emergency_alerts` | id, client_id(唯一), health_event_id, user_id, created_at, acked_at, acked_by |
| `questions` | id, kind(`triage` `rule`), 對象, 題目, 選項, asked_to, answer。`rule` 另外有 rule_id、schedule_id（唯一，一份班表最多一題）、more_dogs |
| `schedules`、`assignments` | 版本、狀態(`draft` `published` `superseded`)；round_id, user_id, animal_id。能不能出門不存，讀取時用當下的規則和傷病算 |
| `corridor_clears` | schedule_id, round_id, cleared_by, cleared_at。重新發布後，狗沒變的輪次沿用 |
| `audit_log` | 誰、何時、改了什麼、改前、改後。規則、班表、案件的每次修改都要寫 |

## 規則狀態
| 狀態 | 影響排班 | 怎麼來 |
|---|---|---|
| `held` | 會 | 危險的規則，系統先擋下，等帶班者複核 |
| `pending` | 不會 | 一般規則，等帶班者確認 |
| `active` | 會 | 帶班者確認過 |
| `rejected` | 不會 | 帶班者對照原句後按「不採用」 |
| `lifted` | 不會 | 放寬：資深志工在不同天評估通過兩次，再由帶班者確認 |

其他轉換一律回 409。沒有任何規則的新狗，匯入時自動加一條 `handler=senior`、`held`、`source=system_default`。

## 回報後的處理
只由 `(type, basis)` 決定，寫成一張表或一個函式，每一列都要有測試。

| 事實 | 處理 |
|---|---|
| `health`，basis = `seen` 或 `hearsay` | 開案或併入既有案件，立刻暫停。級別查分級表，多個症狀取最急的 |
| 同上，且疑似傳染 | 同籠的狗也開一筆觀察案件並暫停 |
| 同上，級別是紅或橙 | 回應帶 `emergency: true`，並建立急件警示 |
| `conflict`，`seen` 或 `hearsay` | 規則 `held` |
| `handler = senior`，`seen` 或 `hearsay` | 規則 `held` |
| `handler = any` | **不改規則**，建立一筆評估需求給資深志工 |
| `needs`，`seen` 或 `hearsay` | 規則 `pending` |
| `ok`、`behavior`，或 basis = `seen_no`、`not_observed` | 只留在回報紀錄 |
| `animal_id` 是 null | 不建立規則；`needs_human`。如果是 `health`，另開一筆未指定狗的案件，至少 `yellow` |

已經有相同規則時，不重複建立，只加一筆來源。

## 便便照片的處理
分數對應的動作寫在 `mock/stool_scores.json`（團隊暫定，未經獸醫核定），程式在 `app/stool.py`。

| 情況 | 處理 |
|---|---|
| 志工選「是稀的」或「看不出來」 | 馬上走 `health`／`diarrhea`，和說話回報完全一樣，不等 AI |
| 選「不是」，分數是 `diarrhea`（4 分以上） | 一樣走拉稀 |
| 選「不是」，分數是 `look`（1、3.5） | 記下，獸醫端標「要看一眼」，不暫停 |
| 選「不是」，分數是 `record`（2 到 3） | 只記下 |
| 太模糊、AI 失敗 | 沒有分數，獸醫直接看照片 |
| 獸醫改分數 | 改到 `diarrhea` 就暫停；改低**不會**解除暫停，要到案件按「可以放風」 |

## 級別怎麼定
- 有症狀：查 `triage.json`，多個症狀取最急的。`raise_one_level` 是往上一級（綠 → 黃 → 橙 → 紅）。
- 按急件但還沒說症狀：先當 `red`，畫面標「還沒說明」。
- 之後的回報只能讓級別**變急**；要調低，只有獸醫可以。
- `red`、`orange`：跳出急件警示。`yellow`：管理端待辦「今天聯絡獸醫」。`green`：只進案件清單。
- 清單排序：級別 → 疑似傳染在前 → `opened_at` 早的在前 → `animal_id` 小的在前。

## 案件狀態
`waiting` → `in_care` → `released`（可以放風）或 `closed_paused`（結案但繼續暫停）；任何未結案狀態都可以到 `at_hospital`，回來後到 `in_care`。
`withdrawn`：志工按錯急件後收回。只有還沒選狗、也沒說過狀況的急件可以收回，不會暫停任何狗。
**是否暫停只看一件事：這隻狗有沒有 `released_at` 為 null 的案件。** `closed_paused` 的 `released_at` 仍是 null，所以繼續暫停；獸醫之後可以再放行。

## API
前綴 `/api/v1`。示範版用標頭 `X-Demo-User: <user id>` 當登入，正式版再換。角色不符回 403。

| 角色 | 方法與路徑 | 用途 |
|---|---|---|
| 全部 | `GET /demo/users`、`GET /demo/shelters`、`POST /demo/reset?size=small\|medium` | 選身分；可以切換的收容所；重灌 mock data 並排第一版班表。不帶 `size` 就是小型。資料庫一次只有一間，記在 `demo_shelter`（只在 `DEMO_MODE`） |
| 全部 | `GET /bootstrap` | App 啟動時下載醫院、值班電話、我看得到的狗，存在手機 |
| 志工 | `GET /me/assignments` | 我的任務，只含已發布的班表。`out_status`：`ready`、`wait_corridor`、`hold`（違反規則）、`health_hold`（傷病） |
| 志工 | `POST /transcriptions` | 上傳 WAV，回 `{text}`。不建立回報。`AI_MODE=mock` 時固定回第 2 句；App 改用 `GET /demo/utterances` 挑句子，不錄音 |
| 志工 | `POST /reports` | `{client_id, text, animal_hint_id, emergency_id?}` → 202 `{id}`。`emergency_id` 是補充急件：原句馬上放進案件，不等 AI，級別只會更急 |
| 志工 | `GET /reports/{id}` | AI 聽成什麼、做了什麼處理、下一題 |
| 志工 | `POST /reports/{id}/dispute` | 「AI 聽錯了」：回報改回 `needs_human`，還沒答的追問刪掉。規則和暫停都不會自動解除 |
| 志工 | `POST /stool-photos?client_id=&animal_id=&loose=` | 內容是 JPEG、PNG 或 WebP → 202 `{id}`，是回報的編號，之後用 `GET /reports/{id}` 看結果 |
| 全部 | `GET /demo/stool-samples`、`GET /demo/stool-samples/{id}` | 示範照片（只在 `DEMO_MODE`） |
| 全部 | `GET /animals/{id}/care` | 帶這隻狗出門前要知道的事：`{paused, notes}`，只列生效的規則 |
| 志工 | `POST /emergencies` | `{client_id, animal_id?, note?}` → 立刻回 201，不呼叫 AI。原本沒選狗的，用同一個 `client_id` 重送可以補上狗；選過就不能換，換狗要另開一筆 |
| 志工 | `GET /emergencies/{id}` | 帶班者是否收到，獸醫處理到哪裡。急件和案件都有 `see_by`：依級別最晚幾點要看，沒有分級就是 null |
| 志工 | `POST /emergencies/{id}/withdraw` | 「按錯了」。已經選狗或說過狀況回 409；不是自己按的回 403 |
| 志工 | `GET /me/question` | 現在要問我的一題，沒有就回 null |
| 志工、帶班者 | `POST /questions/{id}/answer` | `{answer}`。傷病的追問回更新後的回報；規則的題目回 `{message}`。不是問你的回 404，班表已重排或狀況變了回 409 |
| 帶班者 | `GET /emergencies?acked=false`、`POST /emergencies/{id}/ack` | 急件警示，同一個案件一列；確認時整個案件一起算收到 |
| 帶班者、獸醫 | `GET /animals/{id}` | 身分卡：基本資料、下次出門、和其他狗的關係、時間軸 |
| 帶班者 | `GET /schedules/{id}/basis` | 排班依據的快照，`changes` 是排完之後才發生的事；`compare` 是同樣條件下「等最久的先排」和求解器的差別 |
| 帶班者 | `POST /schedules` 可帶 `{goal_order: [...]}` | 換目標先後；五個都要在。不帶就沿用最近一份班表的 |
| 帶班者 | `GET /inbox` | 待確認頁：未確認的規則、評估需求、AI 沒聽懂的回報 |
| 帶班者 | `POST /reports/{id}/resolve` | 沒聽懂的回報處理好了 |
| 帶班者 | `GET /rules?status=`、`PATCH /rules/{id}`、`POST /rules/{id}/confirm`、`/reject` | 規則。系統預設的限制（`source=system_default`）不能退回或修改 |
| 帶班者 | `POST /rules/{id}/lift` | 放寬。**還沒做**，要和評估一起做 |
| 資深志工 | `POST /rules/{id}/evaluations` | 記錄評估。**還沒做** |
| 帶班者 | `PUT /shifts/{user_id}/{日期}` | `{start, end, absent}`，改到班時段或標成沒來。不會自動重排；已開始的輪次不受影響 |
| 帶班者 | `POST /rounds/{id}/corridor-clear` | `id` 是剛走完的那一輪；按了以後下一輪可以出籠 |
| 帶班者 | `GET /schedules` | 班表頁：輪次、到班時段、目前班表、草稿、差異、是否需要重排、`question`（最新那份班表的提問） |
| 帶班者 | `POST /schedules`、`GET /schedules/{id}`、`POST /schedules/{id}/publish` | 產生草稿、查看、發布 |
| 獸醫 | `GET /cases`、`GET /cases/{id}` | 案件清單（已排序）、內容。摘要過期時在背景重寫，不會卡住清單 |
| 獸醫 | `POST /cases/{id}/summary` | 上次摘要失敗，再試一次 |
| 獸醫 | `GET /stool-photos?animal_id=`、`GET /stool-photos/{id}/image`、`PUT /stool-photos/{id}/score` | 便便紀錄、照片、改分數 `{score}` |
| 獸醫 | `GET /triage` | 分級表 |
| 獸醫 | `PUT /cases/order`、`DELETE /cases/order` | `{case_ids, reason}` 改順序，清單剛變動時回 409；改回自動排序 |
| 獸醫 | `PATCH /cases/{id}` | 改級別或狀態、補上是哪一隻狗。改成紅、橙會通知帶班者 |
| 獸醫 | `POST /cases/{id}/release` | 可以放風。要先開始看診，不然回 409 |

畫面更新：示範版用輪詢，管理端和獸醫端每 3 秒，志工端每 10 秒；急件頁每 3 秒。先不用 WebSocket。

`POST /emergencies`、`POST /reports` 和 `POST /stool-photos` 收到重複的 `client_id` 時，回傳原本那筆，不新增。
`publish` 前要重新執行 `violations()`；有違規回 409，附清單。
