#!/usr/bin/env bash
# Telegram adapter for the generic process-to-event runner.
#
# Usage:
#   fm-procevent-telegram.sh arm
#   fm-procevent-telegram.sh classify <result-file>
#   fm-procevent-telegram.sh terminal <result-file>
#   fm-procevent-telegram.sh advance-offset <result-file>
#   fm-procevent-telegram.sh retire
#   fm-procevent-telegram.sh source-id
#
# arm            Validate credentials, then register the long-polling
#                process with bin/fm-procevent.sh (source id: telegram-captain).
#                Requires FM_TELEGRAM_BOT_TOKEN and FM_TELEGRAM_CHAT_ID in
#                $FM_HOME/.env.
# classify       Print the lifecycle state of a captured result:
#                  message  - result contains authenticated captain messages
#                  foreign  - result has updates but none from the captain
#                  timeout  - empty result (no updates in the poll window)
#                  error    - malformed or failed result
#                  unknown  - cannot determine
# terminal       Always exits 1: Telegram polling never ends on its own.
#                The runner retires the source only on explicit retire.
# advance-offset Update $STATE/telegram-offset to max(update_id)+1 from the
#                result file so the next poll starts past processed updates.
#                bin/fm-telegram-poll.sh already advances the offset before
#                exiting; this command is a safe idempotent follow-up for
#                firstmate's handling step.
# retire         Stop the running poll and retire the source registration.
# source-id      Print the canonical source id: telegram-captain.
#
# Sender authentication (classify and advance-offset):
#   Only updates whose message.chat.id matches FM_TELEGRAM_CHAT_ID are
#   classified as "message".
#   Updates from any other chat id are classified as "foreign" and must never
#   be acted on.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"

# shellcheck source=bin/fm-telegram-lib.sh
. "$SCRIPT_DIR/fm-telegram-lib.sh"

TELEGRAM_SOURCE_ID="telegram-captain"

die() { printf 'error: %s\n' "$1" >&2; exit 1; }
usage() { sed -n '2,38p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2; }

cmd_source_id() {
  printf '%s\n' "$TELEGRAM_SOURCE_ID"
}

cmd_arm() {
  ftg_load_config
  [ -n "$FTG_TOKEN"   ] || die "FM_TELEGRAM_BOT_TOKEN is not set in $FM_HOME/.env"
  [ -n "$FTG_CHAT_ID" ] || die "FM_TELEGRAM_CHAT_ID is not set in $FM_HOME/.env"
  command -v curl >/dev/null 2>&1 || die "curl is required for Telegram polling"
  command -v jq   >/dev/null 2>&1 || die "jq is required for Telegram polling"
  "$SCRIPT_DIR/fm-procevent.sh" register telegram "$TELEGRAM_SOURCE_ID" \
    -- "$SCRIPT_DIR/fm-telegram-poll.sh" || exit 1
  printf 'armed: %s\n' "$TELEGRAM_SOURCE_ID"
}

cmd_classify() {
  local result_file=${1-}
  [ -n "$result_file" ] || usage
  if [ ! -f "$result_file" ] || [ ! -s "$result_file" ]; then
    printf 'timeout\n'
    return 0
  fi
  local ok count
  ok=$(jq -r '.ok // "false"' "$result_file" 2>/dev/null) || ok="false"
  if [ "$ok" != "true" ]; then
    printf 'error\n'
    return 0
  fi
  count=$(jq -r '.result | length' "$result_file" 2>/dev/null) || count=""
  case "${count:-0}" in
    ''|0) printf 'timeout\n'; return 0 ;;
  esac

  ftg_load_config
  if [ -n "$FTG_CHAT_ID" ]; then
    local auth_count
    auth_count=$(jq -r --arg cid "$FTG_CHAT_ID" \
      '[.result[] | select(.message.chat.id | tostring == $cid)] | length' \
      "$result_file" 2>/dev/null) || auth_count=""
    case "${auth_count:-0}" in
      ''|0) printf 'foreign\n' ;;
      *)    printf 'message\n' ;;
    esac
  else
    # No chat id configured: cannot authenticate; classify conservatively.
    printf 'foreign\n'
  fi
}

cmd_terminal() {
  # Telegram polling never ends on its own; return 1 to keep the source armed.
  return 1
}

cmd_advance_offset() {
  local result_file=${1-}
  [ -n "$result_file" ] || usage
  [ -f "$result_file" ] || return 0
  local max_id
  max_id=$(jq -r '[.result[].update_id] | max | if . == null then "" else (. + 1 | tostring) end' \
    "$result_file" 2>/dev/null) || max_id=""
  case "${max_id:-}" in
    ''|*[!0-9]*) return 0 ;;
  esac
  local tmp
  tmp=$(mktemp "${STATE}/telegram-offset.XXXXXX") || return 1
  printf '%s\n' "$max_id" > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$STATE/telegram-offset" 2>/dev/null || { rm -f "$tmp"; return 1; }
}

cmd_retire() {
  "$SCRIPT_DIR/fm-procevent.sh" retire "$TELEGRAM_SOURCE_ID" || true
}

case "${1-}" in
  arm)            cmd_arm ;;
  classify)       cmd_classify "${2-}" ;;
  terminal)       cmd_terminal ;;
  advance-offset) cmd_advance_offset "${2-}" ;;
  retire)         cmd_retire ;;
  source-id)      cmd_source_id ;;
  *)              usage ;;
esac
