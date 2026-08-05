#!/usr/bin/env bash
# Send a plain-text message to the captain's Telegram chat.
#
# Usage:
#   fm-telegram-send.sh <text>
#   fm-telegram-send.sh --text-file <path>
#
# Reads FM_TELEGRAM_BOT_TOKEN and FM_TELEGRAM_CHAT_ID from the home's
# .env (or the environment).
# Hard no-op when the token is absent.
# The message text is passed to the API via a JSON payload file, never via
# shell interpolation, so message content can never break the curl command.
# Exits 0 on success or when Telegram mode is inactive.
# Exits 1 on a hard configuration or API error.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"

# shellcheck source=bin/fm-telegram-lib.sh
. "$SCRIPT_DIR/fm-telegram-lib.sh"

die() { printf 'error: %s\n' "$1" >&2; exit 1; }
usage() {
  printf 'Usage: fm-telegram-send.sh <text>\n'
  printf '       fm-telegram-send.sh --text-file <path>\n'
  exit 2
}

TEXT=""
TEXT_FILE=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --text-file)
      [ -n "${2-}" ] || usage
      TEXT_FILE=$2
      shift 2
      ;;
    --*)
      usage
      ;;
    *)
      [ -z "$TEXT" ] || usage
      TEXT=$1
      shift
      ;;
  esac
done

[ -n "$TEXT" ] || [ -n "$TEXT_FILE" ] || usage

ftg_load_config
# Hard no-op when Telegram mode is off.
[ -n "$FTG_TOKEN"   ] || exit 0
[ -n "$FTG_CHAT_ID" ] || exit 0

command -v curl >/dev/null 2>&1 || die "curl is required"
command -v jq   >/dev/null 2>&1 || die "jq is required"

if [ -n "$TEXT_FILE" ]; then
  [ -f "$TEXT_FILE" ] || die "text file does not exist: $TEXT_FILE"
  TEXT=$(cat "$TEXT_FILE") || die "cannot read text file: $TEXT_FILE"
fi
[ -n "$TEXT" ] || exit 0

PAYLOAD_FILE=$(mktemp "${TMPDIR:-/tmp}/fm-tg-send.XXXXXX") || die "cannot create temp file"
trap 'rm -f "$PAYLOAD_FILE"' EXIT

# Build the JSON payload via jq so message text is never shell-interpolated.
# chat_id is passed as a number (Telegram requires Integer or @username string).
jq -cn --arg chat_id "$FTG_CHAT_ID" --arg text "$TEXT" \
  '{chat_id: ($chat_id | tonumber), text: $text}' \
  > "$PAYLOAD_FILE" || die "failed to build request payload"

code=$(curl -s --max-time 10 \
  -o /dev/null -w '%{http_code}' \
  -H 'Content-Type: application/json' \
  --data-binary "@$PAYLOAD_FILE" \
  "$(ftg_api_url sendMessage)" \
  2>/dev/null) || code=""

case "${code:-}" in
  2[0-9][0-9]) ;;
  "") die "curl failed when calling sendMessage" ;;
  *)  die "sendMessage returned HTTP ${code}" ;;
esac
