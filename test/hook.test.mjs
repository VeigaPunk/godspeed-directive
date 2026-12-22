import assert from "node:assert/strict";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";

const TMPDIR = process.env.TMPDIR;
if (!TMPDIR) throw new Error("TMPDIR must be set");

const HOOK_SOURCE = fileURLToPath(
  new URL("../omp/hooks/pre/godspeed-always-on.js", import.meta.url),
);

const INVOCATION = "/skill:godspeed";
const APPEND_MARKER = "You are a Godspeed-enabled subagent.";
const APPEND = `\n\n# Godspeed (always on)\n\n${APPEND_MARKER}\n\n1. **Name the axes.**\n\n`;
const APPEND_TRIMMED = APPEND.trim();
const RULES = `\n# Tooling rules — sandbox\n\nAlways name the axes.\n`;
const RULES_TRIMMED = RULES.trim();
const RULES_MARKER = "# Tooling rules — sandbox";

function makeSandbox(t, { appendSystem, rules } = {}) {
  const dir = mkdtempSync(path.join(TMPDIR, "godspeed-hook-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  mkdirSync(path.join(dir, "hooks", "pre"), { recursive: true });
  const hookPath = path.join(dir, "hooks", "pre", "godspeed-always-on.mjs");
  copyFileSync(HOOK_SOURCE, hookPath);
  if (appendSystem !== undefined) {
    writeFileSync(path.join(dir, "APPEND_SYSTEM.md"), appendSystem);
  }
  if (rules === "dir") {
    mkdirSync(path.join(dir, "RULES.md"));
  } else if (rules !== undefined) {
    writeFileSync(path.join(dir, "RULES.md"), rules);
  }
  return hookPath;
}

async function loadHook(t, options) {
  const hookPath = makeSandbox(t, options);
  const mod = await import(pathToFileURL(hookPath).href);
  const handlers = new Map();
  const labels = [];
  const pi = {
    setLabel(label) {
      labels.push(label);
    },
    on(name, handler) {
      handlers.set(name, handler);
    },
  };
  mod.default(pi);
  return {
    labels,
    beforeAgentStart: handlers.get("before_agent_start"),
    toolCall: handlers.get("tool_call"),
  };
}

test("neither optional file: invocation only, no system append", async (t) => {
  const hook = await loadHook(t);
  assert.deepEqual(hook.labels, ["godspeed always-on"]);
  assert.equal(await hook.beforeAgentStart({ systemPrompt: "base" }), undefined);

  const input = { task: "do the work" };
  assert.deepEqual(await hook.toolCall({ toolName: "task", input }), {
    input: { task: `${INVOCATION}\n\ndo the work` },
  });
  assert.deepEqual(input, { task: "do the work" });
});

test("both optional files: flat and batch injection, idempotence, untouched shapes", async (t) => {
  const hook = await loadHook(t, { appendSystem: APPEND, rules: RULES });

  const flat = { task: "first", context: "keep" };
  const flatSnapshot = structuredClone(flat);
  const flatOut = await hook.toolCall({ toolName: "task", input: flat });
  assert.deepEqual(flatOut, {
    input: {
      task: `${INVOCATION}\n\nfirst\n\n${RULES_TRIMMED}`,
      context: "keep",
    },
  });
  assert.deepEqual(flat, flatSnapshot);
  assert.notEqual(flatOut.input, flat);
  assert.equal(await hook.toolCall({ toolName: "task", input: flatOut.input }), undefined);

  const batch = {
    context: "shared",
    tasks: [
      { name: "fresh", task: "one" },
      { name: "invoked", task: `${INVOCATION}\n\ntwo` },
      { name: "blank", task: "" },
      { name: "spaces", task: "  \n " },
      { name: "nonstring", task: 7 },
      { name: "nulltask", task: null },
      null,
      { name: "rules-present", task: `follow ${RULES_MARKER}` },
    ],
  };
  const batchSnapshot = structuredClone(batch);
  const batchOut = await hook.toolCall({ toolName: "task", input: batch });
  assert.deepEqual(batchOut, {
    input: {
      context: "shared",
      tasks: [
        { name: "fresh", task: `${INVOCATION}\n\none\n\n${RULES_TRIMMED}` },
        { name: "invoked", task: `${INVOCATION}\n\ntwo\n\n${RULES_TRIMMED}` },
        { name: "blank", task: "" },
        { name: "spaces", task: "  \n " },
        { name: "nonstring", task: 7 },
        { name: "nulltask", task: null },
        null,
        { name: "rules-present", task: `${INVOCATION}\n\nfollow ${RULES_MARKER}` },
      ],
    },
  });
  assert.deepEqual(batch, batchSnapshot);
  assert.equal(await hook.toolCall({ toolName: "task", input: batchOut.input }), undefined);

  assert.equal(await hook.toolCall({ toolName: "task", input: { task: "" } }), undefined);
  assert.equal(await hook.toolCall({ toolName: "task", input: { task: 7 } }), undefined);
  assert.equal(await hook.toolCall({ toolName: "task", input: {} }), undefined);
  assert.equal(await hook.toolCall({ toolName: "bash", input: { task: "x" } }), undefined);
  assert.equal(await hook.toolCall({ toolName: "task_other", input: { task: "x" } }), undefined);
});

test("invocation already present but rules missing: only rules are appended", async (t) => {
  const hook = await loadHook(t, { appendSystem: APPEND, rules: RULES });
  const input = { task: `\n\n${INVOCATION}\n\nalready led` };
  const out = await hook.toolCall({ toolName: "task", input });
  assert.deepEqual(out, {
    input: { task: `\n\n${INVOCATION}\n\nalready led\n\n${RULES_TRIMMED}` },
  });
  assert.equal(input.task, `\n\n${INVOCATION}\n\nalready led`);
});

test("before_agent_start appends the block to string and array prompts", async (t) => {
  const hook = await loadHook(t, { appendSystem: APPEND });

  assert.deepEqual(await hook.beforeAgentStart({ systemPrompt: "base prompt" }), {
    systemPrompt: ["base prompt", APPEND_TRIMMED],
  });

  const parts = ["first", "second"];
  assert.deepEqual(await hook.beforeAgentStart({ systemPrompt: parts }), {
    systemPrompt: ["first", "second", APPEND_TRIMMED],
  });
  assert.deepEqual(parts, ["first", "second"]);
  assert.equal(await hook.beforeAgentStart({}), undefined);
});

test("system prompt already containing the marker returns undefined", async (t) => {
  const hook = await loadHook(t, { appendSystem: APPEND });
  assert.equal(
    await hook.beforeAgentStart({ systemPrompt: `intro\n${APPEND_MARKER}\noutro` }),
    undefined,
  );
  assert.equal(
    await hook.beforeAgentStart({ systemPrompt: ["intro", `prefix ${APPEND_MARKER}`] }),
    undefined,
  );
});

test("APPEND_SYSTEM.md without the marker does nothing", async (t) => {
  const hook = await loadHook(t, {
    appendSystem: "# Other block\n\nNo marker here.\n",
  });
  assert.equal(await hook.beforeAgentStart({ systemPrompt: "base" }), undefined);
  assert.equal(await hook.beforeAgentStart({ systemPrompt: ["base"] }), undefined);
});

test("blank RULES.md leaves only the invocation", async (t) => {
  const hook = await loadHook(t, { rules: " \n\t\n" });
  assert.deepEqual(await hook.toolCall({ toolName: "task", input: { task: "work" } }), {
    input: { task: `${INVOCATION}\n\nwork` },
  });
});

test("RULES.md that is a directory makes import reject", async (t) => {
  const hookPath = makeSandbox(t, { rules: "dir" });
  await assert.rejects(
    import(pathToFileURL(hookPath).href),
    (error) => error?.code === "EISDIR",
  );
});
