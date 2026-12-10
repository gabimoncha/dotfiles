import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import { Plugin } from "@opencode/plugin";

const guard = join(homedir(), "bin", "agent-secret-guard");
const pathActions = new Set(["read", "edit", "glob"]);
const searchTools = new Set(["grep", "glob"]);

function check(payload: {
  path?: string;
  paths?: string[];
  command?: string;
  cwd?: string;
}): string | null {
  const res = spawnSync(guard, ["--harness", "generic"], {
    input: JSON.stringify(payload),
    encoding: "utf8",
    timeout: 5000,
  });
  if (res.status === 0) return null;
  return res.stderr?.trim() || "Blocked by agent-secret-guard.";
}

function extractMatchedPaths(text: string): string[] {
  const paths = new Set<string>();
  for (const line of text.split("\n")) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    const match = trimmed.match(/^([^:]+):\d+:/) ?? trimmed.match(/^([^-]+)-\d+-/);
    if (match?.[1]) {
      paths.add(match[1]);
    } else if (!/\s/.test(trimmed)) {
      paths.add(trimmed);
    }
  }
  return [...paths];
}

export default Plugin.define({
  id: "secret-guard",
  setup(ctx) {
    const baseDir =
      typeof (ctx as { location?: { directory?: string } }).location?.directory === "string"
        ? (ctx as { location: { directory: string } }).location.directory
        : process.cwd();

    ctx.permission.hook("evaluate", (event) => {
      if (event.effect === "deny") return;
      const resources = Array.isArray(event.resources) ? event.resources : [];
      if (resources.length === 0) return;
      const meta = (event.metadata ?? {}) as Record<string, unknown>;
      const cwd =
        typeof meta.workdir === "string"
          ? meta.workdir
          : typeof meta.cwd === "string"
            ? meta.cwd
            : baseDir;
      const reason =
        event.action === "shell"
          ? (resources.map((command) => check({ command, cwd })).find(Boolean) ?? null)
          : pathActions.has(event.action)
            ? check({ paths: resources, cwd })
            : null;
      if (reason) {
        event.effect = "deny";
        event.message = reason;
      }
    });

    ctx.tool.hook("execute.before", (event) => {
      const input = (event.input ?? {}) as Record<string, unknown>;
      const cwd =
        typeof input.workdir === "string"
          ? input.workdir
          : typeof input.cwd === "string"
            ? input.cwd
            : baseDir;
      const paths: string[] = [];
      const explicitPath =
        typeof input.filePath === "string"
          ? input.filePath
          : typeof input.path === "string"
            ? input.path
            : undefined;
      if (explicitPath) {
        paths.push(explicitPath);
      } else if (searchTools.has(event.tool)) {
        paths.push(cwd);
      }
      if (searchTools.has(event.tool) && typeof input.include === "string" && input.include) {
        const root = explicitPath || cwd;
        paths.push(input.include, join(root, input.include));
      }
      const command = typeof input.command === "string" ? input.command : undefined;
      if (paths.length === 0 && !command) return;
      const reason = check({ paths: paths.length > 0 ? paths : undefined, command, cwd });
      if (reason) throw new Error(reason);
    });

    ctx.tool.hook("execute.after", (event) => {
      if (event.tool !== "grep" || event.status !== "completed" || !event.result) return;
      const input = (event.input ?? {}) as Record<string, unknown>;
      const cwd =
        typeof input.path === "string" && input.path
          ? input.path
          : typeof input.cwd === "string"
            ? input.cwd
            : baseDir;
      const output = typeof event.result.output === "string" ? event.result.output : "";
      const candidates = extractMatchedPaths(output);
      if (candidates.length === 0) return;
      const reason = check({ paths: candidates, cwd });
      if (reason) {
        event.result = {
          ...event.result,
          output: reason,
          content: [{ type: "text", text: reason }],
        };
      }
    });
  },
});
