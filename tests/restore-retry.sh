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
			case "$STOP:$*" in cleanup:*/.gl-fygc-restored|partial:*/.gl-fygc-restored) exit 143 ;; esac
		}
		sync() { if [ "$STOP" = flush ]; then return 1; fi; command sync; }
		. "$0"
	' "$engine" restore >"$work/out" 2>"$work/err" || rc=$?
	if [ "$label" = flush ]; then test "$rc" = 3; else test "$rc" = 143; fi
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
		unchanged 4 restore --dry-run && unchanged 4 restore &&
			grep -qxF phase=removed "$state/state" &&
			test ! -L "$root/etc/rc.d/$link" && test ! -e "$work/unexpected" &&
			cmp -s "$root$p" "$work/stray" && test -f "$state/manifest" || return 1
		if [ "$label" = init-missing-source ]; then mv "$work/original" "$root/rom$p" || return 1; fi
		rm "$root$p" || return 1
		case "$label" in
		*-unlisted)
			unchanged 4 restore && test ! -L "$root/etc/rc.d/$link" &&
				cp "$work/list" "$list" || return 1 ;;
		esac
		run 0 restore && test ! -e "$state" || return 1
		case "$link" in
		S99rtty|S90gl-alarm) test ! -L "$root/etc/rc.d/$link" ;;
		*) test -L "$root/etc/rc.d/$link" ;;
		esac ;;
	absent-source)
		mv "$root/rom/etc/init.d/rtty" "$work/init" &&
			unchanged 4 restore --dry-run && unchanged 4 restore &&
			test ! -L "$root/etc/rc.d/S99rtty" &&
			mv "$work/init" "$root/rom/etc/init.d/rtty" && run 0 restore ;;
	wrong-link)
		ln -s ../init.d/rtty "$root/etc/rc.d/S89mptun" &&
			unchanged 4 restore --dry-run && unchanged 4 restore &&
			rm "$root/etc/rc.d/S89mptun" && run 0 restore ;;
	review)
		run 0 restore || return 1
		case "$pm" in opkg) list=/usr/lib/opkg/info ;; apk) list=/lib/apk/packages ;; esac
		for side in "$root" "$root/rom"; do
			sed -i '\|^/usr/bin/mptun$|d' "$side$list/mptun-core.list"
		done
		run 19 remove --yes && unchanged 4 restore --dry-run && unchanged 4 restore &&
			test -f "$root/usr/bin/mptun" && test ! -L "$root/etc/rc.d/S89mptun" ;;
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
		test "$rc" = 4 && test ! -L "$root/etc/rc.d/S89mptun" &&
			test ! -L "$root/etc/rc.d/S99gl-cloud" &&
			grep -qx phase=restoring "$state/state" &&
			cp -p "$root/rom/usr/bin/mptun" "$root/usr/bin/mptun" && run 0 restore ;;
	parent) chmod 775 "$root/etc" && unchanged 4 restore --dry-run && unchanged 4 restore ;;
	linked) ln "$state/state" "$root/alias" && unchanged 3 restore ;;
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
		unchanged 0 restore --dry-run && run 0 restore &&
			test -L "$root/etc/rc.d/S97gl-cloud" && test ! -L "$root/etc/rc.d/S98gl-cloud" &&
			test ! -L "$root/etc/rc.d/S99gl-cloud" ;;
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
		review late-change parent linked flush cleanup partial empty priority; do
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
