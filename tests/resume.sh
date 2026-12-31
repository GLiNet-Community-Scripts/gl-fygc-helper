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
			case "$*" in */usr/bin/gl-cloud) kill -TERM "$$" ;; esac
		}
		mv() {
			command mv "$@" || return 1
			case "$*" in */usr/bin/gl-cloud) kill -TERM "$$" ;; esac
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
# Count expensive operations directly, independent of test host throughput.
# A read must hash the manifest once for both offers. A confirmed action
# must still repeat the entire preflight, including its second service pass.
probe() {
	: >"$work/hashes"
	: >"$work/services"
	snapshot >"$work/before"
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" FYGC_CORE_ONLY=1 FYGC_REVIEW="${token:-}" PROBE="$work" \
		FAIL_AT="${fail_at:-0}" $shell -c '
		sha256sum() {
			if [ /proc/self/fd/0 -ef "$FYGC_ROOT/etc/gl-fygc-helper/manifest" ]; then
				echo journal >>"$PROBE/hashes"
			fi
			command sha256sum "$@"
		}
		ubus() {
			printf "%s\n" "$7" >>"$PROBE/services"
			[ "$(wc -l <"$PROBE/services")" != "$FAIL_AT" ] || return 1
			command ubus "$@"
		}
		. "$0"
	' "$engine" "$1" >"$work/out" 2>"$work/err" || rc=$?
	[ "$rc" = "$2" ] || fail "probe $1 rc=$rc"
	snapshot >"$work/after"
	cmp "$work/before" "$work/after" || fail "probe $1 unexpected write"
	[ "$(wc -l <"$work/hashes")" = "$3" ] || fail "probe $1 journal digest count"
	[ "$(wc -l <"$work/services")" = "$4" ] || fail "probe $1 service count"
}
for pm in opkg apk; do
	root=$work/$pm
	state=$root/etc/gl-fygc-helper
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" ddns-on
	sed -i '/bindtime/d; /option token/d' "$root/etc/config/gl-cloud" "$root/rom/etc/config/gl-cloud"
	cp "$root/etc/config/gl_ddns" "$work/ddns"
	interrupt remove
	probe status 0 1 5
	grep -qx 'state partial' "$work/out" && grep -qx 'fygc removing' "$work/out" || fail removing
	resume=$(offer resume-removal)
	rollback=$(offer rollback-removal)
	[ "$rollback" != "$resume" ] || fail 'tokens reused'
	unchanged 13 resume-removal
	token=$resume
	fail_at=1 probe status 0 1 1
	if grep -q '^can resume-removal ' "$work/out"; then fail 'timeout offered resume'; fi
	[ "$(offer rollback-removal)" = "$rollback" ] || fail 'timeout hid rollback'
	fail_at=6 probe resume-removal 13 0 6
	unchanged 13 remove
	unchanged 13 rollback-removal
	unchanged 13 retry-restore
	unchanged 2 resume-removal --yes
	core=0 unchanged 2 resume-removal
	( exec 8<"$root/etc"; flock -n 8; unchanged 9 resume-removal )
	cp -p "$root/etc/config/gl-cloud" "$work/cloud"
	echo "option bindtime '1'" >>"$root/etc/config/gl-cloud"
	blocked resume-removal
	cp -p "$work/cloud" "$root/etc/config/gl-cloud"
	cp -p "$state/saved/etc/config/rtty" "$work/rtty"
	echo '# altered saved copy' >>"$state/saved/etc/config/rtty"
	unchanged 13 resume-removal
	cp -p "$work/rtty" "$state/saved/etc/config/rtty"
	cp -p "$state/manifest" "$work/manifest"
	printf 'F\t/etc/config/network\n' >>"$state/manifest"
	blocked resume-removal
	cp -p "$work/manifest" "$state/manifest"
	echo 'FYGC1 manual 1.0.5 1700000000 repair 1700000000' >"$root/etc/gl-fygc-updates"
	chmod 600 "$root/etc/gl-fygc-updates"
	unchanged 15 resume-removal
	rm "$root/etc/gl-fygc-updates"
	sed -i "s/enabled '0'/enabled '1'/" "$root/etc/config/gl-mesh"
	unchanged 0 status
	offer resume-removal >/dev/null || fail mesh-resume
	cp -p "$state/state" "$work/prev"
	sed -i 's/^engine=.*/engine=1.0.6/' "$state/state"
	unchanged 0 status
	grep -qx 'interrupted engine 1.0.6' "$work/out" || fail engine-mismatch
	blocked resume-removal
	cp -p "$work/prev" "$state/state"
	sed -i 's/^firmware=.*/firmware=9.9.8/' "$state/state"
	blocked resume-removal
	cp -p "$work/prev" "$state/state"
	unchanged 13 resume-removal
	unchanged 0 status
	token=$(offer rollback-removal)
	run 0 rollback-removal
	run 0 status
	grep -qx 'state stock' "$work/out" && [ ! -e "$state" ] || fail rollback
	unchanged 13 rollback-removal
	interrupt remove
	unchanged 0 status
	token=$(offer resume-removal)
	run 0 resume-removal
	run 0 verify
	unchanged 13 resume-removal
	interrupt restore
	probe status 0 1 0
	grep -qx 'state partial' "$work/out" && grep -qx 'fygc restoring' "$work/out" || fail restoring
	token=$(offer retry-restore)
	FYGC_TEST_FREE_KB=0 blocked retry-restore
	unchanged 13 restore
	unchanged 13 rollback-removal
	unchanged 13 resume-removal
	cp -p "$state/saved/etc/config/gl-cloud" "$work/backup"
	echo 'option bindtime 1' >>"$state/saved/etc/config/gl-cloud"
	blocked retry-restore
	cp -p "$work/backup" "$state/saved/etc/config/gl-cloud"
	run 0 retry-restore
	run 0 status
	grep -qx 'state stock' "$work/out" && [ ! -e "$state" ] || fail retry
	unchanged 13 retry-restore
	cmp "$work/ddns" "$root/etc/config/gl_ddns"
	echo "PASS $pm interrupted dashboard recovery"
done
