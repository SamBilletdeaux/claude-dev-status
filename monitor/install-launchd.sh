#!/usr/bin/env bash
# install-launchd.sh — install the dev-status monitor as a launchd service.
#
# Cadence: every 5 minutes (StartInterval 300s).
# Logs: read from config.yaml (default /tmp/claude-dev-status.log).
# Uninstall: launchctl unload ~/Library/LaunchAgents/com.claude-dev-status.plist

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_DIR/monitor/monitor.sh"
CONFIG="$REPO_DIR/config.yaml"

if [ ! -f "$CONFIG" ]; then
    echo "ERROR: $CONFIG not found. Copy config.example.yaml and fill it in first."
    exit 1
fi

if [ ! -x "$SCRIPT" ]; then
    chmod +x "$SCRIPT"
fi

LABEL="com.claude-dev-status"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

# Resolve log path from config (same yaml_get trick as monitor.sh)
yaml_get() {
    local key="$1"
    grep -E "^[[:space:]]*${key}:" "$CONFIG" | head -1 | sed -E "s/^[[:space:]]*${key}:[[:space:]]*//; s/^[\"']//; s/[\"']$//"
}

LOG="$(yaml_get log_path)"
LOG="${LOG:-/tmp/claude-dev-status.log}"
CHANNEL_NAME="$(yaml_get channel_name)"
CHANNEL_NAME="${CHANNEL_NAME:-the configured channel}"

mkdir -p "$(dirname "$PLIST")"

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$SCRIPT</string>
    </array>
    <key>StartInterval</key>
    <integer>300</integer>
    <key>StandardOutPath</key>
    <string>$LOG</string>
    <key>StandardErrorPath</key>
    <string>$LOG</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin</string>
        <key>HOME</key>
        <string>$HOME</string>
    </dict>
    <key>RunAtLoad</key>
    <false/>
</dict>
</plist>
EOF

# Reload if already installed
launchctl unload "$PLIST" 2>/dev/null || true
launchctl load "$PLIST"

echo "Installed: $LABEL"
echo "Cadence:   every 5 min (StartInterval 300s)"
echo "Logs:      tail -f $LOG"
echo ""
echo "Manual test (run once outside launchd):"
echo "  $SCRIPT"
echo ""
echo "Uninstall:"
echo "  launchctl unload $PLIST && rm $PLIST"
echo ""
echo "Note: requires you to be logged into your dev environment in the Playwright MCP browser."
echo "      First run will likely post 'auth session expired' to $CHANNEL_NAME until you auth."
