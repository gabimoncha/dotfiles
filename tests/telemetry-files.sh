#!/usr/bin/env bash
# Tests for the Cursor settings that bin/configure-telemetry edits with mise.
# They run on macOS or Linux with the real mise. HOME, the app folder, and the
# logs are temporary folders with nothing linked into them. `env -i` and stubs
# for the other tools that the script configures keep every real setting as it is.
#
# Usage: tests/telemetry-files.sh

set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mise_bin="${MISE_INSTALL_PATH:-$HOME/.local/bin/mise}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/telemetry-files-test.XXXXXX")"
tmp="$(CDPATH='' cd -- "$tmp" && pwd -P)" || exit
trap 'chmod -R u+rwX "$tmp"; rm -rf "$tmp"' EXIT
tests=0
failed=0
extra=()
mkdir "${tmp}/bin"
for tool in brew vercel gcloud eas turbo; do ln -s /usr/bin/true "${tmp}/bin/${tool}"; done

# One fresh home per test.
setup_world() {
  tests=$((tests + 1))
  name="$1"
  world="${tmp}/world${tests}"
  home="${world}/home"
  settings="${home}/Library/Application Support/Cursor/User/settings.json"
  argv="${home}/.cursor/argv.json"
  mkdir -p "$(dirname "$settings")" "$(dirname "$argv")" "${world}/apps/Grok Build.app" "${world}/tmp"
  printf '{\n  "enable-crash-reporter": false\n}\n' >"$argv"
}

run() {
  env -i HOME="$home" PATH="${tmp}/bin:/usr/bin:/bin" TMPDIR="${world}/tmp" MISE_INSTALL_PATH="$mise_bin" \
    DOTFILES_APPLICATIONS_DIR="${world}/apps" DOTFILES_SETUP_RUN_ROOT="${world}/logs" \
    ${extra[@]+"${extra[@]}"} \
    "${repo_root}/bin/configure-telemetry" "$@" >"${world}/out" 2>&1
  code=$?
}

bad() {
  printf 'not ok: %s: %s\n' "$name" "$1" >&2
  sed 's/^/  /' "${world}/out" >&2
  failed=$((failed + 1))
}
expect_code() { [[ "$code" == "$1" ]] || bad "exit status $code, not $1"; }
expect_text() { [[ "$(cat "$1")" == "$2" ]] || bad "unexpected content in ${1##*/}: $(cat "$1")"; }
file_mode() {
  if [[ "$(uname -s)" == Darwin ]]; then /usr/bin/stat -f %Lp "$1"; else stat -c %a "$1"; fi
}
expect_mode() { [[ "$(file_mode "$1")" == "$2" ]] || bad "mode $(file_mode "$1") on ${1##*/}, not $2"; }
backups() { find "${home}/.dotfiles-backups" -type f 2>/dev/null; }
expect_no_backup() { [[ -z "$(backups)" ]] || bad "made a backup"; }
expect_backup() {
  local file
  file="$(backups)"
  [[ -f "$file" ]] || {
    bad "expected one backup, found: ${file:-none}"
    return
  }
  expect_text "$file" "$1"
  expect_mode "$file" 600
}
# No temporary file stays next to a target or in TMPDIR.
expect_clean() {
  local left
  left="$(find "$home" "${world}/tmp" \( -name '.telemetry-*' -o -name 'dotfiles-telemetry.*' \) 2>/dev/null)"
  [[ -z "$left" ]] || bad "left temporary files: $left"
}

setup_world 'changes the value and keeps comments, trailing commas, and other keys'
before='// top
{
  "a": [1, 2,], // list
  /* level */ "telemetry.telemetryLevel": "all", // why
  "nested": { "telemetry.telemetryLevel": "all" },
}'
printf '%s\n' "$before" >"$settings"
chmod 640 "$settings"
run
expect_code 0
expect_text "$settings" "${before/\"all\", \/\/ why/\"off\", // why}"
expect_mode "$settings" 640
expect_backup "$before"
expect_clean

setup_world 'adds a missing key'
printf '{\n  // mine\n  "a": 1\n}\n' >"$settings"
run
expect_code 0
expect_text "$settings" '{
  // mine
  "a": 1,
  "telemetry.telemetryLevel": "off"
}'
expect_clean

setup_world 'writes nothing when nothing changes'
printf '{ "telemetry.telemetryLevel": "off", /* c */ }' >"$settings"
touch -t 202001010000 "$settings"
inode="$(ls -i "$settings")"
run
expect_code 0
[[ "$(ls -i "$settings")" == "$inode" && ! "$settings" -nt "$argv" ]] || bad 'replaced the file'
[[ -z "$(find "$settings" -mtime -1)" ]] || bad 'wrote the file'
expect_no_backup
expect_clean

setup_world 'creates a missing file as private'
rmdir "$(dirname "$settings")"
run
expect_code 0
expect_text "$settings" '{
  "telemetry.telemetryLevel": "off"
}'
expect_mode "$settings" 600
expect_no_backup
expect_clean

setup_world 'edits the file behind a link and keeps the link'
mkdir "${home}/real"
printf '{ "a": 1 }\n' >"${home}/real/settings.json"
ln -s "${home}/real/settings.json" "$settings"
run
expect_code 0
[[ "$(readlink "$settings")" == "${home}/real/settings.json" ]] || bad 'replaced the link'
grep -q '"telemetry.telemetryLevel": "off"' "${home}/real/settings.json" || bad 'did not change the file'
expect_backup '{ "a": 1 }'
expect_clean

setup_world 'refuses a link to a missing file'
ln -s "${home}/real/settings.json" "$settings"
run
expect_code 1
[[ -L "$settings" && ! -e "${home}/real" ]] || bad 'changed the link or its target'
expect_clean

setup_world 'keeps a file that does not parse, and still edits the other file'
printf '{ "secret-value": tru' >"$settings"
printf '{}\n' >"$argv"
run
expect_code 1
expect_text "$settings" '{ "secret-value": tru'
grep -q '"enable-crash-reporter": false' "$argv" || bad 'did not edit argv.json'
grep -q secret-value "${world}/out" && bad 'printed the content of the file'
expect_clean

setup_world 'keeps the file when the write fails'
printf '{ "a": 1 }\n' >"$settings"
chmod 500 "$(dirname "$settings")"
if [[ "$(id -u)" == 0 ]]; then
  printf 'skipped: %s: root can write to every folder\n' "$name"
else
  run
  expect_code 1
  expect_text "$settings" '{ "a": 1 }'
  expect_clean
fi

setup_world 'ignores the mise configs above the temporary folder and the MISE_ variables of the caller'
printf '{ "a": 1 }\n' >"$settings"
for config in mise.toml mise.other.toml; do
  printf '[dotfiles]\n"%s/escaped" = { content = "x" }\n' "$world" >"${world}/tmp/${config}"
done
extra=(MISE_PROFILE=other MISE_LOG_FILE="${world}/mise.log" MISE_LOG_FILE_LEVEL=trace)
run
extra=()
expect_code 0
grep -q '"telemetry.telemetryLevel": "off"' "$settings" || bad 'did not change the file'
[[ ! -e "${world}/escaped" ]] || bad 'applied a config from outside the temporary folder'
if grep -qs dotfiles-telemetry "${world}/mise.log"; then bad 'logged the merge to the file of the caller'; fi
expect_clean

setup_world 'a dry run changes nothing'
printf '{ "a": 1 }\n' >"$settings"
run --dry-run
expect_code 0
expect_text "$settings" '{ "a": 1 }'
grep -q "Would configure cursor telemetry in ${settings}" "${world}/out" || bad 'did not name the file'
expect_no_backup
expect_clean

printf '%s tests, %s failed\n' "$tests" "$failed"
[[ "$failed" == 0 ]]
