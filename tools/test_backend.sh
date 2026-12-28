#!/bin/sh
# 後端測試分三份同時跑，各用一個測試資料庫。新增的測試檔會自動算進第三份。
cd "$(dirname "$0")/../backend" || exit 1
a="tests/test_schedule.py tests/test_basis.py"
b="tests/test_questions.py tests/test_reports.py"
skip=""
for f in $a $b; do skip="$skip --ignore=$f"; done
logs=$(mktemp -d)
PAW_TEST_DB=paw_test_2 uv run pytest -q $a >"$logs/a" 2>&1 & pa=$!
PAW_TEST_DB=paw_test_3 uv run pytest -q $b >"$logs/b" 2>&1 & pb=$!
fail=0
uv run pytest -q tests $skip || fail=1
wait $pa || fail=1
wait $pb || fail=1
cat "$logs/a" "$logs/b"
rm -f "$logs/a" "$logs/b"; rmdir "$logs"
exit $fail
