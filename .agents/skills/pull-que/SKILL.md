---
name: pull-que
description: Pull and triage the whiteboard comment change queue. Shows pending TEXT_CHANGE and LAYOUT_CHANGE items; captain approves or rejects by number; approved TEXT_CHANGEs auto-dispatch a crewmate; approved LAYOUT_CHANGEs are queued as ship tasks. Invoke when captain runs /pull-que.
user-invocable: true
metadata:
  internal: true
---

# pull-que

Review the whiteboard comment classification queue and act on captain approvals.

## Setup (first use only)

The skill reads the API URL from `projects/whiteboard/index.html` and the API key from `config/whiteboard-api-key` (a plain text file containing only the key value, gitignored).

If `config/whiteboard-api-key` does not exist, ask the captain to create it:
```
echo "YOUR_API_KEY" > config/whiteboard-api-key
```

Then re-run `/pull-que`.

## What it does

### 1. Read API config

```bash
API_URL=$(grep -o "const API *= *'[^']*'" projects/whiteboard/index.html | sed "s/^[^']*'//;s/'.*//")
API_KEY=$(cat config/whiteboard-api-key 2>/dev/null | tr -d '[:space:]')
```

If `API_URL` is empty, tell the captain the URL could not be found in `projects/whiteboard/index.html`.
If `API_KEY` is empty, prompt the captain to create `config/whiteboard-api-key` per the Setup section.

### 2. Fetch the queue

Fetch both status groups in one step:

```bash
PENDING=$(curl -sf -H "x-api-key: $API_KEY" "$API_URL/changes?status=pending")
REVIEW=$(curl -sf -H "x-api-key: $API_KEY" "$API_URL/changes?status=needs-review")
```

If both return empty arrays, tell the captain: "Queue is clear — nothing pending."
If a curl call fails (non-zero exit or non-JSON body), report the failure and stop.

### 3. Present the numbered list

Group items: TEXT_CHANGE (pending) first, then LAYOUT_CHANGE and OTHER (needs-review).

Format each item as:
```
[N] TEXT CHANGE  — "<scope>"
    Author: <author> · Page: <pageLabel> · Confidence: <confidence>%
    Comment: "<text>"

[N] LAYOUT REVIEW — "<scope>"
    Author: <author> · Page: <pageLabel> · Confidence: <confidence>%
    Comment: "<text>"
```

Show a header line like: `Change queue — 3 pending, 2 needs-review` before the list.
If a section is empty, omit it with a one-line note: `No TEXT_CHANGE items pending.`

Keep the confidence as a percentage (multiply by 100, round to 0 decimal places).

### 4. Prompt the captain

After showing the list, ask:
> Which items do you want to approve or reject? E.g. "approve 1 3", "approve all text", "reject 2", or "reject all".

Valid command forms:
- `approve N [N ...]` — approve specific item numbers
- `approve all` / `approve all text` / `approve all layout` — approve by category
- `reject N [N ...]` — reject specific item numbers
- `reject all` — reject all shown items
- `skip` or no reply — exit without changes

### 5. Apply decisions

For each approved item:
1. PATCH its status to `approved`:
   ```bash
   curl -sf -X PATCH -H "x-api-key: $API_KEY" -H "Content-Type: application/json" \
     -d '{"status":"approved"}' "$API_URL/changes/<id>"
   ```

2. For **TEXT_CHANGE** items: dispatch a crewmate immediately.
   - Resolve the crewmate harness with `bin/fm-harness.sh crew`.
   - Generate a task id: `text-<N>-<random 3-char suffix>`.
   - Scaffold the brief with `bin/fm-brief.sh <id> whiteboard`.
   - Edit the `{TASK}` placeholder in `data/<id>/brief.md` with:
     ```
     Apply a text change to projects/whiteboard/index.html based on this comment:

     Scope: <scope>
     Original comment: "<text>"
     Page: <pageLabel>

     Find the relevant text in index.html and apply the change exactly as described in the scope.
     Prefer targeted regex or string replacement; do not restructure surrounding HTML.
     After changing, confirm the old text is gone and the new text is present.
     ```
   - Spawn with `bin/fm-spawn.sh <id> whiteboard`.
   - Add to backlog with `tasks-axi add <id> "text change: <scope>" --kind ship --repo whiteboard --start`.
   - After dispatching, update the change item status to `applied` once the crewmate reports `done`:
     ```bash
     curl -sf -X PATCH -H "x-api-key: $API_KEY" -H "Content-Type: application/json" \
       -d '{"status":"applied"}' "$API_URL/changes/<id>"
     ```
     This PATCH happens when the crewmate finishes, not immediately. Firstmate tracks it through normal supervision.

3. For **LAYOUT_CHANGE** or **OTHER** items: queue as a ship task (do not dispatch immediately).
   - Generate a task id: `layout-<N>-<random 3-char suffix>`.
   - Add to backlog as queued: `tasks-axi add <id> "layout/review: <scope>" --kind ship --repo whiteboard`.
   - Tell the captain: "Added [N] to the backlog as a ship task — you'll need to approve the brief before I dispatch."

For each rejected item:
1. PATCH its status to `rejected`:
   ```bash
   curl -sf -X PATCH -H "x-api-key: $API_KEY" -H "Content-Type: application/json" \
     -d '{"status":"rejected"}' "$API_URL/changes/<id>"
   ```

### 6. Summary

After applying all decisions, print a compact summary:
```
Done. Dispatched 2 text-change tasks · Queued 1 layout task · Rejected 1
```

If dispatch profiles are active (`config/crew-dispatch.json` exists), consult them before spawning any crewmate and pass `--harness <chosen>` to `bin/fm-spawn.sh`.
