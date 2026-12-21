# Shell usage

Zsh entrypoints load modules from `configs/zsh/`: environment for every
shell, profile/PATH for login shells, and interactive tools, aliases and
functions for interactive shells. Optional integrations use installed
executables; prompt startup does not provision tools or fetch credentials.
Open a new terminal after changing configuration.

## Local configuration and accounts

Put local exports in ignored `~/.config/local/*.zsh` or `local/*.zsh` files.
Interactive zsh loads each one. On a fleet host, fleet writes the secret files
there from Infisical.
Use the zsh `path` array for tracked PATH changes; keep private values out of Git.

Git commit identity, SSH identity, and GitHub API identity are separate.
Use `~/.gitconfig.local` for conditional Git identities and `~/.ssh/config`
for per-account hosts. The managed `~/bin/gh` wrapper selects a stored API
account for one command without switching the global active account:

```bash
cp local/github-account-routing.example local/github-account-routing
```

Edit the copy with tab-separated values. `default` selects the usual account;
`route` maps a directory to another account. Linked worktrees also match through
the shared Git directory. `gh auth` and explicit `GH_TOKEN`/`GITHUB_TOKEN`
bypass routing. Git push/pull use SSH configuration independently.

### A local gh wrapper

A host can run its own step before the GitHub CLI, for example a headless
Linux devstation that unlocks a separate keyring. Put the wrapper in `local/`
and link both `~/bin/gh` and `~/bin/dotfiles-gh-real` to it from the ignored
`mise.local.toml` at the repository root:

```bash
cp local/gh-wrapper.example local/gh-wrapper
chmod 700 local/gh-wrapper
cp local/mise.local.toml.example mise.local.toml
./bin/link-dotfiles --dry-run
```

If `mise.local.toml` exists, add the two entries to it instead. mise lets a
local file replace an entry with the same target, so setup,
`./bin/link-dotfiles`, and `mise run dot:apply` keep the links. A host without
the file keeps the links to `configs/gh`. The wrapper runs `configs/gh/gh` or
`configs/gh/dotfiles-gh-real` after its step, so routing, the token lookup of
mise, and `bin/auth-setup` work as before.

mise tasks and `mise exec` put mise's own gh ahead of `~/bin` on `PATH`, so
they skip the wrapper. Setup's `gh_extensions` step runs such a task. Send
them through the wrapper with a
[command wrapper](https://mise.jdx.dev/dev-tools/shims.html#command-wrappers)
in the ignored `configs/mise/config/config.local.toml` of the main checkout,
then run `mise reshim`:

```toml
[wrappers]
gh = "{{ env.HOME }}/bin/gh"
```

## Command helpers

Run `use-my-mac` (or `help`) for the searchable command menu. It copies commands
and can execute the selected entry after confirmation. Implementations are in
[functions.zsh](configs/zsh/functions.zsh) and
[aliases.zsh](configs/zsh/aliases.zsh).

`commit-ai` / `gcai` asks Codex for a Conventional Commit subject from the staged
patch, then opens it in Neovim before Git hooks run. Save with `:wq` to commit
using the edited message; quit the untouched buffer with `:q` to abort.
The helper runs Codex ephemerally in a read-only sandbox.

## Package runners

`npx` / `px` uses mise's resolved `[settings.npm].package_manager` setting.
The global choice is Bun; projects can override it to pnpm or aube.
Bun delegates to `bunx`; pnpm uses a `node_modules/.bin` command of the
project or its workspace root when present, otherwise `pnpm dlx`. Both
commands are executables in `~/bin`
([configs/npx/npx](configs/npx/npx)), so every shell, agent, and script gets
them. In a project that selects `npm` or `yarn`, `npx` stops with an error. Run
`sfw npm exec -- <package>` there for the npx of npm.
`bunx` does not support the `-c` flag of npx. `bx` selects Bun
explicitly, in interactive zsh only.

Interactive aliases wrap `npm`, `pnpm`, `yarn`, `pip`, `uv`, and `cargo` with
Socket Firewall Free when it is available. `command <tool>` bypasses an alias.
Bun/Bunx and noninteractive installers do not inherit that protection.
See [execution policy](SECURITY.md#what-setup-trusts) for its limits.
When shims are absent from PATH, use `mise exec -- <command>`.

## Remote sessions

An interactive SSH login starts a plain shell. To keep a session running
when the connection drops, open the host in Rex. Its server keeps the
session on that host.

## Android

On macOS, the configuration sets `JAVA_HOME` to Zulu 17 and `ANDROID_HOME` to
`~/Library/Android/sdk`. It adds the JDK, emulator, platform-tools, and
`cmdline-tools/latest/bin` paths, so `adb` and `sdkmanager` come from the SDK.
`./bin/install-mobile-dev` installs the packages in
[android-sdk.txt](apps/android-sdk.txt), including the emulator. Install
system images with `sdkmanager` or in Android Studio. `sdkmanager` runs through the
Android CLI (`android`), and `~/.androidrc` turns off its metrics.
To inspect the debug signing SHA-1:

```bash
keytool -list -v -keystore "$HOME/.android/debug.keystore" -alias androiddebugkey -storepass android -keypass android
```

## Coding agent updates

`harness update` updates Codex, Claude Code, Pi and its packages, OpenCode v2,
and Cursor Agent. Vendor updates run in parallel. After the Codex CLI, it
updates the Codex background server (`codex app-server daemon update`) where
Codex installed one. That update can stop a running Codex session. The T3 Code desktop app
updates itself and its `t3` command. On Linux, the T3 app updates the T3
server. A failure does not stop other
updates, and the command returns nonzero when any update fails.

In interactive zsh, the `mise` helper runs the updater for installed agents
after a successful `mise install`, `mise up`, or `mise up --local`.
It also runs when no mise tools change. After `mise install` without tool
names, the helper first deletes the unused versions of the tools in the global
config (`mise prune --tools TOOL...`). `mise up` removes the version it
replaced after 24 hours. Help and dry-run commands do not
update agents. `command mise` bypasses the shell helper and does not update
agents. Package resolution, `mise exec`, and shim calls do not start agent updates.
