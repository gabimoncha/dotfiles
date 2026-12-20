#!/usr/bin/env bash
# Tests for linux/defaults.sh. They run on macOS or Linux with stub commands,
# so nothing changes the machine: uname, id, gsettings, powerprofilesctl, and
# dbus-run-session are stubs, and their state is in a temporary folder. HOME
# is a temporary folder with nothing linked into it.
#
# Usage: tests/linux-defaults.sh

set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="${repo_root}/linux/defaults.sh"
tests=0
failed=0

tmp="$(mktemp -d "${TMPDIR:-/tmp}/linux-defaults-test.XXXXXX")"
# A Unix socket path has a short limit, and the macOS TMPDIR is long.
sockets="$(mktemp -d /tmp/ldt.XXXXXX)"
trap 'rm -rf "$tmp" "$sockets"' EXIT

# Every key that the script writes, with the GVariant text it writes.
expected_sets="org.gnome.desktop.input-sources xkb-options ['ctrl:nocaps']
org.gnome.desktop.input-sources sources [('xkb', 'us')]
org.gnome.desktop.peripherals.keyboard delay uint32 225
org.gnome.desktop.peripherals.keyboard repeat-interval uint32 30
org.gnome.desktop.interface color-scheme 'prefer-dark'
org.gnome.desktop.interface accent-color 'orange'
org.gnome.desktop.background picture-uri 'file://@WALLPAPER@'
org.gnome.desktop.background picture-uri-dark 'file://@WALLPAPER@'
org.gnome.desktop.peripherals.mouse natural-scroll true
org.gnome.desktop.peripherals.mouse speed 1.0
org.gnome.desktop.peripherals.touchpad natural-scroll true
org.gnome.desktop.peripherals.touchpad speed 1.0
org.gtk.gtk4.Settings.FileChooser show-hidden true
org.gtk.Settings.FileChooser show-hidden true
org.gnome.nautilus.preferences default-folder-viewer 'list-view'
org.gnome.mutter dynamic-workspaces false
org.gnome.desktop.wm.preferences num-workspaces 1
org.gnome.desktop.session idle-delay uint32 0
org.gnome.shell.extensions.dash-to-dock dock-position 'BOTTOM'
org.gnome.shell.extensions.dash-to-dock extend-height false
org.gnome.shell.extensions.dash-to-dock dock-fixed false
org.gnome.shell.extensions.dash-to-dock autohide true
org.gnome.shell.extensions.dash-to-dock dash-max-icon-size 36
org.gnome.desktop.interface clock-show-weekday true
org.gnome.desktop.interface clock-show-date true"

# One fresh world per test. The gsettings stub keeps one folder per schema
# and one file per key, which holds the value; a new key reads 'stock'.
setup_world() {
  world="${tmp}/world${tests}"
  stubs="${world}/stubs"
  state="${world}/state"
  mkdir -p "$stubs" "${world}/home" "${state}/schemas" "${world}/run"
  calls="${world}/calls.log"
  : >"$calls"
  wallpaper="${world}/Big_Dipper.jpg"
  : >"$wallpaper"
  printf 'balanced\n' >"${state}/profile"

  local line schema key
  while IFS= read -r line; do
    schema="${line%% *}"
    key="${line#* }"
    key="${key%% *}"
    mkdir -p "${state}/schemas/${schema}"
    printf "'stock'\n" >"${state}/schemas/${schema}/${key}"
  done <<<"$expected_sets"
  # Another schema and key, as on a real desktop.
  mkdir -p "${state}/schemas/org.gnome.desktop.privacy"
  printf 'true\n' >"${state}/schemas/org.gnome.desktop.interface/enable-animations"

  cat >"${stubs}/uname" <<'EOF'
#!/bin/bash
echo "${STUB_UNAME_S:-Linux}"
EOF
  cat >"${stubs}/id" <<'EOF'
#!/bin/bash
[[ "$*" == -u ]] && { echo "${STUB_UID:-1000}"; exit 0; }
exit 1
EOF
  cat >"${stubs}/gsettings" <<'EOF'
#!/bin/bash
dir="${STUB_STATE}/schemas"
case "$1" in
  list-schemas) ls "$dir" ;;
  list-keys) [[ -d "${dir}/$2" ]] && ls "${dir}/$2" ;;
  get) cat "${dir}/$2/$3" ;;
  set)
    echo "set $2 $3 $4" >>"$STUB_CALLS"
    echo "bus ${DBUS_SESSION_BUS_ADDRESS:-none} ${XDG_RUNTIME_DIR:-none}" >>"${STUB_STATE}/bus.log"
    [[ "${STUB_SET_RC:-0}" == 0 ]] || exit "$STUB_SET_RC"
    # The memory backend keeps nothing.
    [[ "${STUB_MEMORY_BACKEND:-0}" == 1 ]] || printf '%s\n' "$4" >"${dir}/$2/$3"
    ;;
  *) exit 1 ;;
esac
EOF
  cat >"${stubs}/powerprofilesctl" <<'EOF'
#!/bin/bash
case "$1" in
  list)
    [[ "${STUB_PPD_LIST_RC:-0}" == 0 ]] || exit "$STUB_PPD_LIST_RC"
    current="$(cat "${STUB_STATE}/profile")"
    for profile in ${STUB_PPD_PROFILES:-performance balanced power-saver}; do
      mark=' '
      [[ "$profile" != "$current" ]] || mark='*'
      printf '%s %s:\n    Driver:     stub\n\n' "$mark" "$profile"
    done
    ;;
  get) cat "${STUB_STATE}/profile" ;;
  set)
    echo "powerprofilesctl set $2" >>"$STUB_CALLS"
    if [[ "${STUB_PPD_SET_RC:-0}" != 0 ]]; then
      echo "Traceback (most recent call last):"
      echo "GLib.GError: g-dbus-error-quark: GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: Not authorized"
      exit "$STUB_PPD_SET_RC"
    fi
    printf '%s\n' "$2" >"${STUB_STATE}/profile"
    ;;
  *) exit 1 ;;
esac
EOF
  cat >"${stubs}/dbus-run-session" <<'EOF'
#!/bin/bash
# A second start would be a loop.
grep -qx dbus-run-session "$STUB_CALLS" && { echo "dbus-run-session started twice" >&2; exit 3; }
echo "dbus-run-session" >>"$STUB_CALLS"
[[ "$1" == -- ]] && shift
# A broken dbus-run-session starts the command without a bus address.
[[ "${STUB_PRIVATE_BUS_EMPTY:-0}" == 1 ]] && exec "$@"
DBUS_SESSION_BUS_ADDRESS=unix:path=/private-bus exec "$@"
EOF
  chmod +x "$stubs"/*
}

# Runs the script in the world. Extra NAME=value arguments set or override
# variables. The caller's session bus is /session-bus by default; pass
# DBUS_SESSION_BUS_ADDRESS= for none. The stub user's bus is missing.
in_world() {
  env -i PATH="${stubs}:/usr/bin:/bin" HOME="${world}/home" TMPDIR="${world}" \
    STUB_CALLS="$calls" STUB_STATE="$state" \
    DOTFILES_GSETTINGS="${stubs}/gsettings" \
    DOTFILES_POWERPROFILESCTL="${stubs}/powerprofilesctl" \
    DOTFILES_DBUS_RUN_SESSION="${stubs}/dbus-run-session" \
    DOTFILES_USER_RUNTIME_DIR="${world}/run" \
    DOTFILES_GNOME_WALLPAPER="$wallpaper" \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/session-bus \
    "$@" bash "$script"
}

ok() {
  tests=$((tests + 1))
  printf 'ok %s - %s\n' "$tests" "$1"
}

not_ok() {
  tests=$((tests + 1))
  failed=$((failed + 1))
  printf 'not ok %s - %s\n' "$tests" "$1"
  printf '%s\n' "$output" | sed 's/^/#   /'
  [[ ! -s "$calls" ]] || sed 's/^/#   call: /' "$calls"
}

# expect NAME STATUS PATTERN...: the last run exited STATUS and printed each
# extended regex PATTERN. A pattern that starts with ! must not match.
expect() {
  local name="$1" want="$2" pattern
  shift 2
  if [[ "$rc" != "$want" ]]; then
    not_ok "${name} (exit ${rc}, want ${want})"
    return
  fi
  for pattern in "$@"; do
    if [[ "$pattern" == '!'* ]]; then
      if grep -Eq -- "${pattern#!}" <<<"$output"; then
        not_ok "${name} (unexpected: ${pattern#!})"
        return
      fi
    elif ! grep -Eq -- "$pattern" <<<"$output"; then
      not_ok "${name} (missing: ${pattern})"
      return
    fi
  done
  ok "$name"
}

run_world() {
  output="$(in_world "$@" 2>&1)"
  rc=$?
}

# expect_calls NAME WANT: the commands that would change the machine are
# exactly WANT, in order.
expect_calls() {
  if [[ "$(cat "$calls")" == "$2" ]]; then
    ok "$1"
  else
    output="want:
$2"
    not_ok "$1"
  fi
}

sets_for() {
  local line
  while IFS= read -r line; do
    printf 'set %s\n' "${line//@WALLPAPER@/$1}"
  done <<<"$expected_sets"
}

# Removes the lines that match a fixed string from a call list.
without() {
  grep -Fv -- "$2" <<<"$1"
}

# 1. A new desktop: every key is written, then the power mode.
setup_world
run_world
expect "a new desktop gets every default" 0 'Applied 26 GNOME defaults' '!Skipping'
expect_calls "every key and value, then the power mode" "$(sets_for "$wallpaper")
powerprofilesctl set performance"

# 2. A rerun with matching values writes nothing.
: >"$calls"
run_world
expect "a rerun reports that the defaults match" 0 'The GNOME defaults already match' '!Setting'
expect_calls "a rerun makes no set call" ""

# 3. One value changed in Settings: a rerun writes only that key.
printf "'default'\n" >"${state}/schemas/org.gnome.desktop.interface/color-scheme"
: >"$calls"
run_world
expect "a rerun names the one changed key" 0 "Setting org.gnome.desktop.interface color-scheme to 'prefer-dark' \(was 'default'\)" 'Applied 1 GNOME defaults'
expect_calls "a rerun writes only the changed key" "set org.gnome.desktop.interface color-scheme 'prefer-dark'"

# 4. Not Linux, no gsettings, or no GNOME schemas: nothing changes, exit 0.
setup_world
run_world STUB_UNAME_S=Darwin
expect "macOS changes nothing" 0 'this is not Linux'
run_world DOTFILES_GSETTINGS="${world}/no-gsettings"
expect "a host without gsettings changes nothing" 0 'gsettings is not installed'
rm -rf "${state}/schemas/org.gnome.desktop.interface"
run_world
expect "a host without the GNOME schemas changes nothing" 0 'the GNOME schemas are not installed'
expect_calls "no GNOME means no set call" ""

# 5. Root is refused, because root has its own settings.
setup_world
run_world STUB_UID=0
expect "root is refused" 1 'not as root'
expect_calls "root makes no set call" ""

# 6. No Ubuntu Dock schema: its keys are skipped with one line.
setup_world
rm -rf "${state}/schemas/org.gnome.shell.extensions.dash-to-dock"
run_world
expect "a desktop without the dock skips its keys" 0 \
  'Skipping org.gnome.shell.extensions.dash-to-dock: this machine has no such schema' 'Applied 21 GNOME defaults'
if [[ "$(grep -c 'dash-to-dock' <<<"$output")" == 1 ]] && ! grep -q dash-to-dock "$calls"; then
  ok "the missing dock schema is named once and never written"
else
  not_ok "the missing dock schema is named once and never written"
fi

# 7. An older GNOME without accent-color: the key is skipped.
setup_world
rm "${state}/schemas/org.gnome.desktop.interface/accent-color"
run_world
expect "a missing key is skipped" 0 'Skipping org.gnome.desktop.interface accent-color: this GNOME version has no such key'
expect_calls "a missing key is never written" "$(without "$(sets_for "$wallpaper")" accent-color)
powerprofilesctl set performance"

# 8. A missing wallpaper file: both wallpaper keys are skipped.
setup_world
rm "$wallpaper"
run_world
expect "a missing wallpaper is skipped" 0 "Skipping the wallpaper: ${wallpaper} does not exist"
if grep -q picture-uri "$calls"; then not_ok "a missing wallpaper is never written"; else ok "a missing wallpaper is never written"; fi

# 9. The power mode: no performance profile, no powerprofilesctl, no daemon,
# a denied switch, and an already-set profile.
setup_world
run_world STUB_PPD_PROFILES="balanced power-saver"
expect "no performance profile is skipped" 0 'this machine has no performance profile'
if grep -q powerprofilesctl "$calls"; then not_ok "no performance profile means no switch"; else ok "no performance profile means no switch"; fi
setup_world
run_world DOTFILES_POWERPROFILESCTL="${world}/no-powerprofilesctl"
expect "a host without powerprofilesctl is skipped" 0 'powerprofilesctl is not installed'
setup_world
run_world STUB_PPD_LIST_RC=1
expect "an unreachable daemon warns and passes" 0 'cannot reach power-profiles-daemon'
run_world STUB_PPD_LIST_RC=1
expect "an unreachable daemon on a rerun does not claim that all matches" 0 \
  'the power mode is unchanged' '!The GNOME defaults already match'
setup_world
run_world STUB_PPD_SET_RC=1
expect "a denied switch warns and passes" 0 \
  'Could not set the power mode to performance: GLib.GError: .*Not authorized' \
  'only from the active desktop session' 'Applied 25 GNOME defaults'
run_world STUB_PPD_SET_RC=1
expect "a denied switch on a rerun does not claim that all matches" 0 \
  'The GNOME settings already match; the power mode is unchanged' '!The GNOME defaults already match'
setup_world
printf 'performance\n' >"${state}/profile"
run_world
expect "a machine in performance mode is left alone" 0 '!power mode'
if grep -q powerprofilesctl "$calls"; then not_ok "performance mode means no switch"; else ok "performance mode means no switch"; fi

# 10. A failed or lost write fails the run, after the other keys.
setup_world
run_world STUB_SET_RC=1
expect "a failed write fails the run" 1 '25 GNOME settings could not be written'
setup_world
run_world STUB_MEMORY_BACKEND=1
expect "a lost write fails the run" 1 'reads .stock. after the write.*Is dconf installed'

# 11. The session bus: the caller's bus, then the user's bus, then a private
# bus, then none.
# bus_log_only LINE: gsettings wrote at least once, and every write saw LINE.
bus_log_only() {
  [[ -s "${state}/bus.log" ]] && ! grep -Fqvx -- "$1" "${state}/bus.log"
}

setup_world
run_world
expect "with a session bus, every default is written" 0 'Applied 26 GNOME defaults' '!session bus at'
if ! bus_log_only 'bus unix:path=/session-bus none'; then
  output="$(cat "${state}/bus.log")"
  not_ok "the caller's session bus is used as it is"
else
  ok "the caller's session bus is used as it is"
fi

setup_world
rmdir "${world}/run"
ln -s "$sockets" "${world}/run"
/usr/bin/ruby -rsocket -e 'UNIXServer.new(ARGV[0]).close' "${sockets}/bus"
run_world DBUS_SESSION_BUS_ADDRESS=
expect "without a bus, the user's bus is used" 0 "Using the user's session bus at ${world}/run/bus"
if ! bus_log_only "bus unix:path=${world}/run/bus ${world}/run" || grep -q dbus-run-session "$calls"; then
  output="$(cat "${state}/bus.log")"
  not_ok "the writes go to the user's bus, with its runtime folder"
else
  ok "the writes go to the user's bus, with its runtime folder"
fi

setup_world
run_world DBUS_SESSION_BUS_ADDRESS=
expect "without any bus, a private bus is used" 0 'writing through a private bus' 'Applied 26 GNOME defaults'
if [[ "$(head -n 1 "$calls")" == dbus-run-session ]] && bus_log_only 'bus unix:path=/private-bus none'; then
  ok "the writes go through dbus-run-session"
else
  output="$(cat "${state}/bus.log")"
  not_ok "the writes go through dbus-run-session"
fi

setup_world
run_world DBUS_SESSION_BUS_ADDRESS= DOTFILES_DBUS_RUN_SESSION="${world}/no-dbus-run-session"
expect "without a bus or dbus-run-session, nothing changes" 0 'no session bus and no dbus-run-session'
expect_calls "no bus means no set call" ""

# 12. A private bus that sets no address does not start another one.
setup_world
run_world DBUS_SESSION_BUS_ADDRESS= STUB_PRIVATE_BUS_EMPTY=1
expect "a second private bus is never started" 0 'no session bus and no dbus-run-session'
expect_calls "dbus-run-session runs once, and nothing is written" "dbus-run-session"

printf '1..%s\n' "$tests"
if [[ "$failed" -gt 0 ]]; then
  printf '%s of %s tests failed.\n' "$failed" "$tests" >&2
  exit 1
fi
