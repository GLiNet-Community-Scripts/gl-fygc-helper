#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# lint-images.sh: run the engine, read-only, against real unpacked firmware trees.
#
# usage: tests/lint-images.sh <tree>...
# Environment: LINT_SHELL names the shell that runs the engine (default: sh).
# Prints one summary line per tree, then the tree's status output indented by two spaces. Exits 1
# when any tree gives a status exit code other than 0, or a verify exit code other than 0 or 1.
# Nothing is written into the trees.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE="$HERE/../src/scripts/gl-fygc-helper"
SH_CMD=${LINT_SHELL:-sh}

if [ "$#" -eq 0 ]; then
	printf 'usage: lint-images.sh <tree>...\n' >&2
	exit 2
fi

BAD=0
for tree in "$@"; do
	# shellcheck disable=SC2086 # SH_CMD is a shell command given as words
	sout=$(FYGC_ROOT="$tree" $SH_CMD "$ENGINE" status 2>&1)
	src=$?
	# shellcheck disable=SC2086 # SH_CMD is a shell command given as words
	vout=$(FYGC_ROOT="$tree" $SH_CMD "$ENGINE" verify 2>&1)
	vrc=$?
	fw=$(printf '%s\n' "$sout" | sed -n 's/^firmware //p')
	pm=$(printf '%s\n' "$sout" | sed -n 's/^package-manager //p')
	state=$(printf '%s\n' "$sout" | sed -n 's/^state //p')
	found=$(printf '%s\n' "$vout" | grep -c '^FOUND ')
	printf '%s fw=%s pm=%s state=%s verify=%s found=%s\n' \
		"$tree" "${fw:-?}" "${pm:-?}" "${state:-?}" "$vrc" "$found"
	printf '%s\n' "$sout" | sed 's/^/  /'
	[ "$src" -eq 0 ] || BAD=1
	[ "$vrc" -eq 0 ] || [ "$vrc" -eq 1 ] || BAD=1
done
[ "$BAD" -eq 0 ]
