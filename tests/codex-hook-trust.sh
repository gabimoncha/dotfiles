#!/usr/bin/env bash
# Tests that bin/link-dotfiles trusts the hooks in configs/codex/hooks.json, and
# no others, in ~/.codex/config.toml. They run on macOS or Linux with the real
# mise, on a copy of this repository and in temporary homes. When Codex is
# installed, it also reads each home and reports its own trust status.
#
# Usage: tests/codex-hook-trust.sh

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mise_bin="${MISE_INSTALL_PATH:-$HOME/.local/bin/mise}"
codex_bin="$(command -v codex || true)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/codex-hook-trust-test.XXXXXX")"
tmp="$(CDPATH='' cd -- "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

fail() {
  printf 'not ok: %s\n' "$1" >&2
  [[ ! -f "$tmp/out" ]] || sed 's/^/  /' "$tmp/out" >&2
  exit 1
}

# link-dotfiles writes .miserc.local.toml and .local/ next to its sources, so
# it runs in a copy.
repo="$tmp/repo"
mkdir "$repo"
(cd "$repo_root" && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | tar -xf - -C "$repo"

link() {
  env -i HOME="$home" PATH=/usr/bin:/bin TMPDIR="$tmp" MISE_INSTALL_PATH="$mise_bin" \
    DOTFILES_PROFILE=devstation DOTFILES_SETUP_RUN_ROOT="$tmp/logs" \
    "$repo/bin/link-dotfiles" "$@" '~/.codex/hooks.json' '~/.codex/config.toml' >"$tmp/out" 2>&1
}
new_home() {
  home="$tmp/$1"
  config="$home/.codex/config.toml"
  mkdir -p "$home"
}
file_mode() {
  if [[ "$(uname -s)" == Darwin ]]; then /usr/bin/stat -f %Lp "$1"; else stat -c %a "$1"; fi
}
# Prints "<event>:<group>:<hook> <hash>" for each trusted hook of the live file.
trusted() {
  HOOKS="$home/.codex/hooks.json" /usr/bin/ruby -ne '
    $key = $_[/\A\[hooks\.state\."(.*)"\]/, 1].to_s if /\A\[/
    puts "#{$key.delete_prefix(ENV["HOOKS"] + ":")} #{$1}" if /\Atrusted_hash = "(.*)"/ && $key.start_with?(ENV["HOOKS"] + ":")
  ' "$config" | sort
}
# Prints "<event>:<group>:<hook> <status>" for each hook, as Codex sees it.
codex_status() {
  /usr/bin/ruby -rjson -ropen3 -rtimeout -e '
    home, codex = ARGV
    env = {"HOME" => home, "CODEX_HOME" => nil}
    Open3.popen2(env, codex, "app-server", chdir: home, err: File::NULL) do |input, output, process|
      input.puts({id: 1, method: "initialize", params: {clientInfo: {name: "test", version: "0"}}}.to_json)
      input.puts({method: "initialized"}.to_json)
      input.puts({id: 2, method: "hooks/list", params: {cwds: [home]}}.to_json)
      input.flush
      reply = nil
      Timeout.timeout(60) do
        until reply
          row = JSON.parse(output.gets)
          reply = row if row["id"] == 2
        end
      end
      Process.kill("TERM", process.pid)
      reply.fetch("result").fetch("data").flat_map { |row| row["hooks"] }.each do |hook|
        puts "#{hook["key"].split("hooks.json:").last} #{hook["trustStatus"]}"
      end
    end
  ' "$home" "$codex_bin" | sort
}
expect_codex() {
  [[ -n "$codex_bin" ]] || return 0
  local actual
  actual="$(codex_status)"
  [[ "$actual" == "$1" ]] || fail "Codex reports: $actual"
}

# The hooks that this repository ships, in a home with no Codex files. The
# space checks that the key keeps the path as Codex writes it.
new_home 'fresh home'
link || fail 'link-dotfiles failed in a fresh home'
[[ "$(file_mode "$config")" == 600 ]] || fail 'config.toml is not private'
shipped="$(/usr/bin/ruby -rjson -e '
  puts JSON.parse(File.read(ARGV[0]))["hooks"].values.flatten.sum { |group| group["hooks"].size }
' "$repo/configs/codex/hooks.json")"
[[ "$(trusted | wc -l | tr -d ' ')" == "$shipped" ]] || fail 'not every shipped hook is trusted'
[[ -z "$codex_bin" || "$(codex_status | grep -c ' trusted$' || true)" == "$shipped" ]] || fail 'Codex does not trust the shipped hooks'
# bin/save-settings saves config.toml only when the record matches its source.
[[ "$(cat "$repo/.local/settings-sync/.codex_config.toml.sha256")" == "$(/usr/bin/ruby -rdigest -e 'print Digest::SHA256.file(ARGV[0]).hexdigest' "$repo/configs/codex/config.toml")" ]] ||
  fail 'the merge record is not for configs/codex/config.toml'

# Codex 0.179.0 computed these hashes (currentHash in its hooks/list reply).
cat >"$repo/configs/codex/hooks.json" <<'JSON'
{
  "hooks": {
    "PreToolUse": [
      {"matcher": "Bash|apply_patch", "hooks": [
        {"type": "command", "command": "echo \"a\\b\" 'c' <&> é 100% {{ x }}", "timeout": 5},
        {"type": "command", "command": "second", "timeout": 600, "async": true}
      ]},
      {"hooks": [{"type": "command", "command": "third", "timeout": 7, "statusMessage": "Say \"hi\" / ok"}]}
    ],
    "SubagentStop": [
      {"matcher": "", "hooks": [{"type": "command", "command": "fourth", "timeout": 1, "async": false}]},
      {"matcher": null, "hooks": [{"type": "command", "command": "fifth", "timeout": 5, "statusMessage": null}]}
    ]
  }
}
JSON
expected='pre_tool_use:0:0 sha256:01d2ea90a80e34efcb13a34e48f50dec5b66c48e65e61ab778f5606399f39927
pre_tool_use:0:1 sha256:0498b4be691caf0bce7dbaa75a74f62f6fce62b98458465a2df85954074dc4c0
pre_tool_use:1:0 sha256:8862a2de6cf8c555b3ecad7ab540d67a265880f424dfd77b034f21ecf36641f3
subagent_stop:0:0 sha256:d12503b7cd89953dc4d80df90d3fb193ae58c5e16bca1f7a5cf213a8b3d7471a
subagent_stop:1:0 sha256:50a44d939546612405c671677fb18442fcb3ab2fd86bff26f8c9ba9f589602c3'

# A used home: another app's hooks, one of them ahead of ours, an old hash, a
# hook that the user turned off, a repository's hook, and private settings.
new_home used
mkdir "$home/.codex"
cat >"$home/.codex/hooks.json" <<'JSON'
{"hooks": {
  "PreToolUse": [{"hooks": [{"type": "command", "command": "other-app", "timeout": 5}]}],
  "PostToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "other-app", "timeout": 10}]}]
}}
JSON
cat >"$tmp/kept" <<TOML
# A comment of the user.
notify   = ["private"]   # odd spacing
[mcp_servers.private]
command = "true"
env = { TOKEN = 'private-token' }
[model_providers.cliproxyapi]
base_url = "https://proxy.example/v1"
[hooks.state."$home/.codex/hooks.json:pre_tool_use:0:0"]
enabled = false
[hooks.state."/work/repo/.codex/hooks.json:pre_tool_use:0:0"]
trusted_hash = "sha256:repo"
[projects."/work/repo"]
trust_level = "trusted"
TOML
sed '/^enabled = false$/a\
trusted_hash = "sha256:old"
' "$tmp/kept" >"$config"
chmod 600 "$config"
link || fail 'link-dotfiles failed in a used home'
[[ "$(trusted)" == "$expected" ]] || fail "unexpected trust: $(trusted)"
[[ "$(file_mode "$config")" == 600 ]] || fail 'the merge changed the mode of config.toml'
# Each old line stays, in its order. The merge only adds lines and replaces
# the old hash.
diff "$tmp/kept" "$config" >"$tmp/changes" || true
if grep -q '^<' "$tmp/changes"; then fail 'the merge changed other settings'; fi
expect_codex 'post_tool_use:0:0 untrusted
pre_tool_use:0:0 trusted
pre_tool_use:0:1 trusted
pre_tool_use:1:0 trusted
subagent_stop:0:0 trusted
subagent_stop:1:0 trusted'

# A second run changes nothing.
cp "$config" "$tmp/before"
link || fail 'the second run failed'
cmp -s "$tmp/before" "$config" || fail 'the second run changed config.toml'

# When another app takes our position, Codex must not run its hook.
if [[ -n "$codex_bin" ]]; then
  /usr/bin/ruby -rjson -e '
    data = JSON.parse(File.read(ARGV[0]))
    data["hooks"]["SubagentStop"].unshift({"hooks" => [{"type" => "command", "command" => "other-app"}]})
    File.write(ARGV[0], JSON.generate(data))
  ' "$home/.codex/hooks.json"
  codex_status | grep -qx 'subagent_stop:0:0 modified' || fail 'Codex trusts a hook at our position'
fi

# A field that changes how Codex hashes a hook stops the run before a change.
for change in '["PreToolUse"][0]["hooks"][0]["onFailure"] = "block"' \
  '["PreToolUse"][0]["hooks"][0].delete("timeout")' \
  '["SessionEnd"] = hooks["SubagentStop"]'; do
  cp "$repo/configs/codex/hooks.json" "$tmp/hooks.json"
  /usr/bin/ruby -rjson -e '
    data = JSON.parse(File.read(ARGV[0]))
    hooks = data["hooks"]
    eval("hooks" + ARGV[1])
    File.write(ARGV[0], JSON.generate(data))
  ' "$repo/configs/codex/hooks.json" "$change"
  if link --dry-run; then fail "the dry run accepted $change"; fi
  if link; then fail "link-dotfiles accepted $change"; fi
  grep -q 'Nothing changed' "$tmp/out" || fail "link-dotfiles found the problem too late: $change"
  cmp -s "$tmp/before" "$config" || fail "a refused run changed config.toml: $change"
  cp "$tmp/hooks.json" "$repo/configs/codex/hooks.json"
done

[[ -n "$codex_bin" ]] || printf 'Codex is not installed; checked against saved hashes only.\n'
printf 'ok: Codex hook trust\n'
