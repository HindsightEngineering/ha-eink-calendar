#!/usr/bin/env bash
# Removes the wall calendar from this Raspberry Pi. Installed packages and auto-login stay.
set -euo pipefail
sed -i '/# wall-calendar$/d' "$HOME/.config/labwc/autostart" 2>/dev/null || true
if grep -q 'wall-calendar' "$HOME/.config/labwc/rc.xml" 2>/dev/null; then rm "$HOME/.config/labwc/rc.xml"; fi
rm -rf "$HOME/.config/wall-calendar.conf" "$HOME/.local/bin/wall-calendar" "$HOME/.local/share/wall-calendar"
sudo rm -f /etc/chromium/policies/managed/wall-calendar.json
echo "Removed. Restart to return to the normal desktop."
