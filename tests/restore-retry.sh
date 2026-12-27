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
	init-changed|init-missing-source|init-unlisted|binary-changed|binary-unlisted|other-init|rtty-program|cloud-program|alarm-program)
		p=/etc/init.d/mptun
		link=S89mptun
		case "$pm" in opkg) list=$root/usr/lib/opkg/info ;; apk) list=$root/lib/apk/packages ;; esac
		list=$list/mptun-core.list
		case "$label" in
		rtty-program) p=/usr/sbin/rtty; link=S99rtty ;;
		cloud-program) p=/usr/bin/gl-cloud; link=S99gl-cloud ;;
		alarm-program) p=/usr/bin/alarm_event_report; link=S90gl-alarm ;;
		other-init) p=/etc/init.d/rtty; link=S99rtty ;;
		binary-*) p=/usr/bin/mptun ;;
		esac
		case "$label" in
		init-missing-source) mv "$root/rom$p" "$work/original" || return 1 ;;
		*-unlisted)
			cp "$list" "$work/list" && grep -vxF "$p" "$work/list" >"$list" || return 1 ;;
		esac
		printf '#!/bin/sh\ntouch "%s/unexpected"\n' "$work" >"$root$p"
		chmod 755 "$root$p"
		cp "$root$p" "$work/stray"
		unchanged 1 restore --dry-run &&
			grep -qxF "WOULD bootlink $link skipped unverified" "$work/out" &&
			grep -qxF 'restore incomplete 1' "$work/out" &&
			unchanged 1 restore && grep -qxF "bootlink $link skipped unverified" "$work/out" &&
			grep -qxF 'restore incomplete 1' "$work/out" && grep -qxF phase=removed "$state/state" &&
			test ! -L "$root/etc/rc.d/$link" && test ! -e "$work/unexpected" &&
			cmp -s "$root$p" "$work/stray" && test -f "$state/manifest" || return 1
		if [ "$label" = init-missing-source ]; then mv "$work/original" "$root/rom$p" || return 1; fi
		cp -p "$root/rom$p" "$root$p" || return 1
		case "$label" in
		*-unlisted)
			unchanged 1 restore && test ! -L "$root/etc/rc.d/$link" &&
				cp "$work/list" "$list" || return 1 ;;
		esac
		run 0 restore && test -L "$root/etc/rc.d/$link" && test ! -e "$state" ;;
	absent-source)
		mv "$root/rom/etc/init.d/rtty" "$work/init" &&
			unchanged 1 restore --dry-run && unchanged 1 restore &&
			grep -qxF 'bootlink S99rtty skipped unverified' "$work/out" &&
			mv "$work/init" "$root/rom/etc/init.d/rtty" && run 0 restore ;;
	wrong-link)
		ln -s ../init.d/rtty "$root/etc/rc.d/S89mptun" &&
			unchanged 1 restore --dry-run && unchanged 1 restore &&
			rm "$root/etc/rc.d/S89mptun" && run 0 restore ;;
	review)
		# The orphan was already present at removal. There is no record
		# authorizing FYGC to replace it when the service is restored.
		case "$pm" in opkg) list=$root/usr/lib/opkg/info ;; apk) list=$root/lib/apk/packages ;; esac
		list=$list/mptun-core.list
		run 0 restore && cp "$list" "$work/list" &&
			grep -vxF /usr/bin/mptun "$work/list" >"$list" && run 19 remove --yes &&
			unchanged 1 restore --dry-run && unchanged 1 restore &&
			grep -qxF phase=removed "$state/state" && test ! -e "$root/usr/bin/gl-cloud" &&
			test ! -L "$root/etc/rc.d/S89mptun" && cp "$work/list" "$list" && run 0 restore ;;
	late-change)
		# The preflight must not replace the last check immediately before linking.
		rc=0
		# shellcheck disable=SC2086,SC2016
		FYGC_ROOT="$root" $shell -c '
			mv() {
				command mv "$@" || return 1
				if [ "$2" = "$FYGC_ROOT/usr/bin/mptun" ]; then printf x >>"$2"; fi
			}
			. "$0"
		' "$engine" restore >"$work/out" 2>"$work/err" || rc=$?
		test "$rc" = 1 && grep -qxF 'bootlink S89mptun skipped unverified' "$work/out" &&
			test ! -L "$root/etc/rc.d/S89mptun" &&
			cp -p "$root/rom/usr/bin/mptun" "$root/usr/bin/mptun" && run 0 restore ;;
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
			unchanged 0 restore --keep-duplicates --dry-run && test ! -s "$work/err" &&
			run 0 restore --keep-duplicates &&
			grep -qxF 'archived recovery' "$work/out" &&
			grep -qxF 'FYGC saved private recovery data in /etc/gl-fygc-conflicts/. It may contain credentials. Keep it secure even after deleting FYGC.' "$work/err" &&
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
	for label in init-changed init-missing-source init-unlisted binary-changed binary-unlisted other-init rtty-program cloud-program alarm-program absent-source wrong-link \
		review late-change parent linked flush cleanup partial empty priority duplicate saving copy promote; do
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
