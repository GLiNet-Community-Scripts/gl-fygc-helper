#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Run like migration.sh, with an isolated PID namespace and tmpfs on tests/tmp.
set -eu
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/retry.XXXXXX")
PATH=$repo/tests/stubs:$PATH
export PATH
engine=$repo/src/scripts/gl-fygc-helper
run() {
	want=$1; shift
	rc=0
	# shellcheck disable=SC2086
	FYGC_ROOT="$root" $shell "$engine" "$@" >"$work/out" 2>"$work/err" || rc=$?
	test "$rc" = "$want"
}
snapshot() (
	cd "$root"
	find . -printf '%p %m %U %G %y %l %i %T@\n' | sort
	find . -type f -exec sha256sum {} + | sort
)
unchanged() {
	snapshot >"$work/before"
	run "$@" || return 1
	snapshot >"$work/after"
	cmp -s "$work/before" "$work/after"
}
interrupt() {
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" STOP="$label" $shell -c '
		mkdir() {
			command mkdir "$@" || return 1
			case "$STOP:$*" in cleanup:*/.gl-fygc-restored|partial:*/.gl-fygc-restored) kill -TERM "$$" ;; esac
		}
		cp() {
			case "$STOP:$*" in duplicate:*.fygc-tmp) kill -TERM "$$" ;; esac
			command cp "$@"
		}
		sync() { if [ "$STOP" = flush ]; then return 1; fi; command sync; }
		. "$0"
	' "$engine" restore "$@" >"$work/out" 2>"$work/err" || rc=$?
	if [ "$label" = flush ]; then test "$rc" = 3; else test "$rc" = 143; fi
}
# A failure to flush a reservation, saved copy or promoted manifest
# must leave the source intact and permit a normal retry.
save_fault() {
	cp -p "$root/rom/etc/init.d/rtty" "$root/etc/init.d/rtty" || return 1
	echo '# modified' >>"$root/etc/init.d/rtty" || return 1
	cp -p "$root/etc/init.d/rtty" "$work/original" || return 1
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" STOP="$label" $shell -c '
		sync() {
			if [ -f "$FYGC_ROOT/etc/gl-fygc-helper/$STOP.tmp.$$" ]; then return 1; fi
			command sync
		}
		. "$0"
	' "$engine" remove --yes >"$work/out" 2>"$work/err" || rc=$?
	set -- "$state/$label".tmp.*
	test "$rc" = 3 && test -s "$1" && cmp -s "$root/etc/init.d/rtty" "$work/original" &&
		run 0 remove --yes && run 0 restore && cmp -s "$root/etc/init.d/rtty" "$work/original"
}
scenario() {
	case "$label" in
	saving|copy|promote) save_fault ;;
	parent) chmod 775 "$root/etc" && unchanged 3 restore --dry-run && unchanged 3 restore ;;
	linked) ln "$state/saved/etc/config/gl-cloud" "$root/alias" && unchanged 3 restore ;;
	flush)
		interrupt && grep -qxF phase=removed "$state/state" &&
			test ! -e "$root/etc/config/gl-cloud" && run 0 restore ;;
	empty)
		run 0 restore && mkdir -m700 "$trash" && run 0 reapply && test ! -e "$trash" ;;
	partial)
		interrupt || return 1
		printf 'unknown' >"$trash/receipt"
		chmod 600 "$trash/receipt"
		unchanged 3 restore || return 1
		printf 'FYGC-cleanup-v1 ' >"$trash/receipt"
		run 0 restore && test ! -e "$trash" ;;
	cleanup)
		interrupt && test -d "$trash" && test -d "$state" &&
			run 0 restore && test ! -e "$trash" && test ! -e "$state" ;;
	priority)
		for d in "$root" "$root/rom"; do
			ln -s ../init.d/gl-cloud "$d/etc/rc.d/S98gl-cloud"
		done
		rm "$root/rom/etc/rc.d/S99gl-cloud"
		cp -p "$root/rom/etc/init.d/gl-cloud" "$root/etc/init.d/gl-cloud"
		run 0 reapply || return 1
		mv "$root/rom/etc/rc.d/S98gl-cloud" "$root/rom/etc/rc.d/S97gl-cloud"
		unchanged 3 restore || return 1
		rm "$root/rom/etc/rc.d/S97gl-cloud"
		unchanged 3 restore || return 1
		ln -s ../init.d/gl-cloud "$root/rom/etc/rc.d/S98gl-cloud"
		unchanged 0 restore --dry-run && grep -qxF 'WOULD bootlink S99gl-cloud retired' "$work/out" &&
			run 0 restore &&
			test -L "$root/etc/rc.d/S98gl-cloud" && test ! -L "$root/etc/rc.d/S99gl-cloud" ;;
	duplicate)
		cp "$state/saved/etc/config/gl-cloud" "$root/etc/config/gl-cloud"
		echo " option other 'synthetic'" >>"$root/etc/config/gl-cloud"
		run 0 reapply && interrupt --keep-duplicates && test -f "$state/pending" || return 1
		ln "$state/pending" "$root/alias" && unchanged 3 restore --keep-duplicates || return 1
		rm "$root/alias" || return 1
		cp "$state/pending" "$work/reservation" || return 1
		printf '/etc/shadow\n' >"$state/pending" || return 1
		unchanged 1 restore --keep-duplicates || return 1
		cp "$work/reservation" "$state/pending" || return 1
			unchanged 0 restore --keep-duplicates --dry-run && run 0 restore --keep-duplicates &&
			test -f "$root/etc/gl-fygc-conflicts/saved/etc/config/gl-cloud.fygc-1" ;;
	esac
}
failed=0
for pm in opkg apk; do
	base=$work/$pm
	root=$base
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" ddns-on
	sed -i '/bindtime/d; /option token/d' "$root/etc/config/gl-cloud" "$root/rom/etc/config/gl-cloud"
	run 0 remove --yes
	for label in parent linked flush cleanup partial empty priority duplicate saving copy promote; do
		root=$work/$pm-$label
		cp -a "$base" "$root"
		state=$root/etc/gl-fygc-helper
		trash=$root/etc/.gl-fygc-restored
		if scenario && cmp -s "$base/etc/config/gl_ddns" "$root/etc/config/gl_ddns"; then
			echo "PASS $pm $label"
		else
			echo "FAIL $pm $label rc=$rc"; tail -3 "$work/err"; tail -3 "$work/out"; failed=1
		fi
	done
done
exit "$failed"
