#!/bin/sh
# godspeed-directive installer. Touches only what it installed: a file or block
# that differs from both this release and the receipt is skipped.
# shellcheck disable=SC2329  # finish, save and prune run from the EXIT trap
set -eu

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
begin='<!-- godspeed-directive:begin -->'
end='<!-- godspeed-directive:end -->'
nl='
'

usage() {
	cat <<'EOF'
usage: sh install.sh [--check | [--dry-run] [--uninstall]] TARGET
  omp            skill, APPEND_SYSTEM.md block and pre-hook (OMP)
  skill [DIR]    skill bundle into DIR (default ~/.agents/skills)
  append FILE    directive block into FILE (AGENTS.md, CLAUDE.md, ...)
exit: 0 done, 1 something skipped or --check found a difference, 64 usage, 75 locked
EOF
}
bad() {
	usage >&2
	exit 64
}

if [ $# -eq 1 ] && [ "$1" = --help ]; then
	usage
	exit 0
fi
check='' dry='' uninstall='' target='' operand=''
for arg in "$@"; do
	case $arg in
	--check) [ -z "$check" ] || bad; check=1 ;;
	--dry-run) [ -z "$dry" ] || bad; dry=1 ;;
	--uninstall) [ -z "$uninstall" ] || bad; uninstall=1 ;;
	-* | '' | *"$nl"*) bad ;;
	*)
		if [ -z "$target" ]; then target=$arg
		elif [ -z "$operand" ]; then operand=$arg
		else bad; fi
		;;
	esac
done
[ -z "$check" ] || [ -z "$dry$uninstall" ] || bad
case $target:${operand:+operand} in
omp: | skill: | skill:operand | append:operand) ;;
*) bad ;;
esac

# --- receipt: "file|block|blocknl CRC SIZE PATH" per item, "dir PATH" per
# directory created. blocknl: a final newline was added before the block.
state=${XDG_STATE_HOME:-$HOME/.local/state}/godspeed-directive
receipt='' tmp='' locked='' loaded='' rc=0

add() { receipt=${receipt:+$receipt$nl}$1; }
# recorded PATH: "KIND CRC SIZE" of PATH, or nothing.
recorded() {
	printf '%s\n' "$receipt" | want=$1 awk '$1 != "dir" {
		path = $0; sub(/^[^ ]+ [^ ]+ [^ ]+ /, "", path)
		if (path == ENVIRON["want"]) print $1, $2, $3
	}'
}
forget() {
	left=$(printf '%s\n' "$receipt" | want=$1 awk '{
		path = $0; sub(/^[^ ]+ [^ ]+ [^ ]+ /, "", path)
		if ($0 != "" && ($1 == "dir" || path != ENVIRON["want"])) print
	}')
	receipt=$left # not assigned directly: an interrupted awk must not empty it
}
# record KIND SUM PATH
record() {
	[ "$(recorded "$3")" != "$1 $2" ] || return 0
	forget "$3"
	add "$1 $2 $3"
}
mkdirs() {
	[ ! -d "$1" ] || return 0
	mkdirs "$(dirname -- "$1")"
	add "dir $1"
	mkdir -- "$1" || [ -d "$1" ]
}
# Remove the recorded directories that are empty, deepest first.
prune() {
	dirs=$(printf '%s\n' "$receipt" | sed -n 's/^dir //p' | LC_ALL=C sort -r)
	receipt=$(printf '%s\n' "$receipt" | grep -v '^dir ')
	while IFS= read -r dir; do
		[ -n "$dir" ] || continue
		rmdir -- "$dir" 2>/dev/null || [ ! -d "$dir" ] || add "dir $dir"
	done <<EOF
$dirs
EOF
}
# stage FILE, write to "$tmp", then commit FILE: an atomic replacement that
# keeps the mode of an existing FILE.
stage() {
	mkdirs "$(dirname -- "$1")"
	tmp=$(dirname -- "$1")/.$(basename -- "$1").tmp.$$
	rm -f -- "$tmp"
	[ ! -e "$1" ] || cp -p -- "$1" "$tmp"
}
commit() {
	mv -f -- "$tmp" "$1"
	tmp=''
}
save() {
	if printf '%s\n' "$receipt" | grep -q '^[fb]'; then
		[ -z "$uninstall" ] || prune
		if [ "$receipt" != "$(cat -- "$state/receipt" 2>/dev/null)" ]; then
			tmp=$state/receipt.tmp
			printf '%s\n' "$receipt" >"$tmp" || return 1
			commit "$state/receipt" || return 1
		fi
		rmdir -- "$state/lock"
	else
		rm -f -- "$state/receipt" || return 1
		rmdir -- "$state/lock" || return 1
		prune
		rmdir -- "$state" 2>/dev/null || :
	fi
}
finish() {
	code=${1:-$?}
	set +e
	trap '' HUP INT TERM
	trap - EXIT
	[ -z "$tmp" ] || rm -f -- "$tmp"
	if [ -n "$loaded" ]; then
		save || { echo "install.sh: cannot save $state/receipt" >&2; code=1; }
	elif [ -z "$check$dry" ]; then
		[ -z "$locked" ] || rmdir -- "$state/lock"
		prune
	fi
	exit "$code"
}

# --- items. $have is absent, same (as this release), old (an earlier release),
# foreign or malformed.
skip() {
	echo "skipped $1 ($2, left untouched)" >&2
	rc=1
}
# decide PATH KIND SUM: report PATH, or set $act to the work left to do.
decide() {
	act=''
	case ${check:+check}${uninstall:+uninstall}:$have in
	*:malformed) skip "$1" "malformed markers" ;;
	check:same) echo "ok $1" ;;
	check:absent) echo "missing $1" >&2; rc=1 ;;
	check:*) echo "differs $1" >&2; rc=1 ;;
	*:foreign) skip "$1" differs ;;
	uninstall:absent) echo "absent $1"; forget "$1" ;;
	uninstall:*) act=remove ;;
	:same) echo "unchanged $1"; record "$2" "$3" "$1" ;;
	:old) act=update ;;
	:absent) if [ -s "$1" ]; then act=update; else act=create; fi ;;
	esac
	if [ -n "$dry" ] && [ -n "$act" ]; then
		echo "would $act $1"
		act=''
	fi
}

# Releases that predate the receipt: "CRC SIZE" of the files they installed.
released='851102432 869|550405684 3058'
# ours PATH: the file is as an earlier release left it.
ours() {
	was=$(cksum <"$1")
	[ "$(recorded "$1")" != "file $was" ] || return 0
	case "|$released|" in *"|$was|"*) return 0 ;; esac
	return 1
}

# put SRC DEST: a whole file. A symlink is never replaced or removed.
put() {
	sum=$(cksum <"$1")
	if [ ! -e "$2" ] && [ ! -L "$2" ]; then have=absent
	elif [ -L "$2" ] && [ -n "$uninstall" ]; then have=foreign
	elif cmp -s -- "$1" "$2" 2>/dev/null; then have=same
	elif [ -f "$2" ] && [ ! -L "$2" ] && ours "$2"; then have=old
	else have=foreign; fi
	decide "$2" file "$sum"
	case $act in
	'') return 0 ;;
	remove)
		rm -f -- "$2"
		forget "$2"
		;;
	*)
		stage "$2"
		cat -- "$1" >"$tmp"
		commit "$2"
		record file "$sum" "$2"
		;;
	esac
	echo "${act}d $2"
}

# block SRC FILE: SRC between the markers. A symlinked FILE is followed.
block() {
	file=$2 marks='' was='' b='' e=''
	[ ! -L "$2" ] || file=$(readlink -f -- "$2")
	sum=$({ echo "$begin"; cat -- "$1"; echo "$end"; } | cksum)
	rec=$(recorded "$2")
	kind=${rec%% *}
	if [ -f "$file" ]; then
		marks=$(B=$begin E=$end awk '{ sub(/\r$/, "") }
			$0 == ENVIRON["B"] { printf "b%d ", NR }
			$0 == ENVIRON["E"] { printf "e%d ", NR }' <"$file")
	fi
	case $marks in
	'') if [ -e "$file" ] && [ ! -f "$file" ]; then have=foreign; else have=absent; fi ;;
	b*b* | e* | *e*e*) have=malformed ;;
	b*e*)
		b=${marks%% *} b=${b#b} e=${marks#*e} e=${e% }
		was=$(sed -n "$b,${e}p" <"$file" | cksum)
		if [ "$was" = "$sum" ]; then have=same
		elif [ -n "$rec" ] && [ "$was" = "${rec#* }" ]; then have=old
		else have=foreign; fi
		;;
	*) have=malformed ;;
	esac
	decide "$2" "${kind:-block}" "$sum"
	[ -n "$act" ] || return 0

	stage "$file"
	if [ "$act" = remove ]; then
		sed "$b,\$d" <"$file" >"$tmp"
		size=$(wc -c <"$tmp")
		if [ "$kind" = blocknl ] && [ "$size" -gt 0 ] && [ -z "$(tail -n "+$((e + 1))" <"$file")" ]; then
			head -c "$((size - 1))" <"$file" >"$tmp"
		fi
		tail -n "+$((e + 1))" <"$file" >>"$tmp"
		if [ -s "$tmp" ] || [ -L "$2" ]; then
			commit "$file"
		else
			rm -f -- "$file" "$tmp"
		fi
		forget "$2"
	else
		if [ "$have" = old ]; then
			sed "$b,\$d" <"$file" >"$tmp"
		else
			kind=block
			if [ ! -e "$file" ]; then
				: >"$tmp"
			elif [ -n "$(tail -c 1 <"$file")" ]; then
				kind=blocknl
				echo >>"$tmp"
			fi
		fi
		{ echo "$begin"; cat -- "$1"; echo "$end"; } >>"$tmp"
		[ "$have" != old ] || tail -n "+$((e + 1))" <"$file" >>"$tmp"
		commit "$file"
		record "$kind" "$sum" "$2"
	fi
	echo "${act}d $2"
}

skill() {
	put "$here/skill/godspeed/SKILL.md" "$1/godspeed/SKILL.md"
	put "$here/directive.md" "$1/godspeed/directive.md"
}
absolute() {
	case $1 in
	/*) printf '%s\n' "$1" ;;
	*) printf '%s\n' "$PWD/$1" ;;
	esac
}

trap finish EXIT
trap 'finish 129' HUP
trap 'finish 130' INT
trap 'finish 143' TERM
state=$(absolute "$state")
if [ -z "$check$dry" ]; then
	mkdirs "$state"
	if ! mkdir -- "$state/lock" 2>/dev/null; then
		[ -d "$state/lock" ] || { echo "install.sh: cannot write to $state" >&2; exit 1; }
		echo "install.sh: another run holds $state/lock; remove it if that run is gone" >&2
		exit 75
	fi
	locked=1
fi
if [ -f "$state/receipt" ]; then
	left=$(cat -- "$state/receipt")
	receipt=$left
fi
loaded=$locked

case $target in
omp)
	agent_dir=$(absolute "${PI_CODING_AGENT_DIR:-$HOME/.omp/agent}")
	skill "$HOME/.agents/skills"
	block "$here/omp/APPEND_SYSTEM.md" "$agent_dir/APPEND_SYSTEM.md"
	put "$here/omp/hooks/pre/godspeed-always-on.js" "$agent_dir/hooks/pre/godspeed-always-on.js"
	;;
skill)
	dir=$(absolute "${operand:-$HOME/.agents/skills}")
	skill "${dir%/}"
	;;
append) block "$here/directive.md" "$(absolute "$operand")" ;;
esac
exit "$rc"
