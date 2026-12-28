"""收容編號：入所日期（民國）－性別－當天第幾隻，例如 1150622-F-001。

全國公告的中和動物之家用「所碼＋民國日期＋三位流水號」，例如 AAAEG1151210001。這裡拿掉所碼（只有一個收容所，
也避免和真的狗撞號），加上性別。這是示範格式。各收容所的格式不一樣，要換成正式格式時只改這個檔案，畫面不用動。
"""
from datetime import date

SEX = {"M": "公", "F": "母"}


def make(intake: date, sex: str, nth: int) -> str:
    return f"{intake.year - 1911:03d}{intake:%m%d}-{sex}-{nth:03d}"


def parts(no: str) -> list[tuple[str, str]]:
    """拆開給身分卡用：（編號的一段, 意思）。"""
    day, sex, nth = no.split("-")
    return [(day, f"{int(day[:3])} 年 {int(day[3:5])} 月 {int(day[5:])} 日入所"), (sex, SEX[sex]), (nth, f"那天第 {int(nth)} 隻")]
