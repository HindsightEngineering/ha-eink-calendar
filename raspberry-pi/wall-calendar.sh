#!/usr/bin/env bash
# Runs the wall calendar full screen and turns the monitor off at night.
# Started by labwc at login; settings are in ~/.config/wall-calendar.conf.
set -uo pipefail

# shellcheck disable=SC1091
. "$HOME/.config/wall-calendar.conf"
PROFILE="$HOME/.local/share/wall-calendar"

log() { logger -t wall-calendar -- "$*" 2>/dev/null || true; }
minutes() { local h=${1%:*} m=${1#*:}; echo $((10#$h * 60 + 10#$m)); }

is_night() { # is_night HH:MM
  if [ "$SCREEN_OFF" = never ] || [ "$SCREEN_ON" = never ]; then return 1; fi
  local now off on
  now=$(minutes "$1"); off=$(minutes "$SCREEN_OFF"); on=$(minutes "$SCREEN_ON")
  if [ "$off" -le "$on" ]; then
    [ "$now" -ge "$off" ] && [ "$now" -lt "$on" ]
  else
    [ "$now" -ge "$off" ] || [ "$now" -lt "$on" ]
  fi
}

case "${1:-}" in
  --is-night) is_night "${2:-$(date +%H:%M)}"; exit ;;
  --night-off) if is_night "$(date +%H:%M)"; then wlopm --off '*'; fi; exit 0 ;; # called by swayidle
esac

mkdir -p "$PROFILE"
exec 9>"$PROFILE/lock"
flock -n 9 || exit 0 # only one copy

if [ "$ROTATE" != normal ]; then
  wlr-randr | awk '/^[^ ]/{print $1}' | while read -r out; do wlr-randr --output "$out" --transform "$ROTATE"; done
fi

# At night: off after two untouched minutes, and a touch brings it back.
swayidle -w timeout 120 "'$0' --night-off" resume "wlopm --on '*'" 9>&- &
# In the morning: on again without a touch.
(
  was=0
  while sleep 30; do
    if is_night "$(date +%H:%M)"; then was=1; elif [ "$was" = 1 ]; then was=0; wlopm --on '*'; fi
  done
) 9>&- &
(sleep 15; wtype -M logo -k F12 -m logo) 9>&- &

# Wait for the network and Home Assistant, so the first thing shown isn't an error page.
until curl -fsS -m 5 -o /dev/null "${URL%%/eink_calendar/*}/manifest.json"; do
  log "waiting for Home Assistant"
  sleep 5
done

browser=$(command -v chromium || command -v chromium-browser)
prefs="$PROFILE/Default/Preferences"
while true; do
  # After a power cut Chromium would offer to restore pages; tell it all is well.
  if [ -f "$prefs" ]; then
    sed -i 's/"exit_type":"[^"]*"/"exit_type":"Normal"/; s/"exited_cleanly":false/"exited_cleanly":true/' "$prefs"
  fi
  "$browser" "$URL&view=touch&kb=1" --kiosk --user-data-dir="$PROFILE" --ozone-platform=wayland \
    --noerrdialogs --disable-infobars --no-first-run --password-store=basic --disable-pinch \
    --overscroll-history-navigation=0 --disable-session-crashed-bubble --check-for-update-interval=31536000 9>&-
  log "browser closed, starting it again"
  sleep 3
done
