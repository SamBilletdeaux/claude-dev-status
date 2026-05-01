# Profiles

One YAML file per product. Filename = profile name (e.g. `acme-storefront.yaml` → invoke as `/dev-status acme-storefront`).

`example.yaml` is committed as a reference. Your own profiles are gitignored by default — add an exception in `.gitignore` if you want to commit them.

## Schema

```yaml
name: <slug>                      # must match filename (without .yaml)
display_name: <human readable>

dev_url: <https://...>            # base URL of the dev environment
auth:
  type: okta | auth0 | basic | none
  notes: |
    Login flow notes. Don't paste credentials — refer to a vault if needed.

discovery:
  deploy_channel:
    id: <Slack channel ID, e.g. C01234ABCDE>
    name: <channel name for display>
  chatter_channels:                # optional — humans flag issues here
    - { id: <channel ID>, name: <channel name> }
  default_lookback_hours: 24

deploy_signals:
  # Both regexes must include a named capture group `service`.
  success_regex: ':rocket: be-(?P<service>\S+) DEPLOYED to dev'
  failure_regex: ':x: be-(?P<service>\S+) FAILED to dev'

routes:
  - path: <url path, e.g. /checkout>
    name: <human label>
    services: [<service>, <service>]   # which backend services affect this route

# Optional: console / network patterns to ignore when categorizing.
known_noise:
  console:
    - <substring>
  network:
    - <url pattern>
```

### Optional fields per route

- `walk_blocker: <reason>` — attempt the walk anyway, but expect it to fail. Useful for known-broken routes you still want to monitor.
- `skip_in_normal_walk: true` — never walk this route automatically (e.g. auth callbacks, redirects).

## Authoring a profile

1. Copy `example.yaml`, rename to your product slug, change `name` and `display_name`.
2. Find the deploy channel ID (right-click channel in Slack → Copy link → ID is the trailing string).
3. Confirm the deploy bot's success/failure message format and update the regexes — the named capture group `service` is what the skill maps to routes.
4. Walk the app once manually to enumerate routes. For each, list the services that, when shipped, would justify re-walking.
5. Test with the interactive skill (`/dev-status <name>`) first — verify discovery output is sane before turning on the headless monitor.

## Service → route mapping

The walk list is computed by intersecting shipped services with `routes[].services`. If a route is affected by multiple services (e.g., a shared orchestrator or directory service), list them all — duplicates are deduped.

For shared "shell-level" services that every route depends on, you have two choices:
- List them on every route (a deploy of that service triggers a full sweep — usually correct, sometimes noisy)
- Omit them and rely on per-route services (fewer false-positive walks, but you may miss issues)

Start by listing them everywhere. If the noise gets bad, prune.
