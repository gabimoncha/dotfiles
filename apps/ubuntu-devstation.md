# Ubuntu Desktop devstation: devices, emulator, and Docker

This guide covers an opt-in step for a native Ubuntu Desktop 26.04 devstation
on x86_64, after `./bin/setup` has finished. It prepares:

- USB access to Android phones,
- the Android emulator with KVM, run as your normal user,
- Docker Engine for local Dagger builds.

Setup does not run this step. Nothing here sets up CI runners, pipelines, or
Dagger Cloud.

The Android SDK, including the `emulator` package, comes from
`./bin/install-mobile-dev` during setup. This step adds what setup leaves out.
That is the system packages, the groups, a system image, and an AVD.

## Run it

```sh
./bin/install-ubuntu-devstation --dry-run        # show the plan; change nothing
./bin/install-ubuntu-devstation                  # every step
./bin/install-ubuntu-devstation kvm emulator     # only some steps
./bin/check-ubuntu-devstation                    # read-only readiness check
./bin/check-ubuntu-devstation --project ~/devroot/projects/app docker   # plus the project's Dagger
tests/ubuntu-devstation.sh                       # stub tests; they change nothing
```

Run the script as your normal user. It uses `sudo` only for system changes.
Each step skips work that is already done, so you can run it again after a
failure. `--yes` passes `--yes` to `mise bootstrap` for a run without prompts.
Reboot after group changes. Lingering keeps the systemd user manager alive
across desktop logouts, so T3 can keep its old groups. Run the check from
the agent session after the reboot with the desktop logged out.

The script stops on any system other than Ubuntu 26.04 on x86_64. It also stops
for any role other than `devstation`. A container has no USB devices or KVM of
its own.

## Steps

| Step          | What changes                                                                                                                                                                                      | Owner                                                                                                                  |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| `android-usb` | Installs `android-sdk-platform-tools-common`, which adds the udev rules (`51-android.rules`). Reloads udev when the rules are new. Adds you to `plugdev`.                                         | `mise.ubuntu-android.toml`, then the script for the group                                                              |
| `kvm`         | Checks for VT-x or AMD-V and `/dev/kvm`. Ensures the account belongs to `kvm` so access survives desktop logout.                                                                                  | the script                                                                                                             |
| `emulator`    | Installs `ffmpeg`, whose libx264 encoder T3 uses to stream the emulator. Installs `system-images;android-37.0;google_apis;x86_64` into `ANDROID_HOME`. Creates the `devstation-api37` AVD.        | `mise.ubuntu-emulator.toml`, then the script, through `sdkmanager` and `avdmanager`, as `install-mobile-dev` uses them |
| `docker`      | Adds Docker's apt repository with a pinned key fingerprint. Installs pinned Docker Engine packages. Starts and enables `docker` and `containerd`. Adds no group unless you pass `--docker-group`. | `mise.ubuntu-docker.toml`                                                                                              |

mise applies the three opt-in layers with `MISE_ENV=ubuntu-android`,
`MISE_ENV=ubuntu-emulator`, or `MISE_ENV=ubuntu-docker` and `mise bootstrap --only packages,services`. The
layer is the only env that mise loads, so no role file loads with it. mise
also loads `mise.toml` and `mise.linux.toml`; setup has already installed
their packages. `./bin/repo-mise bootstrap status` does not show these layers.
`./bin/check-ubuntu-devstation` reads them instead.

### USB access to Android phones

The udev rules give known Android vendor IDs mode `0660`, group `plugdev`, and
the `uaccess` tag. The tag covers only the user of the active desktop seat.
Agents that run over SSH, or as a service with no seat, need `plugdev`. That
is why the step adds the group, as Google's device guide does for Ubuntu. Plug
the phone in again after the rules first install. If a phone's vendor is not
in the rules, `adb devices` shows `no permissions`. Report that before you
write a local rule.

### KVM

The emulator needs read and write access to `/dev/kvm`. The `kvm` group
grants only that. The step never loads kernel modules or changes firmware
settings. If the CPU flags or `/dev/kvm` are missing, turn on virtualization
in the firmware and restart. This guide targets a physical host. A VM would
also need nested virtualization and access to the device.

The check runs `emulator -accel-check`, which should say `KVM (version N) is
installed and usable.` It also lists the shared libraries that the emulator's
QEMU cannot load. On Ubuntu Desktop that list is usually empty. When it is
not, find the package for each library with `dpkg -S` or `apt-file search`.

### Docker Engine and Dagger

The packages and the repository match Docker's Ubuntu guide, which lists
Ubuntu 26.04. The versions in `mise.ubuntu-docker.toml` are pinned to
releases that are at least four days old. To raise them, read the dates in
Docker's `resolute` pool and change all five pins in one change. A manual
`apt upgrade` can move past the pins. `./bin/check-ubuntu-devstation docker`
then reports the mismatch.

The step stops if `docker.io`, `podman-docker`, Ubuntu's `containerd` or
`runc`, or another package that conflicts with Docker Engine is installed. It
prints the `apt remove` command but does not run it. Check what uses those
packages first.

**The privilege decision.** The Dagger engine runs as a privileged container
and needs root capabilities such as `CAP_SYS_ADMIN`. Dagger's engine reference
says it cannot run rootless, so rootless Docker is no option. The Dagger CLI
starts the engine through the rootful Docker socket. Any user who can run
Dagger without `sudo` can therefore get root on this machine. The step installs
Engine but adds no one to the `docker` group by default. Choose one of these:

1. Pass `--docker-group`. You and every agent in your account can then run
   Docker and Dagger without `sudo`. That gives root-level privileges. Use it
   only on a machine where your account is already trusted with `sudo`.
2. Keep the default and run Docker with `sudo`. Agents cannot then run Dagger
   builds without a password.

### Dagger CLI with mise

Pin the Dagger CLI in each repository that uses it, not globally. In the
project's `mise.toml`:

```toml
[tools]
dagger = "0.21.12"
```

mise resolves `dagger` to `aqua:dagger/dagger` (registry at the pinned mise
2026.12.6). Version 0.21.12 was released on 2026-11-17. The CLI starts the
matching `registry.dagger.io/engine` image in Docker on first use. Run
`mise install` in the project, then `./bin/check-ubuntu-devstation --project
<dir> docker`.

Dagger sends usage analytics unless `DO_NOT_TRACK=1`
(`analytics/analytics.go` at v0.21.12). `configs/zsh/telemetry.sh` sets it for
login shells. The check fails when a session does not have it, such as a
service that does not read the shell files. Leave `DAGGER_CLOUD_TOKEN` unset.
Use an account without a [saved Cloud login](https://github.com/dagger/dagger/blob/v0.21.12/internal/cloud/auth/auth.go).
The check flags a credentials file without reading or changing it.

## Sources

- [Docker Engine on Ubuntu](https://docs.docker.com/engine/install/ubuntu/) and [post-install steps](https://docs.docker.com/engine/install/linux-postinstall/)
- [Dagger engine configuration, rootless mode](https://docs.dagger.io/reference/configuration/engine/)
- [Android: run apps on a hardware device](https://developer.android.com/studio/run/device) and [emulator acceleration](https://developer.android.com/studio/run/emulator-acceleration)
- [Ubuntu package android-udev-rules (resolute)](https://packages.ubuntu.com/resolute/android-udev-rules)
- mise 2026.12.6: `docs/bootstrap/packages/apt.md`, `docs/bootstrap/services.md`, and `docs/bootstrap/accounts.md`
