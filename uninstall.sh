#!/usr/bin/env bash
#
# uninstall.sh — remove the daily-recap timer, service, and script.
# Leaves your config and generated notes untouched.

set -uo pipefail

BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"

systemctl --user disable --now obsidian-daily-recap.timer 2>/dev/null || true
rm -f "$UNIT_DIR/obsidian-daily-recap.timer" \
      "$UNIT_DIR/obsidian-daily-recap.service"
systemctl --user daemon-reload

rm -f "$BIN_DIR/obsidian-daily-recap.sh"

echo "Removed script, service, and timer."
echo "Left untouched: config in ~/.config/daily-recap and your Obsidian notes."
