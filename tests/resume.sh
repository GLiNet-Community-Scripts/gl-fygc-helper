#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Synthetic dashboard recovery. Run in the same bwrap namespace as restore-retry.sh.
# Both checks in each pair use the same failure diagnostic.
# shellcheck disable=SC2015
set -eu
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/resume.XXXXXX")
PATH=$repo/tests/stubs:$PATH
export PATH
engine=$repo/src/scripts/gl-fygc-helper
fail() {
	echo "FAIL $pm $*"
	cat "$work/err"
	tail -20 "$work/out"
	exit 1
}
run() {
	want=$1; shift
	rc=0
	# shellcheck disable=SC2086
	FYGC_ROOT="$root" FYGC_CORE_ONLY="${core:-1}" FYGC_REVIEW="${token:-}" \
		$shell "$engine" "$@" >"$work/out" 2>"$work/err" || rc=$?
	[ "$rc" = "$want" ] || fail "$* returned $rc (expected $want)"
}
snapshot() (
	cd "$root"
	find . -printf '%p %m %U %G %y %l %i %T@\n' | sort
	find . -type f -exec sha256sum {} + | sort
)
unchanged() {
	snapshot >"$work/before"
	run "$@"
	snapshot >"$work/after"
	cmp "$work/before" "$work/after" || fail "unexpected write $*"
}
interrupt() {
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" FYGC_CORE_ONLY=1 $shell -c '
		rm() {
			command rm "$@" || return 1
			case "$*" in */usr/bin/gl-cloud) exit 143 ;; esac
		}
		mv() {
			command mv "$@" || return 1
			case "$*" in */usr/bin/gl-cloud) exit 143 ;; esac
		}
		. "$0"
	' "$engine" "$@" >"$work/out" 2>"$work/err" || rc=$?
	[ "$rc" = 143 ] || fail "interruption $* rc=$rc"
}
offer() {
	awk -v action="$1" '$1=="can" && $2==action && NF==3 && length($3)==64 && $3~/^[a-f0-9]+$/ { print $3; n++ } END{exit n!=1}' "$work/out" || fail "missing $1" >&2
}
blocked() {
	unchanged 0 status
	if grep -q '^can ' "$work/out"; then fail "unexpected action $*"; fi
	unchanged 13 "$@"
}
for pm in opkg apk; do
	root=$work/$pm
	state=$root/etc/gl-fygc-helper
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" ddns-on
	sed -i '/bindtime/d; /option token/d' "$root/etc/config/gl-cloud" "$root/rom/etc/config/gl-cloud"
	cp "$root/etc/config/gl_ddns" "$work/ddns"
	interrupt remove --yes --firmware-defaults
	unchanged 0 status
	grep -qx 'fygc removing' "$work/out" || fail removing
	if grep -q 'can rollback-removal' "$work/out"; then fail rollback; fi
	resume=$(offer resume-removal)
	unchanged 13 resume-removal
	token=$resume
	echo ERROR >"$root/tmp/procd-gl-cloud"
	blocked resume-removal
	rm "$root/tmp/procd-gl-cloud"
	unchanged 2 rollback-removal
	unchanged 13 retry-restore
	unchanged 2 resume-removal --yes
	core=0 unchanged 2 resume-removal
	( exec 8<"$root/etc"; flock -n 8; unchanged 9 resume-removal )
	cp -p "$state/state" "$work/prev"
	sed -i 's/^sha256=./sha256=00/' "$state/state"
	unchanged 3 resume-removal
	cp -p "$work/prev" "$state/state"
	echo 'FYGC1 manual 1.0.5 1700000000 repair 1700000000' >"$root/etc/gl-fygc-updates"
	chmod 600 "$root/etc/gl-fygc-updates"
	unchanged 15 resume-removal
	rm "$root/etc/gl-fygc-updates"
	sed -i "s/enabled '0'/enabled '1'/" "$root/etc/config/gl-mesh"
	# An identical marker at a different inode invalidates the stale offer.
	mv "$state/state" "$work/old"
	cp -p "$work/prev" "$state/state"
	unchanged 13 resume-removal
	unchanged 0 status
	token=$(offer resume-removal)
	run 0 resume-removal
	run 0 verify
	unchanged 13 resume-removal
	interrupt restore
	unchanged 0 status
	grep -qx 'fygc restoring' "$work/out" || fail restoring
	token=$(offer retry-restore)
	FYGC_TEST_FREE_KB=0 blocked retry-restore
	unchanged 13 resume-removal
	cp -p "$root/etc/config/gl-cloud" "$work/backup"
	echo 'option bindtime 1' >>"$root/etc/config/gl-cloud"
	blocked retry-restore
	cp -p "$work/backup" "$root/etc/config/gl-cloud"
	run 0 retry-restore
	run 0 status
	grep -qx 'state stock' "$work/out" && [ ! -e "$state" ] || fail retry
	unchanged 13 retry-restore
	cmp "$work/ddns" "$root/etc/config/gl_ddns"
	echo "PASS $pm interrupted dashboard recovery"
done
