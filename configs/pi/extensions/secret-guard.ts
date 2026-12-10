import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const guard = join(homedir(), "bin", "agent-secret-guard");
const pathTools = new Set(["read", "write", "edit", "grep", "find", "ls"]);
const shellTools = new Set(["bash", "powershell"]);

export default function (pi: ExtensionAPI) {
  pi.on("tool_call", (event) => {
    const input = (event.input ?? {}) as Record<string, unknown>;
    const payload =
      shellTools.has(event.toolName) && typeof input.command === "string"
        ? { command: input.command }
        : pathTools.has(event.toolName) && typeof input.path === "string"
          ? { path: input.path }
          : null;
    if (!payload) return;
    const res = spawnSync(guard, ["--harness", "generic"], {
      input: JSON.stringify(payload),
      encoding: "utf8",
      timeout: 5000,
    });
    if (res.status !== 0) {
      return { block: true, reason: res.stderr?.trim() || "Blocked by agent-secret-guard." };
    }
  });
}
