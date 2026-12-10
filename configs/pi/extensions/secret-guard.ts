import { spawnSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const guard = join(homedir(), "bin", "agent-secret-guard");
const pathTools = new Set(["read", "write", "edit", "grep", "find", "ls"]);
const dirDefaultTools = new Set(["grep", "find", "ls"]);
const shellTools = new Set(["bash", "powershell"]);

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

export default function (pi: ExtensionAPI) {
  pi.on("tool_call", (event, ctx) => {
    const input = (event.input ?? {}) as Record<string, unknown>;
    const cwd = ctx.cwd || process.cwd();
    if (shellTools.has(event.toolName) && typeof input.command === "string") {
      const reason = check({ command: input.command, cwd });
      if (reason) return { block: true, reason };
      return;
    }
    if (!pathTools.has(event.toolName)) return;
    const explicitPath =
      typeof input.path === "string" && input.path.length > 0 ? input.path : undefined;
    const paths: string[] = [];
    if (explicitPath) {
      paths.push(explicitPath);
    } else if (dirDefaultTools.has(event.toolName)) {
      paths.push(cwd);
    }
    if (typeof input.glob === "string" && input.glob.length > 0) {
      const root = explicitPath || cwd;
      paths.push(input.glob, join(root, input.glob));
    }
    if (paths.length === 0) return;
    const reason = check({ paths, cwd });
    if (reason) return { block: true, reason };
  });

  pi.on("tool_result", (event, ctx) => {
    if (event.toolName !== "grep" || event.isError) return;
    const input = (event.input ?? {}) as Record<string, unknown>;
    const cwd =
      typeof input.path === "string" && input.path.length > 0
        ? input.path
        : ctx.cwd || process.cwd();
    const texts = (Array.isArray(event.content) ? event.content : [])
      .filter((item): item is { type: "text"; text: string } => item?.type === "text")
      .map((item) => item.text);
    const candidates = extractMatchedPaths(texts.join("\n"));
    if (candidates.length === 0) return;
    const reason = check({ paths: candidates, cwd });
    if (reason) {
      return { content: [{ type: "text", text: reason }], isError: true };
    }
  });
}
