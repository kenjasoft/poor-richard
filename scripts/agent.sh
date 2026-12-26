#!/bin/bash
# Development only, until `make install` exists in Phase 4: runs the DEBUG app at login and restarts it after a crash.
# Usage: scripts/agent.sh on|off
set -euo pipefail
cd "$(dirname "$0")/.."
LABEL=com.kenjasoft.poorrichard.dev
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"
APP="$HOME/Applications/Poor Richard.app"

case "${1:-}" in
  on)
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
    ditto "build/debug/Poor Richard.app" "$APP"
    sed "s|@APP@|$APP|" App/dev-agent.plist > "$PLIST"
    launchctl enable "$DOMAIN/$LABEL"
    launchctl bootstrap "$DOMAIN" "$PLIST"
    echo "The DEBUG app runs now and at each login. Stop it with: make dev-off"
    ;;
  off)
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    launchctl disable "$DOMAIN/$LABEL"
    echo "The DEBUG app does not run anymore. You can move these files to the Trash:"
    echo "  $PLIST"
    echo "  $APP"
    ;;
  *)
    echo "Usage: scripts/agent.sh on|off"
    exit 1
    ;;
esac
