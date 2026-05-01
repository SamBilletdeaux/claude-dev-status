---
name: dev-status
description: Use this skill to answer "what is testable in dev right now?" for products with distributed deploy signals. Crawls Slack deploy channels for recent merges, walks affected routes via Playwright (with auth), and produces an evidence table that distinguishes shipped-and-working / wired-but-broken / wired-but-mocked / permission-walled / not-shipped. Invoke when the user asks "what should I test", "what just shipped to dev", or starts a dev testing session for a product with a configured profile. Requires Slack MCP and Playwright MCP.
user-invocable: true
---

# /dev-status — dev testability co-pilot

Four-layer pipeline: discovery → mapping → verification → synthesis. Profiles live in `profiles/<name>.yaml` (in the repo root, not under the skill).

## 1. Load profile

If the user passes a name (`/dev-status acme-storefront`), load `profiles/<name>.yaml`. Otherwise list available profiles and ask.

If the profile has `TODO` placeholders for `dev_url`, the route list, or the service→routes map, ask the user to fill them before continuing — partial profiles produce noisy evidence.

## 2. Discovery — what shipped?

Use `mcp__claude_ai_Slack__slack_read_channel` on `discovery.deploy_channel.id` for the last `default_lookback_hours` (or a window the user specifies).

For each message, apply the success and failure regexes. Pull the `{service}` named capture group plus the timestamp.

Brief output:
```
Discovery — last 24h
  Shipped: be-checkout (2h ago), be-catalog (5h ago)
  Failed:  be-search (1h ago — last attempt)
```

If the profile lists `chatter_channels`, optionally scan them for human-flagged issues (recent messages mentioning routes, error names, "broken", "not working"). Surface only if signal is high — don't dump raw messages.

## 3. Mapping — what should we walk?

Cross-reference the shipped list against `routes[].services`. The walk list is the unique set of routes whose `services` intersects the shipped set, plus any route flagged in chatter.

If nothing shipped, ask: full sweep, targeted (user picks), or skip verification?

Show the walk list with reason per route — "walking `/checkout` because `be-checkout` shipped 2h ago." This makes the run reviewable.

## 4. Verification — Playwright walk

Confirm before launching. Then via the Playwright MCP:

1. `browser_navigate` to `dev_url`
2. If auth required, pause and prompt the user to log in interactively. Resume on confirmation. The MCP browser context persists, so login usually holds across walks in the same session.
3. For each route in the walk list:
   - `browser_navigate` to `dev_url + route.path`
   - `browser_snapshot` — accessibility tree + DOM
   - `browser_console_messages` — capture errors and warnings
   - `browser_network_requests` — filter to XHR/fetch; flag failures (4xx/5xx) and suspicious 200s (empty arrays, obvious mock fixtures, response bodies that don't match the request intent)
   - `browser_take_screenshot` — save to the run dir if one is configured

Categorize each route:
- **shipped-and-working** — loads, no console errors, primary actions hit real backends
- **wired-but-broken** — loads but console errors and/or failing XHRs and/or no-op buttons
- **wired-but-mocked** — loads, but key responses look mocked
- **permission-walled** — route exists but role gate blocks (note which role is needed)
- **not-shipped** — hard 404 or route doesn't render

## 5. Synthesis — evidence table

Display the table inline. Format:

```
# Dev testability run — <profile> — <timestamp>

## Discovery
- Lookback window: last N hours
- Shipped: <list with timestamps>
- Failed deploys: <list>
- Chatter signals: <if any>

## Walk results

| Route | Reason walked | Status | Usable? | Console | Network |
|---|---|---|---|---|---|
| /checkout | be-checkout shipped 2h ago | shipped-and-working | yes | clean | clean |
| /search | sweep | wired-but-mocked | partial | clean | /search/results returns mock 200s |

## Notes
- Anything categorical the user should know (auth gotchas, login flow, etc.)
```

Optionally write the run to `runs/YYYY-MM-DD-HHMM-<profile>.md` if the user wants a persistent log. Don't auto-commit anything.

## Adding a profile

See `profiles/README.md`. The schema is the same across products; only the values change.

## Operational notes

- **Slack rate limits**: one read per discovery channel per run, not per-route.
- **Auth**: interactive login is the default. If the same browser context is reused across a session, you only log in once.
- **Network heuristics**: "mocked" is a judgment call — flag suspicious patterns but don't claim certainty without evidence.
- **No silent failures**: if a route can't be reached at all (network error, browser timeout), record it as such — don't skip it.
