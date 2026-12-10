import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import { Plugin } from "@opencode/plugin";

const guard = join(homedir(), "bin", "agent-secret-guard");
const pathActions = new Set(["read", "edit", "glob", "grep"]);

function check(payload: { path?: string; paths?: string[]; command?: string }): string | null {
  const res = spawnSync(guard, ["--harness", "generic"], {
    input: JSON.stringify(payload),
    encoding: "utf8",
    timeout: 5000,
  });
  if (res.status === 0) return null;
  return res.stderr?.trim() || "Blocked by agent-secret-guard.";
}

export default Plugin.define({
  id: "secret-guard",
  setup(ctx) {
    ctx.permission.hook("evaluate", (event) => {
      if (event.effect === "deny") return;
      const resources = Array.isArray(event.resources) ? event.resources : [];
      if (resources.length === 0) return;
      const reason =
        event.action === "shell"
          ? (resources.map((command) => check({ command })).find(Boolean) ?? null)
          : pathActions.has(event.action)
            ? check({ paths: resources })
            : null;
      if (reason) {
        event.effect = "deny";
        event.message = reason;
      }
    });
    ctx.tool.hook("execute.before", (event) => {
      const input = (event.input ?? {}) as Record<string, unknown>;
      const path =
        typeof input.filePath === "string"
          ? input.filePath
          : typeof input.path === "string"
            ? input.path
            : undefined;
      const command = typeof input.command === "string" ? input.command : undefined;
      if (!path && !command) return;
      const reason = check({ path, command });
      if (reason) throw new Error(reason);
    });
  },
});
