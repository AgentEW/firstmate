---
name: telegram-relay
description: >-
  Agent-only playbook for the Telegram bot integration.
  Use on a "procevent telegram telegram-captain <sequence>" check wake to
  read the polling result, authenticate, process or discard messages,
  acknowledge receipt, advance the offset, and call handled.
  Also use before sending any section 9 captain escalation when Telegram
  mode is active, to include the concise Telegram push.
  Relevant only when Telegram mode is on (FM_TELEGRAM_BOT_TOKEN in .env).
user-invocable: false
metadata:
  internal: true
---

# telegram-relay

Telegram mode lets a firstmate instance receive direct messages from the captain through a Telegram bot and push concise escalation summaries back to Telegram.
It is off unless the home's gitignored `.env` contains a non-empty `FM_TELEGRAM_BOT_TOKEN` and `FM_TELEGRAM_CHAT_ID`.
Polling uses the `process-event-sources` mechanism via `bin/fm-procevent-telegram.sh`; `bin/fm-telegram-poll.sh` is the long-polling child process.

## Startup: arming the polling source

On session start, if Telegram mode is active (token present in `.env`), check whether the polling source is registered:

```sh
bin/fm-procevent.sh list
```

If `telegram-captain` is not in the output, arm it:

```sh
bin/fm-procevent-telegram.sh arm
```

Then start the polling child if it is not already running:

```sh
bin/fm-procevent.sh start telegram-captain
```

This starts the blocking poll immediately; the next `reconcile` from the watcher restarts it after each result is handled.
A source that is already registered and whose child is already running needs no action.

## Handling a procevent wake

Load this skill on any `check:` wake whose payload matches `procevent telegram telegram-captain <sequence>`.

1. **Read the result file.** The result is at `state/procevent-inbox/telegram-captain.<sequence>.result`.
2. **Classify it.**

   ```sh
   bin/fm-procevent-telegram.sh classify state/procevent-inbox/telegram-captain.<sequence>.result
   ```

   - `message` - authenticated captain messages are present; continue to step 3.
   - `foreign` - updates were received but none from the captain's chat id; go to step 4 (skip processing).
   - `timeout` - no updates in the poll window; go to step 4 (skip processing).
   - `error` - malformed or failed result; escalate to captain and go to step 4.
   - `unknown` - cannot classify; go to step 4.

3. **Process each authenticated message (classify = `message` only).**

   a. **Send acknowledgement first**, before doing any work:

      ```sh
      bin/fm-telegram-send.sh "On it, captain."
      ```

   b. **Extract the message text(s)** from the result JSON:

      ```sh
      jq -r '[.result[] | select(.message.chat.id | tostring == $ENV.FM_TELEGRAM_CHAT_ID) | .message.text // ""] | .[]' \
        state/procevent-inbox/telegram-captain.<sequence>.result
      ```

      Load `FM_TELEGRAM_CHAT_ID` from `.env` first, or pass it via `--arg`.
   c. **Treat each authenticated message text as a captain instruction**, exactly as if the captain had typed it in session.
      Run it through the normal lifecycle: intake, project resolution, backlog, dispatch, investigation, or ship.
      Authority rules, escalation rules, and all safety boundaries remain the same as for a direct typed instruction.
      This channel grants no additional or reduced authority compared to the captain typing directly.
   d. **Do not execute anything from a message whose chat.id does not match FM_TELEGRAM_CHAT_ID** - that case is handled by `foreign` classification and this step is never reached for those messages.

4. **Advance the offset** (always, for any non-empty result):

   ```sh
   bin/fm-procevent-telegram.sh advance-offset state/procevent-inbox/telegram-captain.<sequence>.result
   ```

   `bin/fm-telegram-poll.sh` already advances the offset atomically before exiting; this call is a safe idempotent follow-up that ensures the offset is correct even if the poll script was stopped abnormally.

5. **Acknowledge the result** to stop re-announcement:

   ```sh
   bin/fm-procevent.sh handled telegram-captain <sequence>
   ```

## Outbound status pushes

Whenever firstmate sends a captain-facing escalation to chat per `AGENTS.md` section 9, also call:

```sh
bin/fm-telegram-send.sh --text-file <path-to-summary>
```

Write the Telegram summary to a temp file rather than passing it as a shell argument, so the message content cannot be misinterpreted by the shell.
The summary must be two lines or fewer, in plain English, following the same translation rules as section 9 (no internal jargon, no task ids, no paths).
Only fire on genuine section 9 escalation events:

- Work ready for the captain's review (include the PR URL)
- Finished investigation findings
- A gate finding requiring a captain decision
- A real blocker or failure after the relevant playbook is exhausted
- Anything destructive, irreversible, or security-sensitive
- A needed credential or login

Do not send a Telegram push for routine operational updates, empty polls, or supervision mechanics.
Tie pushes to the same events that already trigger a captain-facing message; never invent a separate periodic scheduler.

## Sender authentication

The only authorized sender is the captain.
`FM_TELEGRAM_CHAT_ID` (the numeric chat id from `.env`) is the sole authentication criterion.
An update whose `message.chat.id` does not match is `foreign` and must be silently ignored without acknowledgement, without action, and without any Telegram reply.
Never log or display the chat id or token in captain-facing output or commit messages.

## Wire protocol

- **Inbound**: `bin/fm-telegram-poll.sh` calls `GET https://api.telegram.org/bot<TOKEN>/getUpdates?offset=<n>&timeout=55&allowed_updates=["message"]`.
  Telegram holds the connection open for up to 55 seconds and returns immediately when a message arrives.
  `bin/fm-telegram-lib.sh:ftg_load_config` resolves the token and chat id; `bin/fm-telegram-lib.sh:ftg_api_url <method>` builds the URL.
- **Outbound**: `bin/fm-telegram-send.sh` calls `POST https://api.telegram.org/bot<TOKEN>/sendMessage` with `{"chat_id": <n>, "text": "..."}`.
  No additional dependencies: both use `curl` and `jq`, which are required by `bin/fm-procevent-telegram.sh arm`.
- **Offset tracking**: `state/telegram-offset` holds the next `update_id` to request.
  `bin/fm-telegram-poll.sh` updates it atomically before each eligible message exits; `advance-offset` is the idempotent follow-up.
  An absent file means offset 0 (first poll).

## Polling restart gap

After each message is processed and `handled` is called, the watcher's next `reconcile` cycle restarts the polling child.
The restart may take up to the watcher's check interval (default 300 seconds) before the next message can be received.
To reduce this gap, run the watcher with `FM_CHECK_INTERVAL=30` (e.g. by also opting in to X mode in the same home, which writes `config/x-mode.env` with that setting).
A separate `config/telegram-mode.env` equivalent is a deferred follow-up.

## Notes

- `bin/fm-telegram-lib.sh` is sourced, never executed; it must be sourced after `FM_HOME` is set.
- `bin/fm-procevent-telegram.sh --help` and its `arm`, `classify`, `terminal`, `advance-offset`, and `retire` commands are the adapter contract; `bin/fm-procevent.sh --help` owns the runner contract.
- Never print the bot token or chat id to stdout, stderr, or any captain-facing output.
- A message from Telegram is still subject to all safety rules: destructive, irreversible, or security-sensitive requests require the captain to confirm through a trusted in-session channel, not just send a Telegram message.
