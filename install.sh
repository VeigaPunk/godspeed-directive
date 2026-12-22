#!/bin/sh
# godspeed-directive installer. Copies files into place; never overwrites or deletes.
#   sh install.sh omp            skill + APPEND_SYSTEM.md block + task pre-hook (OMP)
#   sh install.sh skill [DIR]    skill bundle into DIR (default ~/.agents/skills)
#   sh install.sh append FILE    directive block into FILE (AGENTS.md, CLAUDE.md, ...)
set -eu

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
begin='<!-- godspeed-directive:begin -->'
end='<!-- godspeed-directive:end -->'
rc=0

usage() {
	echo "usage: sh install.sh omp | skill [DIR] | append FILE" >&2
	exit 64
}

# put SRC DEST: copy only when DEST is absent; an identical DEST is left as is,
# a differing DEST is reported and left untouched.
put() {
	mkdir -p "$(dirname -- "$2")"
	if [ ! -e "$2" ]; then
		cp "$1" "$2"
		echo "created $2"
	elif cmp -s "$1" "$2"; then
		echo "unchanged $2"
	else
		echo "skipped $2 (differs, left untouched)" >&2
		rc=1
	fi
}

# block SRC FILE: append SRC between the markers unless FILE already has the begin marker.
block() {
	mkdir -p "$(dirname -- "$2")"
	if [ -f "$2" ] && grep -qF "$begin" "$2"; then
		echo "unchanged $2"
		return
	fi
	state=created
	if [ -s "$2" ]; then
		state=updated
		if [ "$(tail -c 1 "$2" | wc -l)" -eq 0 ]; then
			printf '\n' >>"$2"
		fi
	fi
	{ echo "$begin"; cat "$1"; echo "$end"; } >>"$2"
	echo "$state $2"
}

skill() {
	put "$here/skill/godspeed/SKILL.md" "$1/godspeed/SKILL.md"
	put "$here/directive.md" "$1/godspeed/directive.md"
}

target=${1:-}
case "$target" in
omp)
	agent_dir=${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}
	skill "$HOME/.agents/skills"
	block "$here/omp/APPEND_SYSTEM.md" "$agent_dir/APPEND_SYSTEM.md"
	put "$here/omp/hooks/pre/godspeed-always-on.js" "$agent_dir/hooks/pre/godspeed-always-on.js"
	;;
skill) skill "${2:-$HOME/.agents/skills}" ;;
append)
	[ -n "${2:-}" ] || usage
	block "$here/directive.md" "$2"
	;;
*) usage ;;
esac
exit "$rc"
