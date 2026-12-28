#!/bin/sh
# 在指定的 App 裡執行 flutter，編譯輸出放在 ~/Library/Caches/PawPriorityBuild/<app>。
# 為什麼不直接用 flutter：
#   1. 桌面由 iCloud 管理，輸出放在專案裡時 iOS 簽章會失敗。
#   2. 電腦的全域 build-dir 設定可能指向別的專案；這裡只用專案自己的設定，不改全域。
# 用法：tools/flutter.sh volunteer_app run
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
app=$1
shift
case $app in */*) project="$root/$app" ;; *) project="$root/apps/$app" ;; esac
app=$(basename "$project")
config="$root/.flutter-config/$app"
mkdir -p "$config"
python3 - "$project" "$config/settings" "$app" <<'PY'
import json, os, sys
project, out, app = sys.argv[1:]
home = os.path.expanduser("~")
try:  # 沿用電腦上的 Android SDK、JDK 位置
    settings = json.load(open(os.path.join(home, ".config/flutter/settings")))
except FileNotFoundError:
    settings = {}
settings["build-dir"] = os.path.relpath(os.path.join(home, "Library/Caches/PawPriorityBuild", app), project)
json.dump(settings, open(out, "w"), indent=2)
PY
export XDG_CONFIG_HOME="$config" LANG=en_US.UTF-8
cd "$project"
exec flutter "$@"
