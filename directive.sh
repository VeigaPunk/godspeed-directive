#!/bin/sh
# Render and verify the copies of directive.md in this repository.
#   sh directive.sh           check copies, exit 0 only when all match
#   sh directive.sh --write   rewrite differing copies
set -eu

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
src=$here/directive.md
mode=check
rc=0
tmpdir=
wtmp=
digest=

usage() {
	echo "usage: sh directive.sh [--write]" >&2
	exit 64
}

trap '
	if [ -n "$wtmp" ]; then
		rm -f "$wtmp"
	fi
	if [ -n "$tmpdir" ]; then
		rm -rf "$tmpdir"
	fi
' EXIT
trap 'exit 1' HUP INT TERM

case "$#" in
0) ;;
1)
	if [ "$1" = "--write" ]; then
		mode='write'
	else
		usage
	fi
	;;
*) usage ;;
esac

project_digest() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$src" | awk '{print $1}'
	else
		shasum -a 256 "$src" | awk '{print $1}'
	fi
}

# SKILL.md: keep the frontmatter through the closing ---, then the directive.
render_skill() {
	file=$1
	out=$2
	[ "$(sed -n '1p' "$file")" = "---" ] || return 2
	close=$(awk '$0 == "---" { n++; line = NR } END { if (n == 2) print line; else print 0 }' "$file")
	case "$close" in
	""|0) return 2 ;;
	esac
	head -n "$close" "$file" >"$out" &&
		cat "$src" >>"$out"
}

# APPEND_SYSTEM.md: replace the block between the anchor paragraph and
# ## Delegation, and refresh the digest in the provenance line.
render_append() {
	file=$1
	out=$2
	scan=$(awk '
		$0 ~ /^Inherited on every prompt/ { s_count++; s = NR }
		$0 == "## Delegation" { e_count++; e = NR }
		{ row[NR] = $0 }
		END {
			if (s_count != 1 || e_count != 1) { print "0"; exit }
			if (s + 1 > NR || row[s + 1] != "") { print "0"; exit }
			if (e - 1 < 1 || row[e - 1] != "") { print "0"; exit }
			if (s + 1 >= e - 1) { print "0"; exit }
			print s, e
		}
	' "$file")
	case "$scan" in
	""|0) return 2 ;;
	esac
	start=${scan%% *}
	end=${scan#* }
	dscan=$(awk '
		{
			s = $0
			while ((i = index(s, "(sha256 ")) > 0) {
				rest = substr(s, i + 8)
				hex = substr(rest, 1, 64)
				if (length(rest) >= 65 && substr(rest, 65, 1) == ")" && length(hex) == 64 && hex ~ /^[0-9a-fA-F]+$/) {
					count++
					line = NR
					val = hex
				}
				s = rest
			}
		}
		END {
			if (count == 1) print line, val
			else print "0"
		}
	' "$file")
	case "$dscan" in
	""|0) return 2 ;;
	esac
	dline=${dscan%% *}
	oldhex=${dscan#* }
	sed "${dline}s|(sha256 ${oldhex})|(sha256 ${digest})|" "$file" >"$tmpdir/patched" &&
		head -n "$((start + 1))" "$tmpdir/patched" >"$out" &&
		cat "$src" >>"$out" &&
		tail -n "+$((end - 1))" "$tmpdir/patched" >>"$out"
}

# README.md: replace the content of the only ```text fenced block.
render_readme() {
	file=$1
	out=$2
	open=$(awk '$0 == "```text" { n++; line = NR } END { if (n == 1) print line; else print 0 }' "$file")
	case "$open" in
	""|0) return 2 ;;
	esac
	close=$(awk -v s="$open" 'NR > s && $0 == "```" { print NR; exit }' "$file")
	[ -n "$close" ] || return 2
	head -n "$open" "$file" >"$out" &&
		cat "$src" >>"$out" &&
		tail -n "+$close" "$file" >>"$out"
}

render() {
	name=$1
	out=$2
	case "$name" in
	skill/godspeed/directive.md)
		cp "$src" "$out"
		;;
	skill/godspeed/SKILL.md)
		render_skill "$here/$name" "$out" || return 2
		;;
	omp/APPEND_SYSTEM.md)
		render_append "$here/$name" "$out" || return 2
		;;
	README.md)
		render_readme "$here/$name" "$out" || return 2
		;;
	esac
}

process() {
	rel=$1
	target=$here/$rel
	outfile=$tmpdir/out
	if ! render "$rel" "$outfile"; then
		echo "no anchor $rel" >&2
		rc=1
		return 0
	fi
	if cmp -s "$outfile" "$target"; then
		echo "ok $rel"
		return 0
	fi
	if [ "$mode" = write ]; then
		wtmp=$(mktemp "$target.XXXXXX")
		cp -p "$target" "$wtmp"
		cat "$outfile" >"$wtmp"
		mv -f "$wtmp" "$target"
		wtmp=
		echo "updated $rel"
		return 0
	fi
	echo "differs $rel" >&2
	rc=1
}

verify_hook() {
	rel=omp/hooks/pre/godspeed-always-on.js
	target=$here/$rel
	first=$(sed -n '1p' "$src")
	if [ -n "$first" ] && [ -f "$target" ] && grep -qF "\"$first\"" "$target"; then
		echo "ok $rel"
	else
		echo "differs $rel" >&2
		rc=1
	fi
}

digest=$(project_digest)
scratch=${TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}}
mkdir -p "$scratch"
tmpdir=$(mktemp -d "$scratch/godspeed-directive.XXXXXX")

process skill/godspeed/directive.md
process skill/godspeed/SKILL.md
process omp/APPEND_SYSTEM.md
process README.md
verify_hook

echo "sha256 $digest directive.md"
exit "$rc"
