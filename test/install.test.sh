#!/bin/sh
set -eu

: "${TMPDIR:?set TMPDIR}"
SH=${SH:-sh}
repo=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
sandbox=$(mktemp -d "${TMPDIR}/install.test.XXXXXX")
HOME=$sandbox/home
export HOME
unset PI_CODING_AGENT_DIR XDG_STATE_HOME
umask 022

begin='<!-- godspeed-directive:begin -->'
end='<!-- godspeed-directive:end -->'

n=0
rc=0
installer=$repo/install.sh

cleanup() {
	rm -rf -- "$sandbox"
}
trap cleanup EXIT

ok() {
	n=$((n + 1))
	printf 'ok %d %s\n' "$n" "$*"
}

fail() {
	printf 'FAIL: %s\n' "$*" >&2
	exit 1
}

run_capture() {
	if [ "$SH" = "busybox sh" ]; then
		if busybox sh "$installer" "$@" >"$sandbox/stdout" 2>"$sandbox/stderr"; then
			rc=0
		else
			rc=$?
		fi
	else
		if "$SH" "$installer" "$@" >"$sandbox/stdout" 2>"$sandbox/stderr"; then
			rc=0
		else
			rc=$?
		fi
	fi
}

expect_rc() {
	if [ "$rc" -ne "$1" ]; then
		fail "$2: expected rc $1, got $rc; stderr: $(cat "$sandbox/stderr")"
	fi
}

need_in() {
	if ! grep -qF -e "$1" -- "$2"; then
		fail "expected '$1' in $2"
	fi
}

need_not_in() {
	if grep -qF -e "$1" -- "$2"; then
		fail "unexpected '$1' in $2"
	fi
}

need_file() {
	[ -e "$1" ] || fail "expected file $1"
}

fresh_home() {
	rm -rf -- "$HOME"
	mkdir -p -- "$HOME"
}

snapshot() {
	_sn_out=$1
	(cd "$HOME" && find . -print | LC_ALL=C sort) > "$sandbox/list"
	: > "$_sn_out"
	while IFS= read -r _sn_rel; do
		[ "$_sn_rel" = . ] && continue
		_sn_path=$HOME/${_sn_rel#./}
		if [ -L "$_sn_path" ]; then
			printf 'L %s %s\n' "$_sn_rel" "$(readlink -- "$_sn_path")" >> "$_sn_out"
		elif [ -d "$_sn_path" ]; then
			printf 'D %s\n' "$_sn_rel" >> "$_sn_out"
		else
			printf 'F %s %s %s\n' "$_sn_rel" "$(cksum < "$_sn_path")" "$(stat -c %Y -- "$_sn_path")" >> "$_sn_out"
		fi
	done < "$sandbox/list"
}

fresh_home
run_capture omp
expect_rc 0 "first omp install"
need_in "created $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
need_file "$HOME/.agents/skills/godspeed/SKILL.md"
need_file "$HOME/.agents/skills/godspeed/directive.md"
need_file "$HOME/.omp/agent/APPEND_SYSTEM.md"
need_file "$HOME/.omp/agent/hooks/pre/godspeed-always-on.js"
need_in "$begin" "$HOME/.omp/agent/APPEND_SYSTEM.md"
need_in "$end" "$HOME/.omp/agent/APPEND_SYSTEM.md"
snapshot "$sandbox/snap1"
run_capture omp
expect_rc 0 "second omp install"
need_in "unchanged $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
need_in "unchanged $HOME/.omp/agent/APPEND_SYSTEM.md" "$sandbox/stdout"
snapshot "$sandbox/snap2"
cmp -s "$sandbox/snap1" "$sandbox/snap2" || fail "second install changed the tree"
ok "omp install is idempotent"

fresh_home
run_capture omp
expect_rc 0 "install before check"
run_capture --check omp
expect_rc 0 "check after install"
need_in "ok $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
need_in "ok $HOME/.omp/agent/APPEND_SYSTEM.md" "$sandbox/stdout"
run_capture omp --check
expect_rc 0 "check after install with trailing flag"
need_in "ok $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
printf 'tampered\n' >> "$HOME/.agents/skills/godspeed/SKILL.md"
run_capture --check omp
expect_rc 1 "check after tamper"
need_in "differs $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stderr"
fresh_home
run_capture omp
expect_rc 0 "install before missing check"
rm -f -- "$HOME/.agents/skills/godspeed/directive.md"
run_capture --check omp
expect_rc 1 "check after removal"
need_in "missing $HOME/.agents/skills/godspeed/directive.md" "$sandbox/stderr"
ok "check reports ok, differs and missing"

fresh_home
snapshot "$sandbox/snap0"
run_capture --dry-run omp
expect_rc 0 "dry-run omp"
need_in "would create $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
need_in "would create $HOME/.omp/agent/APPEND_SYSTEM.md" "$sandbox/stdout"
snapshot "$sandbox/snap1"
cmp -s "$sandbox/snap0" "$sandbox/snap1" || fail "dry-run wrote to HOME"
run_capture omp
expect_rc 0 "install for dry-run uninstall"
snapshot "$sandbox/snap2"
run_capture --dry-run --uninstall omp
expect_rc 0 "dry-run uninstall"
need_in "would remove $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
need_in "would remove $HOME/.omp/agent/APPEND_SYSTEM.md" "$sandbox/stdout"
snapshot "$sandbox/snap3"
cmp -s "$sandbox/snap2" "$sandbox/snap3" || fail "dry-run uninstall wrote to HOME"
ok "dry-run writes nothing and keeps the real return code"

fresh_home
run_capture omp
expect_rc 0 "install before tamper"
skill=$HOME/.agents/skills/godspeed/SKILL.md
printf 'tampered\n' >> "$skill"
cp -- "$skill" "$sandbox/tampered"
run_capture omp
expect_rc 1 "install with tampered file"
need_in "skipped $skill (differs, left untouched)" "$sandbox/stderr"
cmp -s "$skill" "$sandbox/tampered" || fail "tampered file was rewritten by install"
run_capture --check omp
expect_rc 1 "check with tampered file"
need_in "differs $skill" "$sandbox/stderr"
run_capture --uninstall omp
expect_rc 1 "uninstall with tampered file"
need_in "skipped $skill (differs, left untouched)" "$sandbox/stderr"
cmp -s "$skill" "$sandbox/tampered" || fail "tampered file was changed by uninstall"
need_file "$skill"
ok "tampered file is skipped and survives install and uninstall"

fresh_home
cp -R -- "$repo" "$sandbox/oldrepo"
installer=$sandbox/oldrepo/install.sh
run_capture omp
expect_rc 0 "install from copied repo"
printf '\nrelease change\n' >> "$sandbox/oldrepo/skill/godspeed/SKILL.md"
printf '\nrelease block change\n' >> "$sandbox/oldrepo/omp/APPEND_SYSTEM.md"
run_capture omp
expect_rc 0 "update from changed copied repo"
need_in "updated $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
need_in "updated $HOME/.omp/agent/APPEND_SYSTEM.md" "$sandbox/stdout"
cmp -s "$sandbox/oldrepo/skill/godspeed/SKILL.md" "$HOME/.agents/skills/godspeed/SKILL.md" || fail "skill file not updated"
need_in "release block change" "$HOME/.omp/agent/APPEND_SYSTEM.md"
installer=$repo/install.sh
ok "unmodified older release is updated"

fresh_home
mkdir -p -- "$HOME/.agents/skills/godspeed"
printf 'mine\n' > "$HOME/.agents/skills/godspeed/SKILL.md"
run_capture omp
expect_rc 1 "install with foreign file"
need_in "skipped $HOME/.agents/skills/godspeed/SKILL.md (differs, left untouched)" "$sandbox/stderr"
need_in "mine" "$HOME/.agents/skills/godspeed/SKILL.md"
need_file "$HOME/.agents/skills/godspeed/directive.md"
run_capture --uninstall omp
expect_rc 1 "uninstall with foreign file"
need_in "skipped $HOME/.agents/skills/godspeed/SKILL.md (differs, left untouched)" "$sandbox/stderr"
need_in "mine" "$HOME/.agents/skills/godspeed/SKILL.md"
ok "foreign file is refused and preserved"

fresh_home
snapshot "$sandbox/snap0"
run_capture --uninstall omp
expect_rc 0 "uninstall with nothing installed"
snapshot "$sandbox/snap1"
cmp -s "$sandbox/snap0" "$sandbox/snap1" || fail "empty-home uninstall changed HOME"
fresh_home
run_capture omp
expect_rc 0 "install before empty-home uninstall"
run_capture --uninstall omp
expect_rc 0 "uninstall to empty home"
need_in "removed $HOME/.agents/skills/godspeed/SKILL.md" "$sandbox/stdout"
snapshot "$sandbox/snap2"
[ ! -s "$sandbox/snap2" ] || fail "uninstall left entries in an empty HOME"
[ ! -e "$HOME/.local/state/godspeed-directive" ] || fail "state directory survived complete uninstall"
ok "uninstall restores an empty HOME"

fresh_home
mkdir -p -- "$HOME/.agents/skills"
printf 'keep\n' > "$HOME/.agents/skills/keep"
snapshot "$sandbox/snap0"
run_capture omp
expect_rc 0 "install with pre-existing skills dir"
run_capture --uninstall omp
expect_rc 0 "uninstall with pre-existing skills dir"
snapshot "$sandbox/snap1"
cmp -s "$sandbox/snap0" "$sandbox/snap1" || fail "uninstall did not restore pre-existing .agents/skills"
[ -d "$HOME/.agents/skills" ] || fail "pre-existing .agents/skills was removed"
ok "uninstall keeps a pre-existing .agents/skills directory"

fresh_home
snapshot "$sandbox/snap0"
expect_usage() {
	run_capture "$@"
	if [ "$rc" -ne 64 ]; then
		fail "usage '$*': expected 64, got $rc"
	fi
	if [ ! -s "$sandbox/stderr" ]; then
		fail "usage '$*': empty stderr"
	fi
	if [ -s "$sandbox/stdout" ]; then
		fail "usage '$*': unexpected stdout"
	fi
}
expect_usage
expect_usage --dry-run
expect_usage omp extra
expect_usage skill a b
expect_usage append
expect_usage append ""
expect_usage skill ""
expect_usage --bogus omp
expect_usage -x omp
expect_usage --check --dry-run omp
expect_usage --check --uninstall omp
expect_usage --dry-run --dry-run omp
expect_usage --uninstall --uninstall omp
expect_usage --check --check omp
expect_usage --help omp
expect_usage omp --help
expect_usage append "$(printf 'bad\nfile')"
expect_usage skill "$(printf 'bad\ndir')"
expect_usage ""
run_capture --help
expect_rc 0 "--help"
[ -s "$sandbox/stdout" ] || fail "--help printed no usage"
[ ! -s "$sandbox/stderr" ] || fail "--help wrote to stderr"
snapshot "$sandbox/snap1"
cmp -s "$sandbox/snap0" "$sandbox/snap1" || fail "usage errors wrote to HOME"
ok "usage errors exit 64 and write nothing"

fresh_home
mkdir -p -- "$HOME/.local/state/godspeed-directive/lock"
snapshot "$sandbox/snap0"
run_capture omp
expect_rc 75 "lock held"
need_in "$HOME/.local/state/godspeed-directive/lock" "$sandbox/stderr"
snapshot "$sandbox/snap1"
cmp -s "$sandbox/snap0" "$sandbox/snap1" || fail "locked run wrote to HOME"
ok "held lock exits 75"

fresh_home
file=$HOME/notes.md
printf 'alpha\nbeta' > "$file"
cp -- "$file" "$sandbox/orig"
run_capture --dry-run append "$file"
expect_rc 0 "dry-run append to existing file"
need_in "would update $file" "$sandbox/stdout"
cmp -s "$file" "$sandbox/orig" || fail "dry-run append changed the file"
run_capture append "$file"
expect_rc 0 "append without final newline"
need_in "$begin" "$file"
need_in "blocknl " "$HOME/.local/state/godspeed-directive/receipt"
run_capture --check append "$file"
expect_rc 0 "check append without final newline"
run_capture --uninstall append "$file"
expect_rc 0 "uninstall append without final newline"
cmp -s "$file" "$sandbox/orig" || fail "append without final newline was not restored byte for byte"
fresh_home
file=$HOME/notes.md
printf 'alpha\n' > "$file"
cp -- "$file" "$sandbox/orig"
run_capture append "$file"
expect_rc 0 "append with final newline"
need_in "block " "$HOME/.local/state/godspeed-directive/receipt"
need_not_in "blocknl " "$HOME/.local/state/godspeed-directive/receipt"
run_capture --uninstall append "$file"
expect_rc 0 "uninstall append with final newline"
cmp -s "$file" "$sandbox/orig" || fail "append with final newline was not restored byte for byte"
fresh_home
file=$HOME/empty.md
: > "$file"
run_capture append "$file"
expect_rc 0 "append to empty file"
run_capture --uninstall append "$file"
expect_rc 0 "uninstall append to empty file"
[ ! -e "$file" ] || fail "empty result was not removed"
ok "append round-trips files with and without a final newline"

fresh_home
file=$HOME/notes.md
printf 'head\n' > "$file"
run_capture append "$file"
expect_rc 0 "append before tail"
printf 'tail\n' >> "$file"
run_capture --uninstall append "$file"
expect_rc 0 "uninstall with text after block"
printf 'head\ntail\n' > "$sandbox/expected"
cmp -s "$file" "$sandbox/expected" || fail "text after the block was not kept"
ok "text after the block is kept"

fresh_home
file1=$HOME/two-begins.md
file2=$HOME/missing-end.md
file3=$HOME/end-first.md
{
	printf 'a\n%s\nb\n%s\nc\n%s\n' "$begin" "$begin" "$end"
} > "$file1"
{
	printf 'a\n%s\nb\n' "$begin"
} > "$file2"
{
	printf 'a\n%s\nb\n%s\n' "$end" "$begin"
} > "$file3"
for f in "$file1" "$file2" "$file3"; do
	cp -- "$f" "$sandbox/orig"
	run_capture append "$f"
	expect_rc 1 "malformed install $f"
	need_in "skipped $f (malformed markers, left untouched)" "$sandbox/stderr"
	cmp -s "$f" "$sandbox/orig" || fail "malformed install changed $f"
	run_capture --dry-run append "$f"
	expect_rc 1 "malformed dry-run $f"
	need_in "skipped $f (malformed markers, left untouched)" "$sandbox/stderr"
	cmp -s "$f" "$sandbox/orig" || fail "malformed dry-run changed $f"
	run_capture --check append "$f"
	expect_rc 1 "malformed check $f"
	need_in "skipped $f (malformed markers, left untouched)" "$sandbox/stderr"
	cmp -s "$f" "$sandbox/orig" || fail "malformed check changed $f"
	run_capture --uninstall append "$f"
	expect_rc 1 "malformed uninstall $f"
	need_in "skipped $f (malformed markers, left untouched)" "$sandbox/stderr"
	cmp -s "$f" "$sandbox/orig" || fail "malformed uninstall changed $f"
done
ok "malformed markers are refused in every mode"

fresh_home
target=$HOME/target.md
link=$HOME/link.md
printf 'base\n' > "$target"
cp -- "$target" "$sandbox/orig"
ln -s "$target" "$link"
run_capture append "$link"
expect_rc 0 "append through symlink"
[ -L "$link" ] || fail "symlink was replaced"
need_in "$begin" "$target"
run_capture --check append "$link"
expect_rc 0 "check through symlink"
run_capture --uninstall append "$link"
expect_rc 0 "uninstall through symlink"
[ -L "$link" ] || fail "symlink was removed"
cmp -s "$target" "$sandbox/orig" || fail "symlink target was not restored"
ok "symlinked APPEND file stays a symlink"

fresh_home
file=$HOME/private.md
printf 'base\n' > "$file"
chmod 600 "$file"
cp -- "$file" "$sandbox/orig"
run_capture append "$file"
expect_rc 0 "append to 0600 file"
[ "$(stat -c %a -- "$file")" = 600 ] || fail "mode changed after append"
cp -R -- "$repo" "$sandbox/uprepo"
printf '\nupdated line\n' >> "$sandbox/uprepo/directive.md"
installer=$sandbox/uprepo/install.sh
run_capture append "$file"
expect_rc 0 "update 0600 block"
need_in "updated $file" "$sandbox/stdout"
[ "$(stat -c %a -- "$file")" = 600 ] || fail "mode changed after update"
need_in "updated line" "$file"
run_capture --uninstall append "$file"
expect_rc 0 "uninstall 0600 block"
cmp -s "$file" "$sandbox/orig" || fail "0600 file content was not restored"
[ "$(stat -c %a -- "$file")" = 600 ] || fail "mode changed after uninstall"
installer=$repo/install.sh
ok "block writes keep mode 0600"

fresh_home
dir="$HOME/dir with spaces"
file="$dir/my notes.md"
mkdir -p -- "$dir"
printf 'base\n' > "$file"
cp -- "$file" "$sandbox/orig"
run_capture append "$file"
expect_rc 0 "append path with spaces"
run_capture --check append "$file"
expect_rc 0 "check path with spaces"
need_in "ok $file" "$sandbox/stdout"
run_capture --uninstall append "$file"
expect_rc 0 "uninstall path with spaces"
cmp -s "$file" "$sandbox/orig" || fail "path with spaces content restored incorrectly"
sdir="$HOME/skills root with spaces"
run_capture skill "$sdir/"
expect_rc 0 "skill dir with spaces and trailing slash"
need_file "$sdir/godspeed/SKILL.md"
run_capture --check skill "$sdir"
expect_rc 0 "check skill dir with spaces"
run_capture --uninstall skill "$sdir"
expect_rc 0 "uninstall skill dir with spaces"
[ ! -e "$sdir" ] || fail "created skill directory with spaces was not removed"
ok "paths with spaces work"

fresh_home
expect_usage skill -x
expect_usage skill --bogus
mkdir -p -- "$HOME/work"
(cd "$HOME/work" && $SH "$installer" skill rel) >/dev/null || fail "relative DIR install"
run_capture --check skill "$HOME/work/rel"
expect_rc 0 "relative DIR resolves against the working directory"
run_capture skill "$HOME/other"
expect_rc 0 "second root"
run_capture --uninstall skill "$HOME/work/rel"
expect_rc 0 "uninstall one of two roots"
[ ! -e "$HOME/work/rel" ] || fail "directories of the removed root were left"
run_capture --check skill "$HOME/other"
expect_rc 0 "the other root is intact"
run_capture --uninstall skill "$HOME/other"
expect_rc 0 "uninstall the last root"
[ ! -e "$HOME/.local" ] || fail "state left after the last uninstall"
ok "roots are independent and dash operands are refused"

fresh_home
mkdir -p -- "$HOME/ro"
chmod 500 "$HOME/ro"
if [ ! -w "$HOME/ro" ]; then
	run_capture skill "$HOME/ro"
	[ "$rc" -ne 0 ] || fail "a failed write was reported as success"
	need_not_in created "$sandbox/stdout"
	[ ! -e "$HOME/.local" ] || fail "state or lock left after a failed write"
fi
chmod 700 "$HOME/ro"
ok "a failed write exits non-zero and leaves no lock"

fresh_home
file=$HOME/crlf.md
run_capture append "$file"
expect_rc 0 "append before CRLF conversion"
sed 's/$/\r/' <"$file" >"$sandbox/crlf" && cat "$sandbox/crlf" >"$file"
run_capture append "$file"
expect_rc 1 "a block converted to CRLF is not appended twice"
cmp -s "$file" "$sandbox/crlf" || fail "CRLF file was changed"
ok "a block converted to CRLF is refused"

# Checksums of earlier releases come from history; skip without it.
base=$(git -C "$repo" rev-list --max-parents=0 HEAD 2>/dev/null || :)
if [ -n "$base" ] && [ "$(git -C "$repo" rev-parse --is-shallow-repository)" = false ]; then
	fresh_home
	mkdir "$sandbox/first"
	git -C "$repo" archive "$base" | tar -x -C "$sandbox/first"
	installer=$sandbox/first/install.sh
	run_capture omp
	expect_rc 0 "install the first release"
	installer=$repo/install.sh
	run_capture omp
	expect_rc 0 "upgrade from the first release"
	run_capture --check omp
	expect_rc 0 "check after the upgrade"
	ok "an install from before the receipt is upgraded"
fi
