# godspeed-directive

Godspeed is a short working posture for coding agents. It tells the agent to name what it is optimizing, try cheap moves in parallel, keep only moves that help without hurting, and act through tool calls instead of asking questions or writing long plans. This repo holds the directive and the exact files I use to keep it on in every session and subagent.

## The directive

This is `directive.md`, word for word:

```text
You are a Godspeed-enabled subagent.

1. **Name the axes.**
2. **Iterate cheap, in parallel.**
3. **Keep moves that improve any axis and harm none.**
4. **Don't aim — let the frontier walk itself.**

## IMMEDIATELY STOP ASKING CLARIFYING QUESTIONS. Execute tool calls concurrently in large batches. Do not serialize what can run in parallel. Do not output philosophical reasoning or verbose plans. Act directly via tool calls.
```

## Install on Claude Code

```
/plugin marketplace add VeigaPunk/ds4cc-marketplace
/plugin install godspeed-directive@ds4cc
```

Then run `/godspeed-directive:godspeed`, or put the word godspeed in a task. The plugin is one
Markdown skill. It has no hooks, scripts or network access, collects no data, and does not change
your settings or permissions. It applies when the skill is loaded, not to every session; the
always-on wiring below is for OMP. The directive tells Claude not to stop for clarifying questions,
so state your limits in the task.

## How I use it

I run [OMP](https://github.com/can1357/oh-my-pi), the coding agent CLI by Stencil Labs. Godspeed is wired in with three pieces:

| Piece | Repo file | Where it goes |
| --- | --- | --- |
| Always-loaded block | `omp/APPEND_SYSTEM.md` | `~/.omp/agent/APPEND_SYSTEM.md` |
| Subagent pre-hook | `omp/hooks/pre/godspeed-always-on.js` | `~/.omp/agent/hooks/pre/godspeed-always-on.js` |
| Skill | `skill/godspeed/SKILL.md` + `directive.md` | `~/.agents/skills/godspeed/` |

Two tiers are needed because main sessions and subagents get their instructions differently.

- **Main sessions.** OMP appends `APPEND_SYSTEM.md` to the system prompt of every main session. The block carries the directive bytes plus a short note on delegation.
- **Task subagents.** A subagent started with the `task` tool is a fresh session. It does not inherit `APPEND_SYSTEM.md` (OMP's own docs list this in the session-type table of `docs/system-prompt-customization.md`). So the pre-hook watches every `task` call and puts a `/skill:godspeed` line at the top of each subagent prompt, for both the flat `{task}` and the batch `{context, tasks[]}` shapes. That line loads the skill, and the skill carries the directive. A prompt that already starts with `/skill:godspeed` is left alone, so the hook never adds it twice.
- **Not covered.** Subagents spawned from the eval kernel (`agent()`, `workpool()`) do not go through a `task` tool call, so the hook never sees them. When I spawn those, I start the prompt with `/skill:godspeed` myself.
- **`--append-system-prompt` drops the block.** An explicit `--append-system-prompt` wins over a discovered `APPEND_SYSTEM.md` (the "Inputs and precedence" table of the same OMP doc), so a session started with that flag, including one a front end starts for you, runs without the block. Put the directive in the flag's text when you use it.

The skill directory sits in `~/.agents/skills`. OMP reads that directory by default through its built-in `agents` provider, so no setting is needed. A skill with the same name in OMP's native directories (`~/.omp/agent/skills`, `<project>/.omp/skills`) takes precedence over it.

`~/.omp/agent` is OMP's agent directory (`$PI_CODING_AGENT_DIR` if you set it). OMP reads the user-level `APPEND_SYSTEM.md` from there. A project file at `<cwd>/.omp/APPEND_SYSTEM.md` takes precedence over the user-level one, so a project that has its own needs the block too.

## Install on OMP

Paste this into a shell:

```sh
d=$(mktemp -d "${TMPDIR:-/tmp}/godspeed.XXXXXX") && git clone -q --depth 1 https://github.com/VeigaPunk/godspeed-directive "$d" && sh "$d/install.sh" omp
```

It writes three things:

- `~/.agents/skills/godspeed/SKILL.md` and `~/.agents/skills/godspeed/directive.md`
- `~/.omp/agent/APPEND_SYSTEM.md`: the block is appended between `<!-- godspeed-directive:begin -->` and `<!-- godspeed-directive:end -->`. Anything already in the file stays.
- `~/.omp/agent/hooks/pre/godspeed-always-on.js`

With `PI_CODING_AGENT_DIR` set, the last two go into that directory instead.

It never overwrites. Each path prints `created`, `unchanged`, `updated` or `skipped`. A file that already exists with different content is skipped, left untouched, and the script exits non-zero after doing the rest. If the begin marker is already in `APPEND_SYSTEM.md`, the block is left as is. Running it again is safe.

To uninstall, delete `~/.agents/skills/godspeed/` and `~/.omp/agent/hooks/pre/godspeed-always-on.js`, and remove the lines between the two markers (markers included) from `~/.omp/agent/APPEND_SYSTEM.md`.

## Other agent CLIs

The idea carries over to any agent CLI. There are two surfaces to cover:

1. The always-loaded instructions of the main session (for example `AGENTS.md`, `CLAUDE.md` or `GEMINI.md`).
2. The first lines of every subagent prompt, because subagents often do not inherit the main session's instructions.

The installer handles the first surface and the skill:

```sh
d=$(mktemp -d "${TMPDIR:-/tmp}/godspeed.XXXXXX") && git clone -q --depth 1 https://github.com/VeigaPunk/godspeed-directive "$d" && sh "$d/install.sh" append ~/AGENTS.md && sh "$d/install.sh" skill ~/.agents/skills
```

Replace `~/AGENTS.md` with the file your CLI always loads, and `~/.agents/skills` with its skills directory.

Or paste this sentence into your agent CLI and let it do the wiring:

> Fetch https://raw.githubusercontent.com/VeigaPunk/godspeed-directive/main/directive.md verbatim and append it once, between `<!-- godspeed-directive:begin -->` and `<!-- godspeed-directive:end -->`, to the always-loaded instructions file you read at startup (do nothing if the begin marker is already there); whenever you spawn a subagent that does not inherit those instructions, lead its prompt with the same text; if you cannot cover subagents on this platform, say so.

This is shared as it works for me on OMP. I have not tested it on any other CLI. Expect to adapt it to yours.

## Supersedes godspeed-core

This repo replaces [godspeed-core](https://github.com/VeigaPunk/godspeed-core). The trilogy there (directive, filter, velocity) is retired. The directive is the whole thing.

MIT license.
