---
name: telegram-relay
description: >-
  Agent-only playbook for Telegram outbound pushes.
  Load before sending any section 9 captain escalation when Telegram
  mode is active, to include the concise Telegram push.
  Relevant only when Telegram mode is on (FM_TELEGRAM_BOT_TOKEN in .env).
user-invocable: false
metadata:
  internal: true
---

# telegram-relay

Telegram mode pushes concise escalation summaries to the captain's Telegram chat.
It is off unless the home's gitignored `.env` contains a non-empty `FM_TELEGRAM_BOT_TOKEN` and `FM_TELEGRAM_CHAT_ID`.
Inbound Telegram messages are not processed; this is a one-way notification channel.

## Outbound status pushes

Whenever firstmate sends a captain-facing escalation to chat per `AGENTS.md` section 9, also call:

```sh
bin/fm-telegram-send.sh "First line: what happened.\nSecond line: what the captain needs to do, if anything."
```

The summary must be two lines or fewer, in plain English, following the same translation rules as section 9 (no internal jargon, no task ids, no paths).

Load `FM_HOME` and `FM_STATE_OVERRIDE` before calling, or ensure they are set in the environment.

Only fire on genuine section 9 escalation events and explicitly requested task completions:

- Work ready for the captain's review (include the PR URL)
- Finished investigation findings
- A gate finding requiring a captain decision
- A real blocker or failure after the relevant playbook is exhausted
- Anything destructive, irreversible, or security-sensitive
- A needed credential or login
- Any explicitly requested task that has just completed (push, merge, deploy, file copy, or other concrete deliverable the captain asked for)

The test is: "would the captain want a phone notification for this?" If yes, send; if it is routine internal progress the captain did not ask about, do not send.
Do not send for routine operational updates, empty polls, or supervision mechanics.
Tie pushes to the same events that already trigger a captain-facing message; never invent a separate periodic scheduler.

## Wire protocol

- **Outbound**: `bin/fm-telegram-send.sh` calls `POST https://api.telegram.org/bot<TOKEN>/sendMessage`.
  `bin/fm-telegram-lib.sh:ftg_load_config` resolves the token and chat id; `bin/fm-telegram-lib.sh:ftg_api_url <method>` builds the URL.
  Dependencies: `curl` and `jq`.

## Notes

- `bin/fm-telegram-lib.sh` is sourced, never executed; it must be sourced after `FM_HOME` is set.
- Never print the bot token or chat id to stdout, stderr, or any captain-facing output.
- `FM_TELEGRAM_CHAT_ID` is the sole recipient; never send to any other chat id.
