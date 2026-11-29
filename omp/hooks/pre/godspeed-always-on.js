/**
 * OMP user-level extension (natively discovered, hooks/pre/): make the
 * Godspeed posture always-on for every task subagent dispatch, host-wide.
 *
 * Two-tier install:
 *   1. APPEND_SYSTEM.md carries the directive bytes verbatim into every
 *      MAIN session's system prompt.
 *   2. This hook covers the other surface: a `task` subagent is a fresh
 *      session whose system prompt does NOT inherit the append, so a spawn
 *      dispatched without a leading invocation runs godspeed-blind. The
 *      leading `/skill:godspeed` line is the load mechanism — a trailing
 *      `| godspeed` marker is envelope-only and loads nothing.
 *
 * Injection is idempotent: a prompt that already opens with the invocation
 * is left alone, so a second hook doing the same never double-prefixes.
 *
 * Scope: the `task` tool, batch (`{context, tasks[]}`) and flat (`{task}`)
 * shapes. Eval-kernel helpers (`agent()`, `workpool()`) emit no `tool_call`
 * and are not covered; callers lead those prompts themselves.
 *
 * Source: https://github.com/VeigaPunk/godspeed-directive
 */

const GODSPEED_INVOCATION = "/skill:godspeed";

/** True when the text already opens with the invocation (leading blank lines allowed). */
function hasInvocation(text) {
  return typeof text === "string" && /^\s*\/skill:godspeed(?:\s|$)/u.test(text);
}

/**
 * Prepend the leading invocation once.
 * Non-strings and blank text pass through; repeated injection leaves the prompt unchanged.
 * @returns {{text: unknown, injected: boolean}}
 */
function withInvocation(text) {
  if (typeof text !== "string" || text.trim() === "" || hasInvocation(text)) {
    return { text, injected: false };
  }
  return { text: `${GODSPEED_INVOCATION}\n\n${text}`, injected: true };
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

  pi.on("tool_call", async (event) => {
    if (event?.toolName !== "task") return;
    const { input, injected } = injectGodspeed(event.input);
    if (injected === 0) return;
    // Returning `input` replaces the arguments the tool executes with.
    return { input };
  });
}
