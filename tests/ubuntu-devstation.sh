#!/usr/bin/env bash
# Tests for bin/install-ubuntu-devstation and bin/check-ubuntu-devstation.
# They run on macOS or Linux with stub commands, so nothing changes the
# machine: sudo, mise, dpkg-query, id, getent, uname, docker, and ldd are
# stubs, and every path is in a temporary folder. HOME is a temporary folder
# with nothing linked into it.
#
# Usage: tests/ubuntu-devstation.sh

set -uo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
install_bin="${repo_root}/bin/install-ubuntu-devstation"
check_bin="${repo_root}/bin/check-ubuntu-devstation"
tests=0
failed=0

tmp="$(mktemp -d "${TMPDIR:-/tmp}/ubuntu-devstation-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

# One fresh world per test: stubs, a fake SDK, a fake /dev/kvm, and a log of
# the commands that would change the machine.
setup_world() {
  world="${tmp}/world${tests}"
  stubs="${world}/stubs"
  mkdir -p "$stubs" "${world}/home" "${world}/sdk" "${world}/state"
  calls="${world}/calls.log"
  : >"$calls"
  ln -s "$(command -v jq)" "$stubs/jq"

  cat >"${stubs}/uname" <<'EOF'
#!/bin/bash
case "${1:-}" in
  -m) echo "${STUB_UNAME_M:-x86_64}" ;;
  *) echo "${STUB_UNAME_S:-Linux}" ;;
esac
EOF
  cat >"${stubs}/id" <<'EOF'
#!/bin/bash
case "$*" in
  -u) echo "${STUB_UID:-1000}" ;;
  -un) echo tester ;;
  -nG) echo "${STUB_SESSION_GROUPS:-tester}" ;;
  "-nG tester") echo "${STUB_DB_GROUPS:-tester}" ;;
  *) exit 1 ;;
esac
EOF
  cat >"${stubs}/getent" <<'EOF'
#!/bin/bash
for group in ${STUB_GROUPS_EXIST:-}; do
  [[ "$2" == "$group" ]] && exit 0
done
exit 2
EOF
  cat >"${stubs}/dpkg-query" <<'EOF'
#!/bin/bash
package="${!#}"
for installed in ${STUB_INSTALLED:-}; do
  [[ "$package" == "$installed" ]] && { printf installed; exit 0; }
done
exit 1
EOF
  cat >"${stubs}/sudo" <<'EOF'
#!/bin/bash
echo "sudo $*" >>"$STUB_CALLS"
EOF
  cat >"${stubs}/docker" <<'EOF'
#!/bin/bash
exit "${STUB_DOCKER_RC:-1}"
EOF
  cat >"${stubs}/ldd" <<'EOF'
#!/bin/bash
echo "	libfake.so.1 => ${STUB_LDD_MISSING:+not found}"
EOF
  # ffmpeg lists libx264 once the emulator layer is installed, as Ubuntu's does.
  cat >"${stubs}/ffmpeg" <<'EOF'
#!/bin/bash
[[ -f "${STUB_STATE}/ready-ubuntu-emulator" ]] || exit 0
if [[ -z "${STUB_NO_X264:-}" ]]; then
  echo " V....D libx264              libx264 H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 (codec h264)"
fi
echo " V....D libx264rgb           libx264 H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 RGB (codec h264)"
EOF
  cat >"${stubs}/dagger" <<'EOF'
#!/bin/bash
echo "dagger v0.21.12"
EOF
  # The pinned mise: status reads a ready flag per layer; apply logs and, for
  # the Android layer, writes the udev rules as the apt package would.
  cat >"${stubs}/mise" <<'EOF'
#!/bin/bash
case "$*" in
  --version) echo "2026.12.10 linux-x64 (2026-12-16)" ;;
  "which dagger") echo "${STUB_DIR}/dagger" ;;
  "ls --current --no-global --json dagger")
    printf '[{"requested_version":"%s","version":"0.21.12","installed":true,"active":true}]\n' "${STUB_PIN:-0.21.12}"
    ;;
  *"status --missing"*) [[ -f "${STUB_STATE}/ready-${MISE_ENV}" ]] ;;
  bootstrap*)
    echo "mise MISE_ENV=${MISE_ENV} $*" >>"$STUB_CALLS"
    if [[ "$*" != *--dry-run* && "$MISE_ENV" == ubuntu-android ]]; then
      : >"$DOTFILES_ANDROID_UDEV_RULES"
    fi
    ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$stubs"/*

  printf 'ID=ubuntu\nVERSION_ID="26.04"\n' >"${world}/os-release"
  printf 'flags\t\t: fpu vme vmx sse\n' >"${world}/cpuinfo"
  : >"${world}/kvm"
  chmod 000 "${world}/kvm"

  # The SDK as bin/install-mobile-dev leaves it: emulator, sdkmanager, avdmanager.
  mkdir -p "${world}/sdk/emulator" "${world}/sdk/cmdline-tools/latest/bin" "${world}/java/bin"
  : >"${world}/sdk/emulator/package.xml"
  # shellcheck disable=SC2016 # The stubs expand these when they run.
  printf '#!/bin/bash\necho "sdkmanager $*" >>"$STUB_CALLS"\n' >"${world}/sdk/cmdline-tools/latest/bin/sdkmanager"
  # shellcheck disable=SC2016
  printf '#!/bin/bash\necho "avdmanager $*" >>"$STUB_CALLS"\n' >"${world}/sdk/cmdline-tools/latest/bin/avdmanager"
  printf '#!/bin/bash\necho "KVM (version 12) is installed and usable."\n' >"${world}/sdk/emulator/emulator"
  printf '#!/bin/bash\n' >"${world}/java/bin/java"
  chmod +x "${world}/sdk/cmdline-tools/latest/bin/"* "${world}/sdk/emulator/emulator" "${world}/java/bin/java"
  printf -- '--no-metrics\n' >"${world}/home/.androidrc"
}

# Runs a script in the world with the stub environment. Extra NAME=value
# arguments before the script set or override variables.
in_world() {
  env -i PATH="${stubs}:/usr/bin:/bin" HOME="${world}/home" TMPDIR="${world}" \
    STUB_CALLS="$calls" STUB_STATE="${world}/state" STUB_DIR="$stubs" \
    STUB_GROUPS_EXIST="plugdev kvm" \
    DOTFILES_PROFILE=devstation \
    DOTFILES_OS_RELEASE="${world}/os-release" DOTFILES_CPUINFO="${world}/cpuinfo" \
    DOTFILES_KVM_DEVICE="${world}/kvm" DOTFILES_ANDROID_UDEV_RULES="${world}/51-android.rules" \
    ANDROID_HOME="${world}/sdk" JAVA_HOME="${world}/java" ANDROID_AVD_HOME="${world}/avd" \
    MISE_INSTALL_PATH="${stubs}/mise" \
    "$@"
}

# Marks everything as installed, so the check passes.
make_ready() {
  : >"${world}/state/ready-ubuntu-android"
  : >"${world}/state/ready-ubuntu-emulator"
  : >"${world}/state/ready-ubuntu-docker"
  : >"${world}/51-android.rules"
  chmod 600 "${world}/kvm"
  mkdir -p "${world}/sdk/system-images/android-37.0/google_apis/x86_64" "${world}/avd"
  : >"${world}/sdk/system-images/android-37.0/google_apis/x86_64/package.xml"
  : >"${world}/avd/devstation-api37.ini"
}

ready_env=(STUB_SESSION_GROUPS="tester plugdev kvm" STUB_DB_GROUPS="tester plugdev kvm" STUB_DOCKER_RC=0)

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

calls_text() {
  cat "$calls"
}

# 1. Not Linux: install stops before anything else.
setup_world
run_world STUB_UNAME_S=Darwin bash "$install_bin" --dry-run
expect "install refuses a non-Linux system" 1 'runs only on Linux'

# 2. Root: install stops.
setup_world
run_world STUB_UID=0 bash "$install_bin" --dry-run
expect "install refuses root" 1 'normal user, not with sudo'

# 3. Another Ubuntu release: install and check stop.
setup_world
printf 'ID=ubuntu\nVERSION_ID="24.04"\n' >"${world}/os-release"
run_world bash "$install_bin" --dry-run
expect "install refuses Ubuntu 24.04" 1 'supports Ubuntu 26.04 on x86_64, not ubuntu 24.04'
run_world bash "$check_bin"
expect "check stops on Ubuntu 24.04" 1 'fail - platform: ubuntu 24.04'

# 4. The container role: install stops.
setup_world
run_world DOTFILES_PROFILE=container bash "$install_bin" --dry-run
expect "install refuses the container role" 1 'not the container role'

# 5. Usage: --docker-group needs the docker step; unknown arguments fail.
setup_world
run_world bash "$install_bin" --dry-run --docker-group kvm
expect "--docker-group without the docker step is a usage error" 2 'needs the docker step'
run_world bash "$install_bin" --bogus
expect "an unknown argument is a usage error" 2 'Usage:'

# 6. Dry run of every step on a new machine: plans the changes, makes none.
setup_world
run_world bash "$install_bin" --dry-run
expect "dry run plans every step" 0 \
  'Applying mise.ubuntu-android.toml: mise bootstrap --only packages,services --dry-run' \
  'dry-run: would run: sudo usermod -aG plugdev tester' \
  'dry-run: would run: sudo usermod -aG kvm tester' \
  'Applying mise.ubuntu-emulator.toml: mise bootstrap --only packages,services --dry-run' \
  'dry-run: would install system-images;android-37.0;google_apis;x86_64' \
  'dry-run: would create AVD devstation-api37' \
  'Applying mise.ubuntu-docker.toml: mise bootstrap --only packages,services --dry-run' \
  '!docker group'
if grep -q '^sudo' "$calls" || grep -q -e '^sdkmanager' -e '^avdmanager' "$calls" ||
  grep -q bootstrap < <(grep -v -- '--dry-run' "$calls"); then
  output="$(calls_text)"
  not_ok "dry run changes nothing"
else
  ok "dry run changes nothing"
fi

# 7. --docker-group is a separate, explicit opt-in with a warning.
setup_world
run_world bash "$install_bin" --dry-run --docker-group docker
expect "--docker-group warns and plans the group" 0 \
  'grants root-level privileges' \
  'would add tester to the docker group once it exists'

# 8. Without --docker-group, docker never adds the group.
setup_world
run_world STUB_GROUPS_EXIST="plugdev kvm docker" bash "$install_bin" docker
expect "docker step without --docker-group adds no group" 1 \
  'cannot reach the Docker daemon without sudo' '!usermod'
if grep -q 'usermod' "$calls"; then
  output="$(calls_text)"
  not_ok "docker step runs no usermod"
else
  ok "docker step runs no usermod"
fi

# 9. A conflicting package stops the docker step before mise runs.
setup_world
run_world STUB_INSTALLED="docker.io runc" bash "$install_bin" docker
expect "a conflicting package stops the docker step" 1 \
  'conflict with Docker Engine: docker.io runc' 'sudo apt remove docker.io runc'
if grep -q 'ubuntu-docker' "$calls"; then
  output="$(calls_text)"
  not_ok "conflicts stop mise"
else
  ok "conflicts stop mise"
fi

# 10. android-usb on a new machine: mise installs the rules, udev reloads, and
# the user joins plugdev and the script asks for a reboot.
setup_world
run_world bash "$install_bin" --yes android-usb
expect "android-usb applies mise, reloads udev, adds plugdev" 0 'Reboot'
want=$'mise MISE_ENV=ubuntu-android bootstrap --only packages,services --yes\nsudo udevadm control --reload-rules\nsudo usermod -aG plugdev tester'
if [[ "$(calls_text)" == "$want" ]]; then
  ok "android-usb runs exactly the expected commands"
else
  output="$(calls_text)"
  not_ok "android-usb runs exactly the expected commands"
fi

# 11. A rerun on a ready machine changes nothing, and the check passes.
setup_world
make_ready
run_world "${ready_env[@]}" bash "$install_bin"
expect "a rerun on a ready machine passes its check" 0 'Ubuntu devstation is ready' '!would'
if [[ -s "$calls" ]]; then
  output="$(calls_text)"
  not_ok "a rerun changes nothing"
else
  ok "a rerun changes nothing"
fi

# 12. emulator on a machine with KVM: installs the image and creates the AVD.
setup_world
run_world bash "$install_bin" emulator
expect "emulator installs the image and creates the AVD" 1 'Creating AVD devstation-api37'
if grep -q 'sdkmanager --sdk_root=.* --install system-images;android-37.0;google_apis;x86_64' "$calls" &&
  grep -q 'avdmanager create avd --name devstation-api37 --package system-images;android-37.0;google_apis;x86_64' "$calls"; then
  ok "emulator runs sdkmanager and avdmanager"
else
  output="$(calls_text)"
  not_ok "emulator runs sdkmanager and avdmanager"
fi
if grep -qx "mise MISE_ENV=ubuntu-emulator bootstrap --only packages,services" "$calls"; then
  ok "emulator applies the ffmpeg layer"
else
  output="$(calls_text)"
  not_ok "emulator applies the ffmpeg layer"
fi

# 13. emulator without the SDK from setup stops.
setup_world
rm "${world}/sdk/emulator/package.xml"
run_world bash "$install_bin" --dry-run emulator
expect "emulator needs install-mobile-dev first" 1 'Run ./bin/install-mobile-dev first'

# 14. kvm without CPU virtualization stops with the firmware hint.
setup_world
printf 'flags\t\t: fpu sse\n' >"${world}/cpuinfo"
run_world bash "$install_bin" --dry-run kvm
expect "kvm needs VT-x or AMD-V" 1 'Turn on virtualization in the firmware'

# 15. check: a group added in the database but not in this session.
setup_world
run_world STUB_DB_GROUPS="tester kvm" bash "$check_bin" kvm
expect "check reports a pending kvm change" 1 'Reboot'
chmod 600 "${world}/kvm"
run_world bash "$install_bin" --dry-run kvm
expect "desktop access alone still needs persistent membership" 0 'would run: sudo usermod -aG kvm tester'
run_world bash "$check_bin" kvm
expect "readable KVM without group access fails" 1 'not in the kvm group'
run_world STUB_SESSION_GROUPS="tester kvm" bash "$check_bin" kvm
expect "stale session membership fails" 1 'not in the kvm group'

# 16. check: missing emulator libraries are named.
setup_world
make_ready
mkdir -p "${world}/sdk/emulator/qemu/linux-x86_64"
printf '#!/bin/bash\n' >"${world}/sdk/emulator/qemu/linux-x86_64/qemu-system-x86_64"
chmod +x "${world}/sdk/emulator/qemu/linux-x86_64/qemu-system-x86_64"
run_world "${ready_env[@]}" STUB_LDD_MISSING=1 bash "$check_bin" emulator
expect "check names missing emulator libraries" 1 'the emulator cannot load: libfake.so.1'

# 16b. check: ffmpeg with only libx264rgb fails, so T3 cannot stream the
# emulator; so does a missing layer.
setup_world
make_ready
run_world "${ready_env[@]}" STUB_NO_X264=1 bash "$check_bin" emulator
expect "check needs ffmpeg with libx264" 1 "ffmpeg with the libx264 encoder is missing"
run_world "${ready_env[@]}" bash "$check_bin" emulator
expect "check passes ffmpeg with libx264" 0 "ffmpeg has the libx264 encoder"
rm "${world}/state/ready-ubuntu-emulator"
run_world "${ready_env[@]}" bash "$check_bin" emulator
expect "check names the missing emulator layer" 1 "mise.ubuntu-emulator.toml packages are missing"

# 17. check --project: the mise-pinned Dagger CLI, no analytics, no Cloud.
setup_world
make_ready
mkdir -p "${world}/project"
run_world "${ready_env[@]}" DO_NOT_TRACK=1 bash "$check_bin" --project "${world}/project" docker
expect "check passes a project with a pinned Dagger" 0 'mise pins the Dagger CLI' 'DO_NOT_TRACK=1'
run_world "${ready_env[@]}" DO_NOT_TRACK=1 STUB_PIN=latest bash "$check_bin" --project "${world}/project" docker
expect "check rejects a floating Dagger version" 1 'pin an exact Dagger version'
run_world "${ready_env[@]}" DAGGER_CLOUD_TOKEN=x bash "$check_bin" --project "${world}/project" docker
expect "check fails with analytics on and a Cloud token" 1 \
  'DO_NOT_TRACK is not 1' 'DAGGER_CLOUD_TOKEN is set'
mkdir -p "${world}/home/.config/dagger"
touch "${world}/home/.config/dagger/credentials.json"
run_world "${ready_env[@]}" DO_NOT_TRACK=1 bash "$check_bin" --project "${world}/project" docker
expect "check rejects a saved Dagger login without a token in the environment" 1 'Dagger Cloud credentials'

# 18. check: the Docker daemon is out of reach without the group.
setup_world
make_ready
run_world STUB_DOCKER_RC=1 bash "$check_bin" docker
expect "check reports an unreachable Docker daemon" 1 'cannot reach the Docker daemon'

printf '1..%s\n' "$tests"
if [[ "$failed" -gt 0 ]]; then
  printf '%s of %s tests failed.\n' "$failed" "$tests" >&2
  exit 1
fi
