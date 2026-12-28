"""上台前的彩排：把示範劇本從頭到尾連續走兩次，每一步都檢查結果。

用法：python3 tools/rehearse.py          （要先啟動 docker，會照 .env 的 AI_MODE 問真的 AI 或 mock）
會呼叫 /demo/reset，目前的示範資料會還原；跑完再還原一次。只檢查後端，畫面要自己看。
"""
from __future__ import annotations

import json
import sys
import time
import urllib.error
import urllib.request
import uuid

API = "http://localhost:8000/api/v1"
FANG, JIE, AN, VET = 1, 3, 4, 7


def call(method: str, path: str, user: int | None = None, body: dict | None = None):
    head = {"Content-Type": "application/json"} | ({"X-Demo-User": str(user)} if user else {})
    req = urllib.request.Request(API + path, method=method, headers=head, data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        raise AssertionError(f"{method} {path} 回 {e.code}：{e.read().decode()[:200]}") from None
    except OSError as e:
        raise AssertionError(f"連不上後端（{e}）。先執行 docker compose up -d --wait") from None
    return json.loads(raw) if raw else None


def check(ok: bool, text: str, got: object = "") -> None:
    if not ok:
        raise AssertionError(f"{text}；實際是 {got}")
    print(f"  ✓ {text}")


def plan(s: dict) -> set[str]:
    return {a["animal_name"] for a in s["assignments"]}


def run() -> None:
    call("POST", "/demo/reset")

    rounds = call("GET", "/me/assignments", JIE)["rounds"]
    today = [r["task"]["animal"]["name"] for r in rounds if r["date"] == "2027-01-09" and r["task"]]
    check(today == ["布丁", "小白"], "1 阿傑今天帶布丁、小白", today)

    before = call("GET", "/schedules", FANG)["published"]
    body = {"client_id": str(uuid.uuid4()), "text": "阿財今天有拉稀"}
    first, again = (call("POST", "/reports", JIE, body)["id"] for _ in range(2))
    check(first == again, "2 同一句重送，只有一筆", (first, again))
    start = time.time()
    while (r := call("GET", f"/reports/{first}", JIE))["ai_status"] == "pending" and time.time() - start < 40:
        time.sleep(0.3)
    q = r["question"]
    check(bool(q) and "血" in q["text"], f"2 AI 問有沒有看到血（{time.time() - start:.1f} 秒）", r)
    call("POST", f"/questions/{q['id']}/answer", JIE, {"answer": "沒有"})

    draft = call("POST", "/schedules", FANG)
    check({"阿財", "妞妞"} <= plan(before) and not {"阿財", "妞妞"} & plan(draft), "3 重排後沒有阿財、妞妞", plan(draft))
    call("POST", f"/schedules/{draft['id']}/publish", FANG)
    board = call("GET", "/schedules", FANG)["published"]
    check(board["id"] == draft["id"] and board["violations"] == [], "3 發布成功，違規 0", board["violations"])

    alert = call("POST", "/emergencies", AN, {"client_id": str(uuid.uuid4()), "animal_id": 5})
    seen = call("GET", "/emergencies?acked=false", FANG)
    check([(e["animal"]["name"], e["user_names"]) for e in seen] == [("大雄", ["小安"])], "4 管理端看到小安通報大雄", seen)
    call("POST", f"/emergencies/{alert['id']}/ack", FANG)
    check(call("GET", f"/emergencies/{alert['id']}", AN)["acked_by_name"] == "阿芳", "4 小安看到阿芳已收到")

    cases = {c["animal"]["name"]: c for c in call("GET", "/cases", VET)["open"]}
    check(next(iter(cases)) == "大雄", "5 獸醫清單大雄第一", list(cases))
    dou = cases["豆豆"]["id"]
    call("PATCH", f"/cases/{dou}", VET, {"status": "in_care"})
    call("POST", f"/cases/{dou}/release", VET)
    draft = call("POST", "/schedules", FANG)
    check("豆豆" in plan(draft) and "大雄" not in plan(draft) and draft["violations"] == [], "5 豆豆放行後排得進去，大雄沒有", plan(draft))


    call("POST", "/demo/reset")
    for who, day in ((2, "2027-01-09"), (5, "2027-01-10")):
        call("PUT", f"/shifts/{who}/{day}", FANG, {"start": "09:00", "end": "11:30", "absent": True})
    call("POST", "/schedules", FANG)
    start = time.time()
    while (q := call("GET", "/schedules", FANG)["question"]) is None and time.time() - start < 40:
        time.sleep(0.3)
    check(bool(q) and "黑妞" in q["text"] and q["mine"], f"6 資深都沒來，請阿芳回答黑妞那題（{time.time() - start:.1f} 秒）", q)
    was = call("GET", "/rules", FANG)
    call("POST", f"/questions/{q['id']}/answer", FANG, {"answer": next(o for o in q["options"] if o.startswith("可能不用了"))})
    asks = [e["animal_id"] for e in call("GET", "/inbox", FANG)["evaluations"]]
    check(call("GET", "/rules", FANG) == was and asks == [11], "6 規則沒有改變，多一筆評估需求", asks)


if __name__ == "__main__":
    try:
        print("AI 模式：", call("GET", "/bootstrap", JIE)["ai_mode"])
        for n in (1, 2):
            print(f"第 {n} 次")
            run()
        call("POST", "/demo/reset")
    except AssertionError as e:
        print(f"  ✗ {e}")
        sys.exit(1)
    print("兩次都成功，示範資料已還原。")
