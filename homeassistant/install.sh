#!/usr/bin/env sh
# Installs or updates the wall calendar on Home Assistant, without HACS. In Home
# Assistant's "Terminal & SSH" app, run:
#
#   curl -fsSL https://raw.githubusercontent.com/HindsightEngineering/ha-eink-calendar/main/homeassistant/install.sh | sh
#
# It adds the integration, the alerts and a "Wall calendar" dashboard, checks the
# configuration, then restarts Home Assistant. If the check fails, it puts everything back.
# Alert and dashboard files that already exist are left alone, so your edits are kept.
# To install without restarting, end the command with:  | NO_RESTART=1 sh
set -eu

say() { printf '%s\n' "$*"; }

find_config() {
  for dir in "${CONFIG:-/config}" /homeassistant; do
    if [ -f "$dir/configuration.yaml" ]; then CONFIG="$dir"; return 0; fi
  done
  say "Can't find configuration.yaml. Run this in Home Assistant's Terminal & SSH app, not in the Proxmox shell."
  exit 1
}

check_version() {
  [ -f "$CONFIG/.HA_VERSION" ] || return 0
  version="$(cat "$CONFIG/.HA_VERSION")"
  year="${version%%.*}"; rest="${version#*.}"; month="${rest%%.*}"
  case "$year$month" in *[!0-9]*|'') return 0 ;; esac
  if [ "$year" -lt 2026 ] || { [ "$year" -eq 2026 ] && [ "$month" -lt 2 ]; }; then
    say "This needs Home Assistant 2026.2 or later, and you have $version. Update it first, then run this again."
    exit 1
  fi
}

# Adds a file only if it isn't there, and remembers it for undo.
add_file() {
  if [ -e "$2" ]; then return 0; fi
  mkdir -p "$(dirname "$2")"
  cp "$1" "$2"
  printf '%s\n' "$2" >> "$tmp/added"
}

turn_on_packages() {
  file="$CONFIG/configuration.yaml"
  packages_on=1
  if grep -Eq '^ +packages: +!include_dir_named +packages/? *(#.*)?$' "$file"; then return 0; fi
  if grep -Eq '^ +packages:' "$file"; then packages_on=0; return 0; fi
  if ! grep -Eq '^homeassistant:' "$file"; then
    { cat "$file"; printf '\n# Added by the wall calendar installer\nhomeassistant:\n  packages: !include_dir_named packages\n'; } > "$tmp/new.yaml"
  elif grep -Eq '^homeassistant: *(#.*)?$' "$file"; then
    # Match the indent of the section's first setting.
    awk '
      { line[NR] = $0 }
      /^homeassistant:/ && !at { at = NR }
      END {
        pad = "  "
        for (i = at + 1; i <= NR; i++) {
          if (line[i] ~ /^ *(#.*)?$/) continue
          if (match(line[i], /^ +/)) pad = substr(line[i], 1, RLENGTH)
          break
        }
        for (i = 1; i <= NR; i++) {
          print line[i]
          if (i == at) print pad "packages: !include_dir_named packages"
        }
      }' "$file" > "$tmp/new.yaml"
  else
    packages_on=0; return 0
  fi
  cp -p "$file" "$file.before-wall-calendar"
  cat "$tmp/new.yaml" > "$file"
  changed_config=1
}

undo() {
  if [ "$changed_config" = 1 ]; then
    cat "$CONFIG/configuration.yaml.before-wall-calendar" > "$CONFIG/configuration.yaml"
    rm -f "$CONFIG/configuration.yaml.before-wall-calendar"
  fi
  if [ -f "$tmp/added" ]; then
    while IFS= read -r file; do rm -f "$file"; done < "$tmp/added"
  fi
  rm -rf "${CONFIG:?}/custom_components/eink_calendar"
  if [ -d "$tmp/previous" ]; then cp -R "$tmp/previous" "$CONFIG/custom_components/eink_calendar"; fi
  rmdir "$CONFIG/packages" "$CONFIG/custom_components" 2>/dev/null || true   # only if empty
}

main() {
  find_config
  check_version
  changed_config=0
  tmp="$(mktemp -d)"
  trap 'rm -rf "${tmp:?}"' EXIT

  say "Downloading the wall calendar..."
  curl -fsSL "${ARCHIVE:-https://github.com/HindsightEngineering/ha-eink-calendar/archive/refs/heads/main.tar.gz}" -o "$tmp/a.tgz"
  mkdir "$tmp/download"
  tar -xzf "$tmp/a.tgz" -C "$tmp/download"
  new="$(find "$tmp/download" -type d -path '*/custom_components/eink_calendar' | head -n 1)"
  [ -n "$new" ] || { say "The download didn't contain the integration. Nothing was changed."; exit 1; }
  files="$new/../../homeassistant"

  if [ -d "$CONFIG/custom_components/eink_calendar" ]; then
    cp -R "$CONFIG/custom_components/eink_calendar" "$tmp/previous"
  fi
  mkdir -p "$CONFIG/custom_components"
  rm -rf "${CONFIG:?}/custom_components/eink_calendar"
  cp -R "$new" "$CONFIG/custom_components/eink_calendar"

  turn_on_packages
  if [ "$packages_on" = 1 ]; then
    add_file "$files/packages/eink_calendar.yaml" "$CONFIG/packages/eink_calendar.yaml"
    add_file "$files/dashboard.yaml" "$CONFIG/eink_calendar_dashboard.yaml"
    add_file "$files/packages/eink_calendar_dashboard.yaml" "$CONFIG/packages/eink_calendar_dashboard.yaml"
  else
    say "Your configuration.yaml sets up packages its own way, so the alerts and dashboard were left out."
    say "The calendar works without them. Step 9 of the guide shows how to add them."
  fi

  if ! command -v ha >/dev/null 2>&1; then
    say "Installed. Restart Home Assistant to finish."
    return 0
  fi
  say "Checking the configuration. This can take a minute..."
  if ! ha core check </dev/null >"$tmp/check" 2>&1; then
    undo
    say "The check failed, so everything was put back and Home Assistant wasn't restarted. It said:"
    cat "$tmp/check"
    exit 1
  fi
  if [ -n "${NO_RESTART:-}" ]; then
    say "Installed. Restart Home Assistant to finish."
    return 0
  fi
  say "Restarting Home Assistant. This takes a minute or two..."
  if ha core restart </dev/null >"$tmp/restart" 2>&1; then
    say "Done. Now go to Settings > Devices & services > Add integration > E-Ink Calendar."
  else
    cat "$tmp/restart"
    say "Installed, but the restart didn't finish. Restart it from Settings > System."
  fi
}

# Runs only once the whole script has arrived, so a dropped download changes nothing.
main
