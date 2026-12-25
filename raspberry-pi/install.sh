#!/usr/bin/env bash
# Turns a Raspberry Pi with Raspberry Pi OS (64-bit, desktop) into the touchscreen wall calendar.
#
#   curl -fsSL https://raw.githubusercontent.com/HindsightEngineering/ha-eink-calendar/main/raspberry-pi/install.sh -o install.sh
#   bash install.sh
#
# Safe to run again to change the answers. uninstall.sh puts everything back.
set -euo pipefail

CONF="$HOME/.config/wall-calendar.conf"
BIN="$HOME/.local/bin/wall-calendar"
LABWC="$HOME/.config/labwc"
SOURCE="https://raw.githubusercontent.com/HindsightEngineering/ha-eink-calendar/main/raspberry-pi"
MARK="# wall-calendar"

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\n%s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "Run this as your normal user, not with sudo."
command -v labwc >/dev/null || die "This needs Raspberry Pi OS (64-bit) WITH desktop, Bookworm (late 2024) or newer."

# ---- questions (last time's answers are the defaults) ----
URL="" ; ROTATE="normal" ; SCREEN_OFF="23:00" ; SCREEN_ON="06:00"
# shellcheck disable=SC1090
if [ -f "$CONF" ]; then . "$CONF"; fi
ask() { local answer=""; read -r -p "$1 [${2:-}]: " answer || true; printf '%s' "${answer:-${2:-}}"; }

say "Paste the Touchscreen link from Home Assistant"
echo "(Settings > Devices & services > E-Ink Calendar > Configure > Links and token)"
URL="$(ask 'Link' "$URL")"
URL="${URL%&view=touch}"
[[ "$URL" =~ ^https?://[^/]+/eink_calendar/[a-z0-9_]+\?token=[A-Za-z0-9_-]+$ ]] || die "That doesn't look like the Touchscreen link."
ROTATE="$(ask 'Rotate the screen: normal, 90, 180 or 270' "$ROTATE")"
[[ "$ROTATE" =~ ^(normal|90|180|270)$ ]] || die "Rotation must be normal, 90, 180 or 270."
SCREEN_OFF="$(ask 'Turn the screen off at (HH:MM, or never)' "$SCREEN_OFF")"
SCREEN_ON="$(ask 'Turn it back on at (HH:MM)' "$SCREEN_ON")"
for t in "$SCREEN_OFF" "$SCREEN_ON"; do
  [[ "$t" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ || "$t" == never ]] || die "'$t' isn't a time like 23:00."
done

say "Installing packages"
sudo apt-get update -q
sudo apt-get install -y -q chromium curl swayidle wlopm wlr-randr wtype

say "Setting up"
umask 077 # the link contains the token
mkdir -p "$(dirname "$CONF")" "$(dirname "$BIN")" "$LABWC"
printf 'URL=%q\nROTATE=%q\nSCREEN_OFF=%q\nSCREEN_ON=%q\n' "$URL" "$ROTATE" "$SCREEN_OFF" "$SCREEN_ON" >"$CONF"

here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [ -f "$here/wall-calendar.sh" ]; then
  cp "$here/wall-calendar.sh" "$BIN"
else
  curl -fsSL "$SOURCE/wall-calendar.sh" -o "$BIN"
fi
chmod 700 "$BIN"

# start with the desktop
touch "$LABWC/autostart"
sed -i "/$MARK\$/d" "$LABWC/autostart"
echo "$BIN & $MARK" >>"$LABWC/autostart"

# a key combination that parks and hides the mouse pointer; wall-calendar.sh presses it
if [ ! -f "$LABWC/rc.xml" ]; then
  cat >"$LABWC/rc.xml" <<'XML'
<?xml version="1.0"?>
<!-- wall-calendar -->
<labwc_config>
  <keyboard>
    <keybind key="W-F12">
      <action name="WarpCursor" to="output" x="-1" y="-1" />
      <action name="HideCursor" />
    </keybind>
  </keyboard>
</labwc_config>
XML
elif ! grep -q HideCursor "$LABWC/rc.xml"; then
  echo "Note: $LABWC/rc.xml already exists, so I left it alone. The mouse pointer may stay visible."
fi

# no translate or save-password bubbles over the calendar
sudo mkdir -p /etc/chromium/policies/managed
echo '{"TranslateEnabled": false, "PasswordManagerEnabled": false}' |
  sudo tee /etc/chromium/policies/managed/wall-calendar.json >/dev/null
sudo chmod 755 /etc/chromium /etc/chromium/policies /etc/chromium/policies/managed
sudo chmod 644 /etc/chromium/policies/managed/wall-calendar.json

if command -v raspi-config >/dev/null; then
  sudo raspi-config nonint do_boot_behaviour B4 # log in to the desktop automatically
  sudo raspi-config nonint do_blanking 1        # wall-calendar.sh handles the screen instead
fi

host="${URL#*://}"
host="${host%%/*}"
if curl -fsS -m 8 -o /dev/null "${URL%%/eink_calendar/*}/manifest.json"; then
  say "Home Assistant answered at $host."
else
  say "Warning: no answer from $host. Check the address, and that this Pi's network can reach it."
fi
say "Done. Restart to begin:  sudo reboot"
