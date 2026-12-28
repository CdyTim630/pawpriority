"""產生中型收容所的虛構資料：mock/medium/*.json。同樣的種子，結果永遠相同。

用法：python3 tools/make_medium.py
前 12 隻狗、前 7 個人和小型收容所完全一樣，示範劇本兩種規模都能用；其餘隨機產生。
規模參考公開資料的量級（新北市公立收容所平均約 150 隻），到班人數是假設，不是任何一間的真實資料。
"""
from __future__ import annotations

import json
import random
from datetime import date, timedelta
from pathlib import Path

MOCK = Path(__file__).resolve().parents[1] / "mock"
OUT = MOCK / "medium"
DOGS, VOLUNTEERS, PER_DAY = 150, 25, 10
TODAY = date(2027, 1, 9)

# 兩兩不同，也沒有誰的名字包含另一隻，AI 才分得出來
DOG_NAMES = """
可樂 芋圓 湯圓 花生 栗子 地瓜 芝麻 紅豆 綠豆 麻糬 年糕 米粉 貢丸 魚丸 肉鬆 蛋餅 饅頭 豆漿 油條 燒餅
雪碧 拿鐵 摩卡 可可 餅乾 泡芙 鬆餅 蛋塔 起司 奶油 果凍 糖糖 蜜餞 話梅 橘子 柚子 芒果 木瓜 西瓜 香瓜
蘋果 檸檬 葡萄 櫻桃 草莓 藍莓 椰子 楊桃 蓮霧 芭樂 荔枝 龍眼 酪梨 南瓜 冬瓜 苦瓜 蘿蔔 番茄 洋蔥 青椒
來福 吉利 旺旺 如意 招財 進寶 元寶 金幣 銀角 銅板 將軍 元帥 阿兵 多多 樂樂 皮皮 妮妮 丹丹 露露 咪寶
阿虎 阿豹 阿獅 阿熊 阿牛 阿龍 阿鳳 阿雀 阿鴻 阿坤 阿土 阿木 阿水 阿火 阿金 阿銀 阿雲 阿雪 阿霜 阿雷
阿飛 雷神 火箭 豆花 跳跳 蹦蹦 圓圓 胖胖 毛毛 捲捲 點點 斑斑 花花 灰灰 咖咖 球球 糰糰 鼻鼻 耳耳 腿腿
波波 妞寶 星星 彩虹 琥珀 珍珠 小溪 小山 小海 小島 嘟嘟 咕咕 哈哈 妹妹 弟弟 布布 莎莎 奇奇
""".split()
PEOPLE = "阿凱 小蓉 阿德 小芸 阿哲 小婷 阿翔 小潔 阿賢 小琪 阿志 小雯 阿文 小慧 阿信 小琳 阿勝 小萍 阿成 小君".split()

BREEDS = ["米克斯", "米克斯", "米克斯", "台灣犬混種", "台灣犬混種", "柴犬混種", "米格魯混種", "黃金獵犬混種"]
COATS = ["全黑", "奶油黃，耳朵深棕", "棕色，臉上有白紋", "淺黃", "白底棕斑", "奶茶色", "全白", "白底黑斑", "橘黃，臉白", "紅棕", "黑色，眼睛上有棕點", "橘色，胸口白"]
NOTES = ["親人", "穩定，走路不拉繩", "膽小，要慢慢來", "力氣大", "活潑", "怕機車聲", "喜歡玩球", "年紀大，走得慢", "看到人會搖尾巴", "怕陌生人"]
FROM = ["民眾通報，在公園流浪", "民眾通報，在路邊徘徊", "走失，沒有人來認領", "原飼主無法繼續照顧"]
AVOID = ["{a}看到{b}就一直吼", "{a}跟{b}隔著籠子就會對咬", "{a}會去撲{b}"]
NEED = ["{b}先走，{a}才肯跟上", "{a}要看到{b}才肯出來"]
SICK = [("cough", True, "{}早上咳了幾聲"), ("itch", False, "{}一直抓耳朵"), ("diarrhea", True, "{}有拉稀")]


def load(name: str) -> dict:
    return json.loads((MOCK / f"{name}.json").read_text(encoding="utf-8"))


def save(name: str, body: dict) -> None:
    lists = {k: v for k, v in body.items() if isinstance(v, list)}
    parts = [f'  {json.dumps(k)}: {json.dumps(v, ensure_ascii=False)}' for k, v in body.items() if k not in lists]
    parts += [f'  {json.dumps(k)}: [\n' + ",\n".join(f"    {json.dumps(x, ensure_ascii=False)}" for x in v) + "\n  ]" for k, v in lists.items()]
    (OUT / f"{name}.json").write_text("{\n" + ",\n".join(parts) + "\n}\n", encoding="utf-8")


def main() -> None:
    rnd = random.Random(20270109)
    OUT.mkdir(exist_ok=True)

    # --- 狗 ---
    animals = load("animals")["animals"]
    level = {s["code"]: s["level"] for s in load("triage")["symptoms"]}
    first = len(animals)
    names = DOG_NAMES[: DOGS - first]
    every = [a["name"] for a in animals] + names
    assert len(every) == DOGS and len(set(every)) == DOGS, "名字不夠或重複"
    cages = [f"{z}{n}" for z in "ABCDE" for n in range(1, 21) if (z, n) not in {(z2, n2) for z2 in "AB" for n2 in range(1, 6)}]
    seq: dict[str, int] = {}
    for a in animals:
        seq[a["intake_date"]] = max(seq.get(a["intake_date"], 0), a["intake_seq"])
    for i, name in enumerate(names):
        n = first + i + 1
        came = TODAY - timedelta(days=rnd.randint(30, 1500))
        day = came.isoformat()
        seq[day] = seq.get(day, 0) + 1
        cage = cages[i // 2]
        weight = rnd.choice([8, 10, 12, 13.5, 15, 17, 19.5, 22, 25])
        animals.append({
            "id": n, "name": name, "species": "dog", "sex": rnd.choice("MF"), "zone": cage[0], "cage": cage,
            "last_walk": (TODAY - timedelta(days=min(30, 2 + int(rnd.expovariate(1 / 7))))).isoformat(),
            "note": rnd.choice(NOTES), "breed": rnd.choice(BREEDS), "coat": COATS[(n - 1) % len(COATS)],  # 和插圖的毛色一致
            "birth_year": came.year - rnd.randint(1, 8), "weight_kg": float(weight), "neutered": rnd.random() < 0.9,
            "intake_date": day, "intake_seq": seq[day], "intake_from": rnd.choice(FROM),
        })

    # --- 人和到班時段 ---
    users = load("users")["users"]
    users += [{"id": 8 + i, "name": n, "role": "volunteer", "senior": i % 5 == 0} for i, n in enumerate(PEOPLE)]
    assert sum(u["role"] == "volunteer" for u in users) == VOLUNTEERS
    shifts = load("shifts")
    for r in shifts["rounds"]:
        r["capacity"] = 8
    extra = [u["id"] for u in users if u["id"] >= 8]
    for day in sorted({r["date"] for r in shifts["rounds"]}):
        have = sum(s["date"] == day for s in shifts["shifts"])
        for k, u in enumerate(sorted(rnd.sample(extra, PER_DAY - have))):
            start, end = [("09:00", "12:00"), ("13:30", "16:00"), ("09:00", "12:00"), ("09:00", "16:00")][k % 4]
            shifts["shifts"].append({"user_id": u, "date": day, "start": start, "end": end})
    shifts["shifts"].sort(key=lambda s: (s["date"], s["start"], s["user_id"]))

    # --- 規則。新的規則只用後面的狗，不影響前 12 隻的劇本 ---
    rules = load("rules")["rules"]
    pool = [a["id"] for a in animals[first:]]
    called = {a["id"]: a["name"] for a in animals}
    rnd.shuffle(pool)

    def add(kind: str, a: int, b: int | None, quote: str | None) -> None:
        rules.append({"id": len(rules) + 1, "type": kind, "animal_id": a, "with_id": b, "handler": None if b else "senior", "status": "active",
                      "source": "report" if quote else "manual", "quote": quote, "confirmed_by": 1})

    for _ in range(16):
        add("handler", pool.pop(), None, None)
    for _ in range(20):
        a, b = pool.pop(), pool.pop()
        add("conflict", a, b, rnd.choice(AVOID).format(a=called[a], b=called[b]))
    for _ in range(14):
        a, b = pool.pop(), pool.pop()
        add("needs", a, b, rnd.choice(NEED).format(a=called[a], b=called[b]))

    # --- 傷病 ---
    events = load("health_events")["health_events"]
    for i in range(6):
        code, infectious, said = SICK[i % len(SICK)]
        a = pool.pop()
        events.append({"id": len(events) + 1, "animal_id": a, "symptoms": [code], "level": level[code], "infectious": infectious, "status": "waiting",
                       "opened_at": f"2027-01-0{8 - i % 2}T1{i}:20:00+08:00", "report_quotes": [said.format(called[a])], "released_at": None, "released_by": None})

    note = "中型收容所的虛構資料，由 tools/make_medium.py 產生，不要手改。"
    save("animals", {"_note": note, "animals": animals})
    save("users", {"_note": note, "users": users})
    save("shifts", {"_note": note, "demo_now": shifts["demo_now"], "rounds": shifts["rounds"], "shifts": shifts["shifts"]})
    save("rules", {"_note": note, "rules": rules})
    save("health_events", {"_note": note, "health_events": events})
    print(f"狗 {len(animals)}、人 {len(users)}、規則 {len(rules)}、案件 {len(events)}，寫到 {OUT}")


if __name__ == "__main__":
    main()
