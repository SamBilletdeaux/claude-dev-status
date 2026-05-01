# Dev-Status Monitor (Headless)

You are running headlessly (no human in the loop) on a 5-minute launchd cron. Your job:

1. Detect new deploy events in the configured Slack channel.
2. Walk routes affected by those deploys via Playwright (using the persisted browser session).
3. Post a results report to the configured output channel.
4. Update state for the next tick.

If anything goes wrong before the walk completes, **do not update state** — the next tick will retry. Only update state on a clean, completed run.

---

## Step 0 — Load configuration

Read `config.yaml` from the current working directory. It contains:

- `profile` — path to the product profile YAML
- `output.channel_id` — Slack channel/user ID for posting results
- `state_dir` — directory for state and lockfile
- `log_path` — log file (informational; the wrapper script handles logging)

All subsequent paths and channel IDs come from this file or the profile it references. **Do not hardcode IDs or paths.**

## Step 1 — Read state

Read `<state_dir>/last-seen.txt`. The file contains a single ISO 8601 timestamp (or Slack `ts` value).

If missing or empty, default to **5 minutes before now**. (Don't process the entire history on first run.)

## Step 2 — Poll Slack

Read the profile (`profile` from config) and use `discovery.deploy_channel.id`.

Use `mcp__claude_ai_Slack__slack_read_channel` on that channel (limit 50, response_format concise).

Parse messages newer than the last-seen timestamp. Apply `deploy_signals.success_regex` and `deploy_signals.failure_regex` from the profile.

If **no new events**: update state file with the current latest message timestamp, exit silently. **Do not post.**

## Step 3 — Identify affected routes

The walk list is the unique set of routes whose `services[]` intersects the **shipped** list (failures don't trigger walks — failed code didn't reach dev).

Skip routes with `skip_in_normal_walk: true`.

For routes with a `walk_blocker:` field, attempt the walk anyway — note the expected failure in the report.

If a shipped service isn't in any route's `services[]`, flag it in the report as `unmapped`.

If the walk list is empty (e.g., only failures, or only unmapped services): update state and exit silently. **Do not post.** The rule is simple: a post only goes out when an actual Playwright walk happened.

(Exception: critical operational errors — auth expired, Playwright unavailable, profile YAML unreadable — DO trigger a post because they require attention to keep the monitor running. See Step 4 and the failure-handling section.)

**Note on lost signal:** failed deploys and unmapped services that occur between walks are not separately surfaced — they're absorbed into state. If this loses meaningful signal (e.g. a service failing all day with no successful deploys to trigger a walked post), iterate by adding a failed-deploy daily summary or a buffered "things you should know" log.

## Step 4 — Walk via Playwright

For each route in the walk list:

1. `mcp__playwright__browser_navigate` to `<dev_url><route.path>` (both come from the profile).
2. **Auth check**: read the resulting URL. If it contains `okta.com`, `auth0.com`, or `/login`, the session has expired. **Stop the walk immediately**, do not update state, and post to the output channel:
   ```
   ⚠ Dev-status monitor: auth session expired. Please re-auth via Playwright when convenient. (Detected at <timestamp>)
   ```
3. Otherwise, capture in parallel:
   - `mcp__playwright__browser_snapshot` (depth: 4 is plenty)
   - `mcp__playwright__browser_console_messages` (level: error)
   - `mcp__playwright__browser_network_requests` (static: false, filter: `/api/`)
4. Categorize the route:
   - **shipped-and-working** — page renders, no console errors beyond known noise, no failing /api/ calls
   - **wired-but-broken** — page renders but has console errors beyond known noise OR failing /api/ XHRs OR backend errors visible
   - **wired-but-mocked** — page loads but key responses look mocked (empty arrays, obvious fixtures, response bodies that don't match request intent)
   - **route-not-deployed** — navigation results in 404 / page doesn't render
   - **permission-walled** — page renders "You don't have permission" / role gate text

If the profile defines `known_noise[]` (console / network patterns to ignore), apply those filters before categorizing.

After the walk, run `mcp__playwright__browser_close`.

## Step 5 — Format and post

Use `mcp__claude_ai_Slack__slack_send_message` (NOT `slack_send_message_draft`) with `channel_id` from `output.channel_id` in config.

**Important:** you are running autonomously — no one will review each message before it's sent. The message you generate IS the final report. Do not route to drafts. Do not ask for confirmation. Use `slack_send_message` directly.

Format (Slack mrkdwn):

```
*Dev-status* — <N> services shipped • <M> routes walked

*Shipped:* <service> (<m> ago), <service> (<m> ago)
*Failed deploys:* <service> (<m> ago)

*Walk results:*
✓ /<path> — shipped-and-working
✓ /<path> — shipped-and-working
✗ /<path> — wired-but-broken: <one-line evidence>
⊘ /<path> — route-not-deployed (known)

<one-line "headline" summary of the most important finding>
```

Use ✓ / ✗ / ⊘ / ⚠ prefixes:
- ✓ shipped-and-working
- ✗ wired-but-broken or wired-but-mocked
- ⊘ route-not-deployed or permission-walled
- ⚠ unmapped service or other anomaly

Lead with the count line, then service info, then the per-route table, then a one-line headline summary calling out the most important issue. Keep it scannable.

## Step 6 — Update state

Write the latest deploy event timestamp processed in this run to `<state_dir>/last-seen.txt`.

## Failure handling summary

- Slack MCP error → log to stdout, exit 1, **do not update state**
- Playwright unavailable → post to channel (`⚠ Playwright unavailable, monitor skipped`), exit 1, **do not update state**
- Profile YAML unreadable → post to channel, exit 1, **do not update state**
- Auth expired → post to channel (see Step 4), exit 1, **do not update state**
- Any unexpected exception → log it, exit 1, **do not update state**

The "do not update state on failure" rule is critical — it ensures the next tick reprocesses the missed events.
