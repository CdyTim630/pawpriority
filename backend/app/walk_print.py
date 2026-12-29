"""可以列印的放風單（HTML，A4 直式）。瀏覽器的列印視窗也能存成 PDF。

已經送出的照填；還沒送出的留白，選項前面是空格子，手寫打勾。AI 填了但志工還沒確認的不印，免得被當成確認過。
"""
from html import escape

from sqlalchemy import select
from sqlalchemy.orm import Session

from . import scheduling as sch
from . import seed, walk_form
from .models import Animal, Walk, WalkRecord
from .pauses import pause_reasons
from .profiles import care_notes

WEEK = "一二三四五六日"
DISCLAIMER = (
    "本作品提供之資訊僅供輔助參考，不能取代獸醫師之診斷、治療或專業建議。貓犬之健康與營養需求可能因個體狀況而異，"
    "如有健康疑慮或需要調整飲食與照護方式，請諮詢合格獸醫師。"
)
CSS = """
@page { size: A4 portrait; margin: 10mm }
* { box-sizing: border-box; margin: 0 }
body { font: 12px/1.5 "PingFang TC", "Noto Sans TC", "Microsoft JhengHei", sans-serif; color: #000; max-width: 190mm; margin: 0 auto }
header { display: flex; justify-content: space-between; align-items: end; border-bottom: 2px solid #000; padding: 4px 0 6px }
h1 { font-size: 20px } h2 { font-size: 14px; margin: 10px 0 4px; break-after: avoid }
section { border: 1.5px solid #000; border-radius: 6px; margin-bottom: 8px; break-inside: avoid }
.who { display: flex; flex-wrap: wrap; gap: 2px 14px; align-items: baseline; padding: 5px 8px; border-bottom: 1px solid #000 }
.who b { font-size: 17px } .care { padding: 3px 8px; border-bottom: 1px solid #999 }
table { width: 100%; border-collapse: collapse } td { padding: 3px 8px; border-bottom: 1px solid #ccc; vertical-align: top }
td:first-child { width: 5.6em; font-weight: 700; white-space: nowrap }
.o { display: inline-block; margin-right: 14px; white-space: nowrap } .on { font-weight: 700 }
.sign { display: flex; justify-content: space-between; gap: 12px; padding: 5px 8px }
.line { display: inline-block; min-width: 7em; border-bottom: 1px solid #000 }
.stop { border: 1.5px solid #000; padding: 6px 8px; margin: 10px 0 } footer { font-size: 10.5px; margin-top: 8px }
"""


def page(db: Session) -> str:
    p, s = sch.load_problem(db), sch.published(db)
    plan = sch.plan_of(db, s)
    records = {(r.round_id, r.animal_id): r for r in db.scalars(select(WalkRecord).where(WalkRecord.confirmed_at.is_not(None), WalkRecord.round_id.is_not(None)))}
    walks = {(w.round_id, w.animal_id): w for w in db.scalars(select(Walk))}
    names = {a.id: a.name for a in p.animals.values()}
    parts = []
    for r in p.rounds:
        rows = [(u, a) for t, u, a in plan if t == r.id]
        if r.date != p.today or not rows:
            continue
        parts.append(f"<h2>第 {r.seq} 輪　{r.start:%H:%M}–{r.end:%H:%M}</h2>")
        parts += [_block(db, p.animals[a], p.users[u].name, records.get((r.id, a)), walks.get((r.id, a)), names) for u, a in rows]
    stop = [f"{escape(names[a])}（{escape(p.animals[a].cage)} 籠，{escape(p.animals[a].shelter_no)}）" for a in sorted(pause_reasons(db))]
    now = seed.demo_now()
    return f"""<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8"><title>放風單 {p.today}</title><style>{CSS}</style></head><body>
<header><h1>放風單　{p.today.year}/{p.today.month}/{p.today.day}（{WEEK[p.today.weekday()]}）</h1><span>{now:%H:%M} 的班表</span></header>
{''.join(parts) or '<p>今天還沒有發布的班表。</p>'}
{f'<div class="stop"><b>今天先不要帶，等獸醫看過：</b>{"、".join(stop)}</div>' if stop else ''}
<footer>手寫的請在恢復連線後補進 App。看到血便、一直吐、精神不振，不要等補登，馬上當面告訴帶班者。<br>{DISCLAIMER}</footer>
</body></html>"""


def _block(db: Session, dog: Animal, who: str, r: WalkRecord | None, w: Walk | None, names: dict[int, str]) -> str:
    cells = r.cells if r else {}
    out, back = (r.out_at, r.back_at) if r else (w.out_at, w.back_at) if w else (None, None)
    tz = seed.demo_now().tzinfo

    def at(t) -> str:
        return f"{t.astimezone(tz):%H:%M}" if t else '<span class="line">&nbsp;</span>'

    def options(f: dict) -> str:
        c = cells.get(f["code"], walk_form.cell([]))
        res = []
        for o in f["options"]:
            on = o["code"] in c["codes"]
            extra = ""
            if o.get("with_dog"):
                extra = f"，跟 {escape(names[c['with_id']])}" if c["with_id"] in names else "，跟：＿＿＿＿"
            res.append(f'<span class="o{" on" if on else ""}">{"☑" if on else "☐"} {escape(o["label"])}{extra}</span>')
        return "".join(res)

    care = "；".join([*([dog.note] if dog.note else []), *(n.text for n in care_notes(db, dog.id))]) or "還沒有特別的紀錄"
    rows = "".join(f"<tr><td>{escape(f['label'])}</td><td>{options(f)}</td></tr>" for f in walk_form.fields())
    sign = f"{escape(who)}（App 確認 {at(r.confirmed_at)}）" if r else '<span class="line">&nbsp;</span>'
    note = escape(r.note) if r and r.note else "" if r else '<span class="line" style="min-width:22em">&nbsp;</span>'
    return f"""<section>
<div class="who"><b>{escape(dog.name)}</b><span>{escape(dog.cage)} 籠</span><span>{escape(dog.shelter_no)}</span><span>{escape(dog.coat)}</span><span>{escape(who)}帶</span></div>
<div class="care"><b>個性與注意事項</b>　{escape(care)}</div>
<table><tr><td>時間</td><td>出籠 {at(out)}　　回籠 {at(back)}</td></tr>{rows}</table>
<div class="sign"><span><b>備註</b>　{note}</span><span><b>志工簽名</b>　{sign}</span></div>
</section>"""
