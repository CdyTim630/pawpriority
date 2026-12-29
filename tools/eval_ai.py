"""把 mock/utterances.json 送給 Gemini，逐欄和標準答案比對。critical 必須全對。

用法：cd backend && uv run python ../tools/eval_ai.py
測備援的 Groq：加 --groq
測填放風單：加 --sheet，改用 mock/walk_utterances.json
換模型比較：在前面加 GEMINI_MODEL=模型名稱（或 GROQ_MODEL=）
免費方案每分鐘只能呼叫 5 次，所以約 3 分鐘。付費方案可加 --rpm 60。
只送 mock data。不會顯示金鑰。
"""
import argparse
import logging
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))

from app import ai, seed  # noqa: E402
from app.config import settings  # noqa: E402

FIELDS = ("animal_id", "type", "with_id", "handler", "symptom", "basis")


def key(f: dict) -> tuple:
    row = {k: f[k] for k in FIELDS}
    if f["type"] in ("conflict", "ok") and None not in (f["animal_id"], f["with_id"]):  # 這兩種不分先後
        row["animal_id"], row["with_id"] = sorted((f["animal_id"], f["with_id"]))
    return tuple(row.values())


def sheets(names: dict[int, str], gap: float, only: list[int] | None, model: str) -> int:
    """逐格比對。多填的和漏填的都算錯；原句要對得上是程式檢查的，這裡不比。"""
    d = seed.load("walk_utterances")
    todo = [u for u in d["utterances"] + d["eval_only"] if not only or u["id"] in only]
    right = 0
    for i, u in enumerate(todo):
        if i:
            time.sleep(gap)
        want = {(c["field"], c["value"], c["with_id"]) for c in u["sheet"]}
        try:
            cells = ai.fill_sheet(u["text"], names, u["animal_id"])
        except ai.AiFailed as e:
            print(f"錯 {u['id']:2} {u['text']}　呼叫失敗：{type(e.__cause__).__name__} {getattr(e.__cause__, 'status_code', '')}")
            continue
        got = {(k, v, c["with_id"]) for k, c in cells.items() for v in c["codes"]}
        right += got == want
        print(f"{'對' if got == want else '錯'} {u['id']:2} {u['text']}")
        if got != want:
            print("     漏填", sorted(want - got, key=str), "多填", sorted(got - want, key=str))
    print(f"\n{model}：放風單 {right}/{len(todo)} 句全對")
    return 0 if right == len(todo) else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rpm", type=float, default=5, help="每分鐘最多呼叫幾次")
    ap.add_argument("--only", type=int, nargs="*", help="只測這幾句的編號")
    ap.add_argument("--groq", action="store_true", help="改測備援的 Groq")
    ap.add_argument("--sheet", action="store_true", help="改測填放風單")
    args = ap.parse_args()
    gap = 60 / args.rpm + 0.5
    sys.stdout.reconfigure(line_buffering=True)
    logging.getLogger("uvicorn.error").disabled = True  # 失敗原因在下面統一列出
    who = "groq" if args.groq else "gemini"
    if not getattr(settings, f"{who}_api_key").get_secret_value():
        print(f"還沒測：.env 沒有 {who.upper()}_API_KEY。先執行 tools/set_ai_key.sh {who}")
        return 2
    settings.ai_mode = "gemini"
    if args.groq:
        ai.provider = ai.backup
    ai.TRIES = 1  # 重試由這裡控制，才能照速度限制送
    next_at = 0.0
    names = {a["id"]: a["name"] for a in seed.load("animals")["animals"]}

    def one(u: dict) -> tuple[dict, list | None, bool, float, list[str]]:
        nonlocal next_at
        fails: list[str] = []
        limited = 0
        while True:
            time.sleep(max(0.0, next_at - time.monotonic()))
            next_at = time.monotonic() + gap
            t = time.monotonic()
            try:
                got, dropped = ai.understand(u["text"], names, None)
                return u, [f.model_dump() for f in got], dropped, time.monotonic() - t, fails
            except ai.AiFailed as e:
                why = f"{type(e.__cause__).__name__} {getattr(e.__cause__, 'status_code', '')}".strip()
                if "429" in why and limited < 3:  # 送太快，等一下再送，不算 AI 失敗
                    limited += 1
                    next_at = time.monotonic() + 20
                    continue
                fails.append(why)
                if len(fails) == 2:  # 和 App 一樣，失敗後重試一次
                    return u, None, False, time.monotonic() - t, fails


    if args.sheet:
        return sheets(names, gap, args.only, getattr(settings, who + "_model"))
    todo = seed.load("utterances")["utterances"]
    if args.only:
        todo = [u for u in todo if u["id"] in args.only]
    right, missed, slowest = 0, [], 0.0
    for u, got, dropped, sec, fails in map(one, todo):  # 問一句印一句
        slowest = max(slowest, sec)
        ok = got is not None and not dropped and sorted(map(key, got), key=str) == sorted(map(key, u["facts"]), key=str)
        right += ok
        if u["critical"] and not ok:
            missed.append(u["id"])
        print(f"{'對' if ok else '錯'} {sec:4.1f}s {'★' if u['critical'] else '　'} {u['id']:2} {u['text']}{'　重試前失敗：' + '、'.join(fails) if fails else ''}")
        if not ok:
            print("     應該是", [dict(zip(FIELDS, key(f))) for f in u["facts"]])
            print("     得到  ", "呼叫失敗" if got is None else [dict(zip(FIELDS, key(f))) for f in got], "（有事實沒通過檢查）" if dropped else "")
    print(f"\n{getattr(settings, who + "_model")}：{right}/{len(todo)} 句全對，critical 漏了 {missed or '0 句'}，最慢 {slowest:.1f} 秒")
    return 1 if missed else 0


if __name__ == "__main__":
    sys.exit(main())
