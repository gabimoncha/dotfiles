#!/usr/bin/env bash
# Applies the GNOME desktop preferences of an Ubuntu Desktop devstation:
# keyboard, input source, appearance, pointer, file chooser, Files, workspaces,
# screen blank, dock, clock, and the power mode. Setup runs it on the
# devstation role; run it again with ./bin/repo-mise run linux:defaults.
#
# Each value is written only when it differs, so a rerun changes nothing. A
# schema or key that this machine lacks, such as the Ubuntu Dock on another
# desktop, is skipped. Without gsettings or the GNOME schemas, as in a
# container or on a server, the script changes nothing and exits 0.
#
# mise gap: mise 2026.12.6 has no GNOME or gsettings support. Its
# [bootstrap.settings.<plugin>] sections are experimental and need a Lua
# settings plugin that we would write and install ("Bootstrap settings
# plugins" and "Writing settings plugins" in docs/bootstrap/settings-plugins.md
# and docs/settings-plugin-development.md at v2026.12.6). Such a plugin only
# compares and writes declared keys, so it cannot skip the wallpaper when its
# file is missing or switch the power mode with powerprofilesctl. See "Linux
# hosts" in DECISIONS.md.
#
# The DOTFILES_* variables below exist for tests. Real runs use the defaults.

set -euo pipefail

gsettings_bin="${DOTFILES_GSETTINGS:-gsettings}"
powerprofilesctl_bin="${DOTFILES_POWERPROFILESCTL:-powerprofilesctl}"
dbus_run_session_bin="${DOTFILES_DBUS_RUN_SESSION:-dbus-run-session}"
wallpaper="${DOTFILES_GNOME_WALLPAPER:-/usr/share/backgrounds/mizuno-as-Big_Dipper.jpg}"

log() {
  printf '==> %s\n' "$1"
}

warn() {
  printf '!! %s\n' "$1" >&2
}

if [[ "$(uname -s)" != Linux ]]; then
  log "Skipping the GNOME defaults: this is not Linux"
  exit 0
fi
if [[ "$(id -u)" == 0 ]]; then
  warn "Run linux/defaults.sh as the desktop user, not as root: root has its own GNOME settings."
  exit 1
fi
if ! command -v "$gsettings_bin" >/dev/null 2>&1; then
  log "Skipping the GNOME defaults: gsettings is not installed, so this host has no GNOME desktop"
  exit 0
fi
schemas="$("$gsettings_bin" list-schemas 2>/dev/null)" || schemas=""
if ! grep -Fqx org.gnome.desktop.interface <<<"$schemas"; then
  log "Skipping the GNOME defaults: the GNOME schemas are not installed, so this host has no GNOME desktop"
  exit 0
fi

# gsettings reads without a bus, but it writes through the dconf service on
# the session bus. Setup over SSH has no DBUS_SESSION_BUS_ADDRESS, so use the
# user's bus: the running GNOME session then shows each change at once.
# Without one, write through a private bus; the desktop reads the values at
# the next login. Without either, the writes would be lost.
if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
  runtime_dir="${DOTFILES_USER_RUNTIME_DIR:-/run/user/$(id -u)}"
  if [[ -S "${runtime_dir}/bus" ]]; then
    log "Using the user's session bus at ${runtime_dir}/bus"
    export DBUS_SESSION_BUS_ADDRESS="unix:path=${runtime_dir}/bus"
    [[ -n "${XDG_RUNTIME_DIR:-}" ]] || export XDG_RUNTIME_DIR="$runtime_dir"
  elif [[ "${DOTFILES_LINUX_DEFAULTS_PRIVATE_BUS:-0}" != 1 ]] && command -v "$dbus_run_session_bin" >/dev/null 2>&1; then
    log "No session bus: writing through a private bus; the desktop reads the values at the next login"
    DOTFILES_LINUX_DEFAULTS_PRIVATE_BUS=1 exec "$dbus_run_session_bin" -- "$BASH" "${BASH_SOURCE[0]}" "$@"
  else
    warn "Skipping the GNOME defaults: no session bus and no dbus-run-session. Rerun linux/defaults.sh in the desktop session."
    exit 0
  fi
fi

changed=0
failed=0
power_warned=0
missing_schemas=" "

# set_key SCHEMA KEY VALUE: VALUE is the GVariant text that gsettings get
# prints, such as uint32 225 or 'BOTTOM', so the same text compares and writes.
set_key() {
  local schema="$1" key="$2" value="$3" current
  if ! grep -Fqx -- "$schema" <<<"$schemas"; then
    if [[ "$missing_schemas" != *" ${schema} "* ]]; then
      log "Skipping ${schema}: this machine has no such schema"
      missing_schemas="${missing_schemas}${schema} "
    fi
    return 0
  fi
  if ! grep -Fqx -- "$key" <<<"$("$gsettings_bin" list-keys "$schema" 2>/dev/null)"; then
    log "Skipping ${schema} ${key}: this GNOME version has no such key"
    return 0
  fi
  current="$("$gsettings_bin" get "$schema" "$key" 2>/dev/null)" || current=""
  [[ "$current" != "$value" ]] || return 0
  log "Setting ${schema} ${key} to ${value} (was ${current:-unset})"
  if ! "$gsettings_bin" set "$schema" "$key" "$value"; then
    warn "Could not set ${schema} ${key}"
    failed=$((failed + 1))
    return 0
  fi
  # The memory backend, used when dconf is missing, accepts a write and loses
  # it. A fresh read shows that.
  current="$("$gsettings_bin" get "$schema" "$key" 2>/dev/null)" || current=""
  if [[ "$current" != "$value" ]]; then
    warn "${schema} ${key} reads ${current:-unset} after the write, not ${value}. Is dconf installed?"
    failed=$((failed + 1))
    return 0
  fi
  changed=$((changed + 1))
}

# Caps Lock is another Ctrl. A short delay and a fast repeat.
set_key org.gnome.desktop.input-sources xkb-options "['ctrl:nocaps']"
set_key org.gnome.desktop.input-sources sources "[('xkb', 'us')]"
set_key org.gnome.desktop.peripherals.keyboard delay 'uint32 225'
set_key org.gnome.desktop.peripherals.keyboard repeat-interval 'uint32 30'

set_key org.gnome.desktop.interface color-scheme "'prefer-dark'"
set_key org.gnome.desktop.interface accent-color "'orange'"
# The wallpaper ships with Ubuntu Desktop; another release can lack it.
if [[ -f "$wallpaper" ]]; then
  set_key org.gnome.desktop.background picture-uri "'file://${wallpaper}'"
  set_key org.gnome.desktop.background picture-uri-dark "'file://${wallpaper}'"
else
  log "Skipping the wallpaper: ${wallpaper} does not exist"
fi

set_key org.gnome.desktop.peripherals.mouse natural-scroll true
set_key org.gnome.desktop.peripherals.mouse speed 1.0
set_key org.gnome.desktop.peripherals.touchpad natural-scroll true
set_key org.gnome.desktop.peripherals.touchpad speed 1.0

# Hidden files in the GTK 4 and GTK 3 file choosers, and list view in Files.
set_key org.gtk.gtk4.Settings.FileChooser show-hidden true
set_key org.gtk.Settings.FileChooser show-hidden true
set_key org.gnome.nautilus.preferences default-folder-viewer "'list-view'"

# One fixed workspace.
set_key org.gnome.mutter dynamic-workspaces false
set_key org.gnome.desktop.wm.preferences num-workspaces 1

# The screen never blanks. GNOME locks the screen only after it blanks, so the
# session also never locks by itself; lock it with Super+L before you leave.
set_key org.gnome.desktop.session idle-delay 'uint32 0'

# The Ubuntu Dock uses the dash-to-dock schema: a small dock at the bottom.
# dock-fixed false is the Auto-hide switch of Settings > Ubuntu Desktop. It
# keeps Ubuntu's intellihide, so the dock hides when a window covers it.
set_key org.gnome.shell.extensions.dash-to-dock dock-position "'BOTTOM'"
set_key org.gnome.shell.extensions.dash-to-dock extend-height false
set_key org.gnome.shell.extensions.dash-to-dock dock-fixed false
set_key org.gnome.shell.extensions.dash-to-dock autohide true
set_key org.gnome.shell.extensions.dash-to-dock dash-max-icon-size 36

set_key org.gnome.desktop.interface clock-show-weekday true
set_key org.gnome.desktop.interface clock-show-date true

# The power mode. power-profiles-daemon keeps the chosen profile across
# reboots. Its polkit policy (data/power-profiles-daemon.policy at 0.30, the
# version and file that Ubuntu 26.04 ships) lets only the active local
# session switch: org.freedesktop.UPower.PowerProfiles.switch-profile has
# allow_active yes, and allow_inactive and allow_any no. So from SSH, or from
# a session behind another one, the switch fails without a prompt. Setup
# never uses sudo for it: a failure warns, and the run goes on.
apply_power_mode() {
  local profiles current output
  if ! command -v "$powerprofilesctl_bin" >/dev/null 2>&1; then
    log "Skipping the power mode: powerprofilesctl is not installed"
    return 0
  fi
  if ! profiles="$("$powerprofilesctl_bin" list 2>/dev/null)"; then
    power_warned=1
    warn "Skipping the power mode: powerprofilesctl cannot reach power-profiles-daemon"
    return 0
  fi
  if ! grep -Eq '^[*[:space:]]*performance:' <<<"$profiles"; then
    log "Skipping the power mode: this machine has no performance profile"
    return 0
  fi
  current="$("$powerprofilesctl_bin" get 2>/dev/null)" || current=""
  [[ "$current" != performance ]] || return 0
  log "Setting the power mode to performance (was ${current:-unknown})"
  if output="$("$powerprofilesctl_bin" set performance 2>&1)"; then
    changed=$((changed + 1))
    return 0
  fi
  power_warned=1
  warn "Could not set the power mode to performance: ${output##*$'\n'}"
  warn "polkit allows the switch only from the active desktop session. Run ./bin/repo-mise run linux:defaults in a terminal on the desktop, or pick Performance in Settings > Power."
}
apply_power_mode

if [[ "$failed" -gt 0 ]]; then
  warn "${failed} GNOME settings could not be written"
  exit 1
fi
if [[ "$changed" -eq 0 && "$power_warned" == 1 ]]; then
  log "The GNOME settings already match; the power mode is unchanged"
elif [[ "$changed" -eq 0 ]]; then
  log "The GNOME defaults already match"
else
  log "Applied ${changed} GNOME defaults"
fi
