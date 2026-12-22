#!/usr/bin/env bash
# Exercise both T3 settings files without reading the user's T3 home.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

save() {
  /usr/bin/ruby bin/lib/settings-sync.rb "$1" "$1" "$work/live.json" "$work/saved.json"
}

cat >"$work/live.json" <<'JSON'
{
  "threadGroupsEnabled": true,
  "enableDeviceSupport": true,
  "enableAgentDeviceAccess": true,
  "deviceOnboardingCompleted": true,
  "deviceHosts": [{"name": "local"}],
  "defaultModelSelection": {"instanceId":"a","model":"new","options":[{"id":"effort","value":"high"}]},
  "textGenerationModelSelection": {"instanceId":"b","model":"text"},
  "fallbackModelSelection": {"instanceId":"c","model":"fallback"},
  "worktreesDirectory": "~/devroot/worktrees",
  "previousWorktreesDirectories": ["/private"],
  "removeAgentCreditsOnMerge": true,
  "guestSharingEnabled": true,
  "workflowSkippedRunsKept": 0,
  "agentFeedback": {"mode": "auto", "local": "private"},
  "providerInstances": {"codex": {"usageAccess": "allowed", "config": {"launchArgs": "local"}}},
  "autoUpdateProviders": true,
  "requireConnectDeviceApproval": true,
  "githubStarPromptDismissed": true,
  "providerDisplayNamesMigrated": true,
  "projectSettingsFolded": true,
  "environmentName": "local",
  "secretProviders": {"local": {}},
  "observability": {"local": "private"},
  "disabledSkills": ["private"],
  "speechModelId": "local",
  "mcpServers": {"local": {}},
  "usageLimitSources": ["private"]
}
JSON
save configs/t3/settings.json 2>"$work/warnings"
# Only the unknown agentFeedback field is on neither list.
[[ "$(grep -c "on neither list and were not saved" "$work/warnings")" == 1 ]]
grep -q "under .agentFeedback are on neither list" "$work/warnings"
/usr/bin/ruby -rjson -e '
  s = JSON.parse(File.read(ARGV.first))
  abort "missing flags" unless s["threadGroupsEnabled"] && s["guestSharingEnabled"]
  abort "missing device switches" unless s["enableDeviceSupport"] && s["enableAgentDeviceAccess"]
  abort "leaked device state" if s.key?("deviceOnboardingCompleted") || s.key?("deviceHosts")
  abort "missing source control settings" unless s["worktreesDirectory"] == "~/devroot/worktrees" && s["removeAgentCreditsOnMerge"]
  abort "leaked folder history" if s.key?("previousWorktreesDirectories")
  live = JSON.parse(File.read(ARGV.last))
  %w[defaultModelSelection textGenerationModelSelection fallbackModelSelection].each do |key|
    abort "wrong model" unless s[key] == {"options" => []}.merge(live[key])
  end
  abort "wrong retention" unless s["workflowSkippedRunsKept"] == 0
  abort "missing reset" unless s["workflowsEnabled"] == false
  abort "wrong feedback" unless s["agentFeedback"] == {"mode" => "auto"}
  abort "lost provider" unless s.dig("providerInstances", "codex", "config", "launchArgs").to_s.include?("cliproxyapi")
  abort "private data" if s.key?("mcpServers") || s.key?("usageLimitSources")
  abort "missing server settings" unless s["autoUpdateProviders"] && s["requireConnectDeviceApproval"] && s["githubStarPromptDismissed"]
  abort "missing usage access" unless s.dig("providerInstances", "codex", "usageAccess") == "allowed"
  abort "leaked server state" if %w[providerDisplayNamesMigrated projectSettingsFolded environmentName secretProviders observability disabledSkills speechModelId].any? { |key| s.key?(key) }
' "$work/saved.json" "$work/live.json"

echo '{}' >"$work/live.json"
save configs/t3/settings.json
/usr/bin/ruby -rjson -e '
  s = JSON.parse(File.read(ARGV.first))
  abort "partial model" if s.key?("fallbackModelSelection")
  abort "missing device resets" unless s["enableDeviceSupport"] == false && s["enableAgentDeviceAccess"] == false
  abort "missing server resets" unless s["autoUpdateProviders"] == false && s["requireConnectDeviceApproval"] == false
  abort "missing interval resets" unless s["automaticGitFetchInterval"] == 30000 && s["providerHealthRefreshInterval"] == 300000 && s.dig("backgroundActivity", "profile") == "balanced"
  abort "missing default resets" unless s["enableProviderUpdateChecks"] == true && s["defaultRuntimeMode"] == "full-access" && s.dig("storageCleanup", "worktreeKeepWhen") == "uncommitted-changes"
  abort "missing switch resets" unless s["reviewGuidesEnabled"] == false && s.dig("storageCleanup", "worktreeOnMerge") == false
  abort "created an instance" if s.fetch("providerInstances", {}).any? { |_, i| i.key?("driver") || i.key?("usageAccess") }
  abort "bad defaults" unless s["workflowSkippedRunsKept"] == 500 && s["worktreesDirectory"] == "" && s["agentFeedback"] == {"mode" => "off"}
' "$work/saved.json"
echo '{"worktreesDirectory":"/private/path"}' >"$work/live.json"
if save configs/t3/settings.json 2>"$work/error"; then
  echo "accepted an absolute path" >&2
  exit 1
fi
grep -q 'worktreesDirectory holds a local path' "$work/error"

echo '{"threadPopoutWindowsEnabled":true,"local":"private"}' >"$work/live.json"
save configs/t3/client/client-settings.json
/usr/bin/ruby -rjson -e '
  s = JSON.parse(File.read(ARGV.first))
  abort "missing desktop flag" unless s["threadPopoutWindowsEnabled"]
  abort "missing desktop reset" unless s["sidebarThreadGroupTint"] == false && s["notificationsOnlyWhenNeeded"] == false
  abort "unexpected desktop data" if s.key?("local") || s.key?("workflowsEnabled")
' "$work/saved.json"
echo '{"notificationsOnlyWhenNeeded":true}' >"$work/live.json"
save configs/t3/client/client-settings.json
grep -q '"notificationsOnlyWhenNeeded": true' "$work/saved.json"

# Run the timer against a temporary T3 home. Record only its target filenames.
mkdir -p "$work/bin" "$work/.t3/userdata"
cp bin/autosave-t3-settings "$work/bin/"
cat >"$work/bin/save-settings" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$HOME/calls"
SH
chmod +x "$work/bin/save-settings"
run_timer() { HOME="$work" bash "$work/bin/autosave-t3-settings"; }
run_timer
echo '{}' >"$work/.t3/userdata/settings.json"
run_timer
run_timer
echo '{}' >"$work/.t3/userdata/client-settings.json"
run_timer
echo '{"sidebarThreadGroupTint":true}' >"$work/.t3/userdata/client-settings.json"
run_timer
run_timer
[[ "$(grep -c '/settings.json$' "$work/calls")" == 3 ]]
[[ "$(grep -c '/client-settings.json$' "$work/calls")" == 2 ]]
