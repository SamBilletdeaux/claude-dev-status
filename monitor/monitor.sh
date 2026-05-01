#!/usr/bin/env bash
# monitor.sh — invoked by launchd. Runs one tick of the dev-status monitor.
#
# Reads config.yaml from the repo root. Config controls profile, output
# channel, state dir, and log path.
#
# Triggered by: ~/Library/LaunchAgents/com.claude-dev-status.plist
# Install via: ./install-launchd.sh

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$REPO_DIR/config.yaml"
PROMPT="$REPO_DIR/monitor/prompt.md"

if [ ! -f "$CONFIG" ]; then
    echo "ERROR: $CONFIG not found. Copy config.example.yaml and fill it in." >&2
    exit 1
fi

if [ ! -f "$PROMPT" ]; then
    echo "ERROR: $PROMPT not found." >&2
    exit 1
fi

# Tiny YAML reader — keys we need are flat strings at the top level or one
# level deep, so a grep is sufficient. (Avoids a yq dependency.)
yaml_get() {
    local key="$1"
    grep -E "^[[:space:]]*${key}:" "$CONFIG" | head -1 | sed -E "s/^[[:space:]]*${key}:[[:space:]]*//; s/^[\"']//; s/[\"']$//"
}

STATE_DIR="$(yaml_get state_dir)"
STATE_DIR="${STATE_DIR:-$HOME/.local/state/claude-dev-status}"
STATE_DIR="${STATE_DIR/#\~/$HOME}"  # expand ~

LOG="$(yaml_get log_path)"
LOG="${LOG:-/tmp/claude-dev-status.log}"

LOCKFILE="$STATE_DIR/.lock"
mkdir -p "$STATE_DIR"

# Lockfile coordination — skip if a previous run is still going.
# The Playwright profile is single-use; concurrent runs would collide.
if [ -f "$LOCKFILE" ]; then
    PID=$(cat "$LOCKFILE" 2>/dev/null || echo "")
    if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] Previous run still active (PID $PID), skipping" >> "$LOG"
        exit 0
    fi
    # Stale lockfile — previous run died without cleanup
    rm -f "$LOCKFILE"
fi
echo $$ > "$LOCKFILE"
trap "rm -f $LOCKFILE" EXIT

# Ensure claude is on PATH (launchd uses minimal env)
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

if ! command -v claude >/dev/null 2>&1; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR: claude CLI not found on PATH" >> "$LOG"
    exit 1
fi

# claude -p resolves relative paths against CWD, so cd into the repo first
# — the prompt reads `config.yaml` (relative).
cd "$REPO_DIR"

echo "[$(date '+%Y-%m-%d %H:%M:%S')] === dev-status monitor run start ===" >> "$LOG"
claude -p --permission-mode bypassPermissions --setting-sources user,project,local "$(cat "$PROMPT")" >> "$LOG" 2>&1 || {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] claude -p exited non-zero" >> "$LOG"
    exit 1
}
echo "[$(date '+%Y-%m-%d %H:%M:%S')] === run complete ===" >> "$LOG"
