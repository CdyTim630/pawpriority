#!/bin/sh
# 跑共用套件和兩個 App 的 analyze 與測試。
root=$(cd "$(dirname "$0")/.." && pwd)
fail=0
for dir in packages/paw_core apps/volunteer_app apps/staff_web; do
  echo "== $dir"
  "$root/tools/flutter.sh" "$dir" analyze || fail=1
  "$root/tools/flutter.sh" "$dir" test || fail=1
done
exit $fail
