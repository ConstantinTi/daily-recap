#!/usr/bin/env bash
#
# install.sh — install the daily-recap script + systemd user timer.
#
# Idempotent: safe to re-run after pulling updates.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/daily-recap"
CONF_FILE="$CONF_DIR/daily-recap.conf"

echo "Installing daily-recap from $REPO_DIR"

# 1. Script
mkdir -p "$BIN_DIR"
install -m 0755 "$REPO_DIR/bin/obsidian-daily-recap.sh" "$BIN_DIR/obsidian-daily-recap.sh"
echo "  ✓ $BIN_DIR/obsidian-daily-recap.sh"

# 2. systemd units
mkdir -p "$UNIT_DIR"
install -m 0644 "$REPO_DIR/systemd/obsidian-daily-recap.service" "$UNIT_DIR/obsidian-daily-recap.service"
install -m 0644 "$REPO_DIR/systemd/obsidian-daily-recap.timer"   "$UNIT_DIR/obsidian-daily-recap.timer"
echo "  ✓ $UNIT_DIR/obsidian-daily-recap.{service,timer}"

# 3. Config (never overwrite an existing one)
mkdir -p "$CONF_DIR"
if [ -f "$CONF_FILE" ]; then
  echo "  • config already present, leaving as-is: $CONF_FILE"
else
  install -m 0600 "$REPO_DIR/daily-recap.conf.example" "$CONF_FILE"
  echo "  ✓ created $CONF_FILE (EDIT THIS before first run)"
fi

# 4. Enable the timer
systemctl --user daemon-reload
systemctl --user enable --now obsidian-daily-recap.timer
echo "  ✓ timer enabled"

echo
echo "Done. Next steps:"
echo "  1. Edit your config:   \$EDITOR $CONF_FILE"
echo "  2. Test a run now:     $BIN_DIR/obsidian-daily-recap.sh \$(date -d yesterday +%F)"
echo "  3. Check the schedule: systemctl --user list-timers obsidian-daily-recap.timer"
