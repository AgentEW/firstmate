#!/usr/bin/env bash
# Long-polling command for the Telegram bot integration.
#
# Runs as a supervised background process registered under
# bin/fm-procevent.sh (adapter: telegram, source id: telegram-captain).
# Loops over Telegram's getUpdates long-poll endpoint (timeout controlled by
# FM_TELEGRAM_POLL_TIMEOUT, default 55s) until a message from the
# authenticated captain chat id arrives, then outputs the full getUpdates
# JSON response to stdout and exits 0 so the runner can capture and publish
# it as a procevent result.
#
# Hard no-op when FM_TELEGRAM_BOT_TOKEN is absent from .env: exits 0 with no
# output immediately so an accidental invocation never stalls.
# Also exits 0 on clean no-token-changed shutdown.
# Exits 1 on permanent errors (invalid token, missing dependencies).
#
# Offset tracking:
#   $STATE/telegram-offset records the next update_id to request from
#   Telegram.
#   Absence means 0.
#   After each non-empty getUpdates response, this file is updated to
#   max(update_id)+1 BEFORE testing for authenticated messages, so the next
#   invocation always starts past already-seen updates regardless of whether
#   any were acted on.
#
# Sender authentication:
#   Messages whose chat.id does not match FM_TELEGRAM_CHAT_ID are silently
#   ignored (offset advanced, loop continues).
#   A stderr line is printed for foreign messages, but they never appear in
#   the captured output.
#
# Config (home .env or environment): FM_TELEGRAM_BOT_TOKEN (required),
# FM_TELEGRAM_CHAT_ID (required for authentication).
# FM_TELEGRAM_POLL_TIMEOUT overrides the long-poll seconds (default 55).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"

# shellcheck source=bin/fm-telegram-lib.sh
. "$SCRIPT_DIR/fm-telegram-lib.sh"

ftg_load_config
# Hard no-op when Telegram mode is off; exit 1 if token is set but chat id is missing.
[ -n "$FTG_TOKEN"   ] || exit 0
[ -n "$FTG_CHAT_ID" ] || { printf 'fm-telegram-poll: FM_TELEGRAM_CHAT_ID is required\n' >&2; exit 1; }

POLL_TIMEOUT=${FM_TELEGRAM_POLL_TIMEOUT:-55}
OFFSET_FILE="$STATE/telegram-offset"
MAX_ERRORS=5
BACKOFF_SECS=5

read_offset() {
  local raw
  raw=$(cat "$OFFSET_FILE" 2>/dev/null) || true
  case "${raw:-}" in
    ''|*[!0-9]*) printf '0' ;;
    *) printf '%s' "$raw" ;;
  esac
}

write_offset() {
  local n=$1 tmp
  tmp=$(mktemp "${OFFSET_FILE}.XXXXXX") || return 1
  printf '%s\n' "$n" > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$OFFSET_FILE" 2>/dev/null || { rm -f "$tmp"; return 1; }
}

command -v curl >/dev/null 2>&1 || { printf 'fm-telegram-poll: missing curl\n' >&2; exit 1; }
command -v jq   >/dev/null 2>&1 || { printf 'fm-telegram-poll: missing jq\n' >&2; exit 1; }

BODY_FILE=$(mktemp "${TMPDIR:-/tmp}/fm-tg-poll.XXXXXX") || exit 1
trap 'rm -f "$BODY_FILE"' EXIT

error_count=0

while true; do
  offset=$(read_offset)
  # The token is embedded in the URL; -s suppresses curl's stderr output so
  # the token is never written to logs or the terminal.
  code=$(curl -s --max-time "$((POLL_TIMEOUT + 5))" \
    -o "$BODY_FILE" -w '%{http_code}' \
    "$(ftg_api_url "getUpdates?offset=${offset}&timeout=${POLL_TIMEOUT}&allowed_updates=%5B%22message%22%5D")" \
    2>/dev/null) || code=""

  case "${code:-}" in
    "")
      error_count=$((error_count + 1))
      if [ "$error_count" -ge "$MAX_ERRORS" ]; then
        printf 'fm-telegram-poll: too many consecutive network errors\n' >&2
        exit 1
      fi
      sleep "$BACKOFF_SECS"
      continue
      ;;
    401)
      printf 'fm-telegram-poll: invalid bot token (HTTP 401)\n' >&2
      exit 1
      ;;
    2[0-9][0-9])
      error_count=0
      ;;
    *)
      error_count=$((error_count + 1))
      if [ "$error_count" -ge "$MAX_ERRORS" ]; then
        printf 'fm-telegram-poll: too many HTTP errors (%s)\n' "$code" >&2
        exit 1
      fi
      sleep "$BACKOFF_SECS"
      continue
      ;;
  esac

  ok=$(jq -r '.ok // "false"' "$BODY_FILE" 2>/dev/null) || ok="false"
  if [ "$ok" != "true" ]; then
    error_count=$((error_count + 1))
    if [ "$error_count" -ge "$MAX_ERRORS" ]; then
      printf 'fm-telegram-poll: too many API errors (ok=false)\n' >&2
      exit 1
    fi
    sleep "$BACKOFF_SECS"
    continue
  fi

  count=$(jq -r '.result | length' "$BODY_FILE" 2>/dev/null) || count=""
  case "${count:-0}" in
    ''|0) continue ;;
  esac

  # Advance the offset past all returned updates atomically so the next run
  # never re-processes them, regardless of whether they are from the captain.
  max_id=$(jq -r '[.result[].update_id] | max' "$BODY_FILE" 2>/dev/null) || max_id=""
  case "${max_id:-}" in
    ''|*[!0-9]*) ;;
    *) write_offset "$((max_id + 1))" || true ;;
  esac

  # Filter for messages from the authenticated captain chat id.
  if [ -n "$FTG_CHAT_ID" ]; then
    auth_count=$(jq -r --arg cid "$FTG_CHAT_ID" \
      '[.result[] | select(.message.chat.id | tostring == $cid)] | length' \
      "$BODY_FILE" 2>/dev/null) || auth_count=""
    foreign_count=$(jq -r --arg cid "$FTG_CHAT_ID" \
      '[.result[] | select(.message != null) | select(.message.chat.id | tostring != $cid)] | length' \
      "$BODY_FILE" 2>/dev/null) || foreign_count=""
    if [ "${foreign_count:-0}" != "0" ] && [ -n "${foreign_count:-}" ]; then
      printf 'fm-telegram-poll: ignoring %s message(s) from unrecognized sender(s)\n' \
        "$foreign_count" >&2
    fi
    case "${auth_count:-0}" in
      ''|0) continue ;;
    esac
  fi

  # At least one authenticated message found: output the full response and
  # exit so the runner captures and publishes it.
  cat "$BODY_FILE"
  exit 0
done
