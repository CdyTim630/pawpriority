#!/bin/sh
# 把剪貼簿裡的金鑰存進 .env。不會顯示金鑰內容。由使用者自己執行。
# 用法：tools/set_ai_key.sh gemini   或   tools/set_ai_key.sh groq
set -eu
case ${1:-} in
  gemini) name=GEMINI_API_KEY ;;
  groq) name=GROQ_API_KEY ;;
  *) echo "用法：tools/set_ai_key.sh gemini 或 groq"; exit 1 ;;
esac
root=$(cd "$(dirname "$0")/.." && pwd)
key=$(pbpaste | tr -d '\r\n')
case $key in
  ''|*[!A-Za-z0-9._-]*) echo "剪貼簿裡的內容不像金鑰，請重新複製後再試。"; exit 1 ;;
esac
if [ "${#key}" -lt 30 ]; then echo "剪貼簿裡的內容太短，不像金鑰，請重新複製後再試。"; exit 1; fi
case $1:$key in
  groq:gsk_*) ;;
  groq:*) echo "Groq 的金鑰是 gsk_ 開頭，剪貼簿裡的不是。請重新複製後再試。"; exit 1 ;;
  gemini:gsk_*) echo "剪貼簿裡的是 Groq 金鑰，不是 Gemini。"; exit 1 ;;
esac
umask 077
[ -f "$root/.env" ] || cp "$root/.env.example" "$root/.env"
tmp=$(mktemp "$root/.env.XXXXXX")
grep -v "^$name=" "$root/.env" > "$tmp" || true
printf '%s=%s\n' "$name" "$key" >> "$tmp"
mv "$tmp" "$root/.env"
chmod 600 "$root/.env"
echo "$name 已存進 .env（內容不顯示）。"
