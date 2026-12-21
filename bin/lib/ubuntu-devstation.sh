#!/usr/bin/env bash
# Read-only state checks shared by bin/install-ubuntu-devstation and
# bin/check-ubuntu-devstation: the opt-in USB, KVM, emulator, and Docker
# preparation of a native Ubuntu Desktop 26.04 devstation on x86_64.
# Callers set repo_root and source bin/lib/mobile-state.sh and
# bin/lib/standalone.sh first.
#
# The DOTFILES_* paths below exist for tests. Real runs use the defaults.
# shellcheck disable=SC2034,SC2154 # The callers read these and set repo_root.

ubuntu_os_release="${DOTFILES_OS_RELEASE:-/etc/os-release}"
ubuntu_cpuinfo="${DOTFILES_CPUINFO:-/proc/cpuinfo}"
ubuntu_kvm_device="${DOTFILES_KVM_DEVICE:-/dev/kvm}"
ubuntu_android_rules="${DOTFILES_ANDROID_UDEV_RULES:-/usr/lib/udev/rules.d/51-android.rules}"

# The steps, in the order that install runs them. The emulator needs KVM.
ubuntu_steps="android-usb kvm emulator docker"

# The emulator image matches platforms;android-37.0 in apps/android-sdk.txt.
# Google lists it in dl.google.com/android/repository/sys-img/google_apis/
# sys-img2-4.xml. sdkmanager installs the newest revision of the package.
ubuntu_system_image="system-images;android-37.0;google_apis;x86_64"
ubuntu_avd_name="devstation-api37"

# docs.docker.com/engine/install/ubuntu, "Uninstall old versions". apt would
# replace or break these, so install stops and names them.
ubuntu_docker_conflicts="docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc"

ubuntu_user() {
  id -un
}

# Prints "ubuntu 26.04" style fields from os-release without sourcing it.
ubuntu_os_field() {
  local key="$1" line value
  [[ -r "$ubuntu_os_release" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == "${key}="* ]] || continue
    value="${line#*=}"
    value="${value#\"}"
    value="${value%\"}"
    printf '%s\n' "$value"
    return 0
  done <"$ubuntu_os_release"
  return 1
}

# Succeeds on Ubuntu 26.04 on x86_64, the only target of these scripts.
# Google publishes the Linux emulator and system images only for x86_64.
ubuntu_platform_supported() {
  [[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] || return 1
  [[ "$(ubuntu_os_field ID)" == ubuntu && "$(ubuntu_os_field VERSION_ID)" == 26.04 ]]
}

ubuntu_platform_description() {
  printf '%s %s on %s %s\n' "$(ubuntu_os_field ID 2>/dev/null || printf unknown)" \
    "$(ubuntu_os_field VERSION_ID 2>/dev/null || printf unknown)" "$(uname -s)" "$(uname -m)"
}

ubuntu_package_installed() {
  [[ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true)" == installed ]]
}

ubuntu_group_exists() {
  getent group "$1" >/dev/null 2>&1
}

# Membership in the group database, which applies at the next login.
ubuntu_user_in_group_db() {
  local group
  for group in $(id -nG "$(ubuntu_user)" 2>/dev/null); do
    [[ "$group" == "$1" ]] && return 0
  done
  return 1
}

# Membership of this process, which a new group gives only after a new login.
ubuntu_session_in_group() {
  local group
  for group in $(id -nG 2>/dev/null); do
    [[ "$group" == "$1" ]] && return 0
  done
  return 1
}

ubuntu_android_rules_installed() {
  [[ -f "$ubuntu_android_rules" ]]
}

# Intel VT-x (vmx) or AMD-V (svm), as Google's acceleration guide checks.
ubuntu_cpu_virtualization() {
  grep -Eq '(^|[[:space:]])(vmx|svm)([[:space:]]|$)' "$ubuntu_cpuinfo" 2>/dev/null
}

ubuntu_kvm_device_present() {
  [[ -e "$ubuntu_kvm_device" ]]
}

ubuntu_kvm_usable() {
  [[ -r "$ubuntu_kvm_device" && -w "$ubuntu_kvm_device" ]]
}

ubuntu_emulator_bin() {
  printf '%s/emulator/emulator\n' "$mobile_android_sdk_root"
}

ubuntu_avdmanager_bin() {
  printf '%s/cmdline-tools/latest/bin/avdmanager\n' "$mobile_android_sdk_root"
}

ubuntu_avd_home() {
  if [[ -n "${ANDROID_AVD_HOME:-}" ]]; then
    printf '%s\n' "$ANDROID_AVD_HOME"
  else
    printf '%s/avd\n' "${ANDROID_USER_HOME:-$HOME/.android}"
  fi
}

ubuntu_avd_exists() {
  [[ -f "$(ubuntu_avd_home)/${ubuntu_avd_name}.ini" ]]
}

# Prints the shared libraries that the emulator's QEMU cannot load, one per
# line. The emulator launcher adds its own lib64 folders, so this does too.
ubuntu_emulator_missing_libs() {
  local root="${mobile_android_sdk_root}/emulator" qemu
  qemu="${root}/qemu/linux-x86_64/qemu-system-x86_64"
  [[ -x "$qemu" ]] || return 0
  LD_LIBRARY_PATH="${root}/lib64:${root}/lib64/qt/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ldd "$qemu" 2>/dev/null |
    awk '/=> not found/ { print $1 }' | sort -u
}

# T3 streams the emulator screen with ffmpeg's libx264 encoder. Like T3's own
# check, this needs a video encoder named libx264, not libx264rgb. The list is
# read whole first: with pipefail, grep -q could end the pipe early.
ubuntu_ffmpeg_has_x264() {
  local encoders
  command -v ffmpeg >/dev/null 2>&1 || return 1
  encoders="$(ffmpeg -hide_banner -encoders 2>/dev/null)" || return 1
  grep -Eq "^[[:space:]]*V[^[:space:]]*[[:space:]]+libx264([[:space:]]|\$)" <<<"$encoders"
}

# emulator -accel-check prints "KVM (version N) is installed and usable."
ubuntu_emulator_accel_ok() {
  local emulator
  emulator="$(ubuntu_emulator_bin)"
  [[ -x "$emulator" ]] || return 1
  "$emulator" -accel-check 2>/dev/null | grep -q 'is installed and usable'
}

ubuntu_docker_conflicts_installed() {
  local package
  for package in $ubuntu_docker_conflicts; do
    ubuntu_package_installed "$package" && printf '%s\n' "$package"
  done
  return 0
}

# The Docker daemon answers this user without sudo.
ubuntu_docker_reachable() {
  command -v docker >/dev/null 2>&1 || return 1
  docker version --format '{{.Server.Version}}' >/dev/null 2>&1
}

# Runs the pinned mise on the root mise files plus one opt-in layer, such as
# ubuntu-docker. This mirrors the project branch of bin/repo-mise, which
# selects only role layers. MISE_ENV holds only the opt-in layer, so mise also
# loads mise.toml and mise.linux.toml but no role file; the callers limit the
# run to packages and services.
ubuntu_mise() {
  local layer="$1" mise_bin
  shift
  mise_bin="${MISE_INSTALL_PATH:-${HOME}/.local/bin/mise}"
  if ! mise_at_pin "$mise_bin"; then
    printf 'mise %s or newer is not at %s. Run ./bin/install-standalone mise.\n' "$pinned_mise_version" "$mise_bin" >&2
    return 127
  fi
  (
    standalone_mise_isolate
    cd "$repo_root" || exit
    MISE_GLOBAL_CONFIG_FILE="${MISE_CONFIG_DIR}/config.toml" MISE_CEILING_PATHS="$(dirname "$repo_root")" \
      MISE_TRUSTED_CONFIG_PATHS="$repo_root" MISE_AUTO_ENV=1 MISE_ENV="$layer" \
      exec "$mise_bin" "$@"
  )
}

# Succeeds when the opt-in layer's packages and services match this machine.
ubuntu_layer_ready() {
  local layer="$1"
  ubuntu_mise "$layer" bootstrap packages status --missing >/dev/null 2>&1 || return 1
  [[ "$layer" != ubuntu-docker ]] || ubuntu_mise "$layer" bootstrap services status --missing >/dev/null 2>&1
}
