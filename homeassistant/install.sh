#!/usr/bin/env sh
# Installs or updates the integration without HACS. Run it in Home Assistant's
# "Terminal & SSH" app:
#
#   curl -fsSL https://raw.githubusercontent.com/HindsightEngineering/ha-eink-calendar/main/homeassistant/install.sh | sh
#
# Then restart Home Assistant. Your settings are kept.
set -eu
CONFIG="${CONFIG:-/config}"
[ -f "$CONFIG/configuration.yaml" ] || CONFIG=/homeassistant
[ -f "$CONFIG/configuration.yaml" ] || { echo "Can't find configuration.yaml. Run this inside Home Assistant."; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "${ARCHIVE:-https://github.com/HindsightEngineering/ha-eink-calendar/archive/refs/heads/main.tar.gz}" -o "$tmp/a.tgz"
tar -xzf "$tmp/a.tgz" -C "$tmp"
new="$(find "$tmp" -type d -path '*/custom_components/eink_calendar' | head -n 1)"
[ -n "$new" ] || { echo "The download didn't contain the integration."; exit 1; }
mkdir -p "$CONFIG/custom_components"
rm -rf "$CONFIG/custom_components/eink_calendar"
cp -R "$new" "$CONFIG/custom_components/eink_calendar"
if [ ! -f "$CONFIG/packages/eink_calendar.yaml" ]; then
  mkdir -p "$CONFIG/packages"
  cp "$new/../../homeassistant/packages/eink_calendar.yaml" "$CONFIG/packages/"
  echo "Added packages/eink_calendar.yaml (alerts). To use it, configuration.yaml needs:"
  echo "  homeassistant:"
  echo "    packages: !include_dir_named packages"
fi
echo "Installed. Restart Home Assistant, then add the E-Ink Calendar integration."
