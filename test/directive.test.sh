#!/bin/sh
# Tests for directive.sh on a sandbox copy of the repository.
set -eu

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH='' cd -- "$here/.." && pwd)
sandbox=$(mktemp -d "${TMPDIR:?set TMPDIR}/directive-test.XXXXXX")
repo=$sandbox/repo
out=$sandbox/out
err=$sandbox/err
scratch=$sandbox/mut
status=0

cleanup() {
	rm -rf "$sandbox"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

sha_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{print $1}'
	else
		shasum -a 256 "$1" | awk '{print $1}'
	fi
}

fresh() {
	rm -rf "$repo"
	mkdir -p "$repo/skill/godspeed" "$repo/omp/hooks/pre"
	cp "$root/directive.md" "$repo/directive.md"
	cp "$root/directive.sh" "$repo/directive.sh"
	cp "$root/README.md" "$repo/README.md"
	cp "$root/skill/godspeed/SKILL.md" "$repo/skill/godspeed/SKILL.md"
	cp "$root/skill/godspeed/directive.md" "$repo/skill/godspeed/directive.md"
	cp "$root/omp/APPEND_SYSTEM.md" "$repo/omp/APPEND_SYSTEM.md"
	printf '%s\n' 'const GODSPEED_FIRST_LINE = "You are a Godspeed-enabled subagent.";' >"$repo/omp/hooks/pre/godspeed-always-on.js"
}

run_directive() {
	if (cd "$sandbox" && sh "$repo/directive.sh" "$@") >"$out" 2>"$err"; then
		status=0
	else
		status=$?
	fi
}

expect_status() {
	[ "$status" -eq "$1" ] || fail "expected exit $1, got $status; stderr: $(cat "$err")"
}

expect_out() {
	grep -qxF "$1" "$out" || fail "missing stdout line: $1"
}

expect_err() {
	grep -qxF "$1" "$err" || fail "missing stderr line: $1"
}

mutate() {
	file=$1
	expr=$2
	sed "$expr" "$file" >"$scratch"
	cat "$scratch" >"$file"
}

file_state() {
	cksum <"$1"
	stat -c '%i %y' "$1"
}

anchor_untouched() {
	rel=$1
	target=$repo/$rel
	before=$(file_state "$target")
	run_directive --write
	expect_status 1
	expect_err "no anchor $rel"
	after=$(file_state "$target")
	[ "$before" = "$after" ] || fail "anchor failure rewrote $rel"
	if grep -qxF "updated $rel" "$out"; then
		fail "reported updated for anchor failure in $rel"
	fi
}

differs_case() {
	rel=$1
	expr=$2
	fresh
	mutate "$repo/$rel" "$expr"
	run_directive
	expect_status 1
	expect_err "differs $rel"
	if grep -qxF "ok $rel" "$out"; then
		fail "reported ok for differing $rel"
	fi
	expect_out "sha256 $(sha_of "$repo/directive.md") directive.md"
}

# Clean copy passes all checks.
fresh
run_directive
expect_status 0
expect_out "ok skill/godspeed/directive.md"
expect_out "ok skill/godspeed/SKILL.md"
expect_out "ok omp/APPEND_SYSTEM.md"
expect_out "ok README.md"
expect_out "ok omp/hooks/pre/godspeed-always-on.js"
expect_out "sha256 $(sha_of "$repo/directive.md") directive.md"
[ ! -s "$err" ] || fail "clean check wrote stderr: $(cat "$err")"

# One changed byte in each copy is detected.
differs_case skill/godspeed/directive.md 's/Name the axes/Name the axis/'
differs_case skill/godspeed/SKILL.md 's/Name the axes/Name the axis/'
differs_case omp/APPEND_SYSTEM.md 's/Name the axes/Name the axis/'
differs_case README.md 's/Name the axes/Name the axis/'

# One changed byte in the digest is detected.
fresh
target=$repo/omp/APPEND_SYSTEM.md
hex=$(sed -n 's/.*(sha256 \(.\).*/\1/p' "$target")
[ -n "$hex" ] || fail "no digest found in APPEND_SYSTEM.md"
if [ "$hex" = 0 ]; then
	new=1
else
	new=0
fi
sed "s/(sha256 $hex/(sha256 $new/" "$target" >"$scratch"
cat "$scratch" >"$target"
run_directive
expect_status 1
expect_err "differs omp/APPEND_SYSTEM.md"
if grep -qxF "ok omp/APPEND_SYSTEM.md" "$out"; then
	fail "reported ok for changed digest"
fi

# Removing the final newline of the skill copy is detected.
fresh
target=$repo/skill/godspeed/directive.md
printf '%s' "$(cat "$target")" >"$scratch"
cat "$scratch" >"$target"
run_directive
expect_status 1
expect_err "differs skill/godspeed/directive.md"

# --write updates all four copies, preserves mode, and the check then passes.
fresh
mutate "$repo/directive.md" 's/Name the axes/Name the axis/'
chmod 640 "$repo/README.md"
run_directive --write
expect_status 0
expect_out "updated skill/godspeed/directive.md"
expect_out "updated skill/godspeed/SKILL.md"
expect_out "updated omp/APPEND_SYSTEM.md"
expect_out "updated README.md"
expect_out "ok omp/hooks/pre/godspeed-always-on.js"
[ ! -s "$err" ] || fail "write check wrote stderr: $(cat "$err")"
[ "$(stat -c '%a' "$repo/README.md")" = 640 ] || fail "README.md mode changed"
run_directive
expect_status 0
expect_out "sha256 $(sha_of "$repo/directive.md") directive.md"

# A second --write leaves matching files untouched.
sleep 1
snapshot() {
	: >"$1"
	for f in skill/godspeed/directive.md skill/godspeed/SKILL.md omp/APPEND_SYSTEM.md README.md omp/hooks/pre/godspeed-always-on.js; do
		{
			printf '%s ' "$f"
			cksum <"$repo/$f"
			stat -c '%y' "$repo/$f"
		} >>"$1"
	done
}
snapshot "$sandbox/before"
run_directive --write
expect_status 0
snapshot "$sandbox/after"
cmp -s "$sandbox/before" "$sandbox/after" || fail "second --write changed cksum or mtime"
if grep -q '^updated ' "$out"; then
	fail "second --write reported an update"
fi

# Missing SKILL.md frontmatter delimiter is refused.
fresh
awk '$0 == "---" { n++; if (n == 2) next } { print }' "$repo/skill/godspeed/SKILL.md" >"$scratch"
cat "$scratch" >"$repo/skill/godspeed/SKILL.md"
anchor_untouched skill/godspeed/SKILL.md

# Missing APPEND_SYSTEM.md start anchor is refused.
fresh
mutate "$repo/omp/APPEND_SYSTEM.md" 's/^Inherited on every prompt/Inherited on some prompt/'
anchor_untouched omp/APPEND_SYSTEM.md

# Missing APPEND_SYSTEM.md end anchor is refused.
fresh
mutate "$repo/omp/APPEND_SYSTEM.md" 's/^## Delegation$/## Delegations/'
anchor_untouched omp/APPEND_SYSTEM.md

# Missing APPEND_SYSTEM.md digest anchor is refused.
fresh
mutate "$repo/omp/APPEND_SYSTEM.md" 's/(sha256 [0-9a-f][0-9a-f]*)/(sha256 deadbeef)/'
anchor_untouched omp/APPEND_SYSTEM.md

# Missing README.md text fence is refused.
fresh
mutate "$repo/README.md" 's/^...text$/notfence/'
anchor_untouched README.md

# A repeated anchor is refused.
fresh
printf '\nInherited on every prompt again.\n' >>"$repo/omp/APPEND_SYSTEM.md"
anchor_untouched omp/APPEND_SYSTEM.md

# Bad arguments exit 64 with usage on stderr.
fresh
bad_case() {
	run_directive "$@"
	expect_status 64
	grep -q 'usage' "$err" || fail "usage missing on stderr"
	[ ! -s "$out" ] || fail "bad args wrote stdout"
}
bad_case --bogus
bad_case --write --write
bad_case --write extra
bad_case extra
bad_case ""
