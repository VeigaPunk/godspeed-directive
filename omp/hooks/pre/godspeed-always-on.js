/**
 * OMP user-level extension (natively discovered, hooks/pre/): make the
 * Godspeed posture always-on for every task subagent dispatch, host-wide.
 *
 * Two-tier install:
 *   1. APPEND_SYSTEM.md carries the directive bytes verbatim into every
 *      MAIN session's system prompt. When a host replaces the system prompt,
 *      `before_agent_start` appends the same block unless the marker is
 *      already present.
 *   2. This hook covers the other surface: a `task` subagent is a fresh
 *      session whose system prompt does NOT inherit the append, so a spawn
 *      dispatched without a leading invocation runs godspeed-blind. The
 *      leading `/skill:godspeed` line is the load mechanism — a trailing
 *      `| godspeed` marker is envelope-only and loads nothing. When a
 *      `RULES.md` sits beside `APPEND_SYSTEM.md`, its text is appended to
 *      each task prompt that does not already contain its first line.
 *
 * Both files are optional and read once at load. A missing or blank file
 * disables its injection; any other read error is thrown.
 *
 * Injection is idempotent: each piece is added only when absent, so a second
 * hook doing the same never duplicates it.
 *
 * Scope: the `task` tool, batch (`{context, tasks[]}`) and flat (`{task}`)
 * shapes. Eval-kernel helpers (`agent()`, `workpool()`) emit no `tool_call`
 * and are not covered; callers lead those prompts themselves.
 *
 * Source: https://github.com/VeigaPunk/godspeed-directive
 */

import { readFileSync } from "node:fs";

/** Read a file relative to this hook and trim it; missing returns "". */
function readOptional(url) {
  try {
    return readFileSync(url, "utf8").trim();
  } catch (error) {
    if (error?.code === "ENOENT") return "";
    throw error;
  }
}

const GODSPEED_INVOCATION = "/skill:godspeed";
const GODSPEED_MARKER = "You are a Godspeed-enabled subagent.";

// Both files sit two levels above hooks/pre/; neither is required to exist.
const GODSPEED_BLOCK = readOptional(new URL("../../APPEND_SYSTEM.md", import.meta.url));
const GODSPEED_APPEND = GODSPEED_BLOCK.includes(GODSPEED_MARKER) ? GODSPEED_BLOCK : "";
const TOOLING_DIRECTIVE = readOptional(new URL("../../RULES.md", import.meta.url));
const TOOLING_MARKER = TOOLING_DIRECTIVE.split("\n", 1)[0];

/** True when the text already opens with the invocation (leading blank lines allowed). */
function hasInvocation(text) {
  return typeof text === "string" && /^\s*\/skill:godspeed(?:\s|$)/u.test(text);
}

/**
 * Ensure the leading invocation and, when available, the tooling rules.
 * Non-strings and blank text pass through; repeated injection leaves the prompt unchanged.
 * @returns {{text: unknown, injected: boolean}}
 */
function withInvocation(text) {
  if (typeof text !== "string" || text.trim() === "") {
    return { text, injected: false };
  }
  let result = hasInvocation(text) ? text : `${GODSPEED_INVOCATION}\n\n${text}`;
  if (TOOLING_DIRECTIVE !== "" && !result.includes(TOOLING_MARKER)) {
    result += `\n\n${TOOLING_DIRECTIVE}`;
  }
  return { text: result, injected: result !== text };
}

/**
 * Rewrite a `task` tool input so every spawn in it opens with the invocation.
 * @returns {{input: unknown, injected: number}}
 */
function injectGodspeed(input) {
  if (!input || typeof input !== "object") return { input, injected: 0 };

  if (Array.isArray(input.tasks)) {
    let injected = 0;
    const tasks = input.tasks.map((item) => {
      if (!item || typeof item !== "object") return item;
      const result = withInvocation(item.task);
      if (!result.injected) return item;
      injected += 1;
      return { ...item, task: result.text };
    });
    if (injected === 0) return { input, injected: 0 };
    return { input: { ...input, tasks }, injected };
  }

  if (typeof input.task === "string") {
    const result = withInvocation(input.task);
    if (!result.injected) return { input, injected: 0 };
    return { input: { ...input, task: result.text }, injected: 1 };
  }

  return { input, injected: 0 };
}

export default function godspeedAlwaysOn(pi) {
  pi.setLabel?.("godspeed always-on");

  pi.on("before_agent_start", async (event) => {
    if (GODSPEED_APPEND === "") return;
    const prompt = event?.systemPrompt;
    if (prompt === undefined) return;
    const parts = typeof prompt === "string" ? [prompt] : prompt;
    if (parts.some((part) => typeof part === "string" && part.includes(GODSPEED_MARKER))) return;
    return { systemPrompt: [...parts, GODSPEED_APPEND] };
  });

  pi.on("tool_call", async (event) => {
    if (event?.toolName !== "task") return;
    const { input, injected } = injectGodspeed(event.input);
    if (injected === 0) return;
    // Returning `input` replaces the arguments the tool executes with.
    return { input };
  });
}
