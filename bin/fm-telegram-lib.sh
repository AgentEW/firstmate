#!/usr/bin/env bash
# Shared config resolution for the Telegram bot integration.
# Telegram mode is opt-in: a user places a non-empty FM_TELEGRAM_BOT_TOKEN
# in the firstmate home's .env.
# FM_TELEGRAM_CHAT_ID must also be set to the captain's numeric chat id.
# Without the token this library is a pure no-op (ftg_load_config sets
# FTG_TOKEN="").
#
# This file is sourced, never executed.
# It defines:
#   ftg_env_get <key> <file>   - read one KEY=VALUE from a .env-style file
#   ftg_load_config            - resolve FTG_TOKEN, FTG_CHAT_ID
#   ftg_api_url <method>       - print the full Bot API endpoint URL
# Callers must have FM_HOME set before calling ftg_load_config.

# Read the value of KEY from a .env-style file: last assignment wins; tolerates
# a leading "export ", surrounding whitespace, and one layer of matching single
# or double quotes.
# Prints nothing (and succeeds) when the file or key is absent.
ftg_env_get() {
  local key=$1 file=$2 line val
  [ -f "$file" ] || return 0
  line=$(grep -E "^[[:space:]]*(export[[:space:]]+)?${key}=" "$file" 2>/dev/null | tail -n1) || return 0
  [ -n "$line" ] || return 0
  val=${line#*=}
  val=${val#"${val%%[![:space:]]*}"}
  val=${val%"${val##*[![:space:]]}"}
  case "$val" in
    \"*\") val=${val#\"}; val=${val%\"} ;;
    \'*\') val=${val#\'}; val=${val%\'} ;;
  esac
  printf '%s' "$val"
}

# Resolve FTG_TOKEN (required), FTG_CHAT_ID (required for authentication).
# Sets FTG_TOKEN="" when the token is absent so callers can use it as a hard
# no-op gate.
# An explicit environment variable always wins over .env.
ftg_load_config() {
  local env_file="${FTG_ENV_FILE:-$FM_HOME/.env}"
  if [ -n "${FM_TELEGRAM_BOT_TOKEN+x}" ]; then
    FTG_TOKEN=${FM_TELEGRAM_BOT_TOKEN-}
  else
    FTG_TOKEN=$(ftg_env_get FM_TELEGRAM_BOT_TOKEN "$env_file")
  fi
  if [ -n "${FM_TELEGRAM_CHAT_ID+x}" ]; then
    FTG_CHAT_ID=${FM_TELEGRAM_CHAT_ID-}
  else
    FTG_CHAT_ID=$(ftg_env_get FM_TELEGRAM_CHAT_ID "$env_file")
  fi
}

# Print the full Telegram Bot API URL for <method>.
# Requires ftg_load_config to have run (FTG_TOKEN must be set).
ftg_api_url() {
  local method=$1
  printf 'https://api.telegram.org/bot%s/%s' "$FTG_TOKEN" "$method"
}
