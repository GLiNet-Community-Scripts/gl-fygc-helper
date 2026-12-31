#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Use a private bwrap PID namespace and tmpfs on tests/tmp, as for unit3.sh.
set -eu
umask 022
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) echo 'requires bwrap PID namespace' >&2; exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/prepare.XXXXXX")
engine=$repo/src/scripts/gl-fygc-helper
PATH=$repo/tests/stubs:$PATH
export PATH
state=etc/gl-fygc-helper
n=0
check() {
	if "$@"; then n=$((n+1))
	else printf 'FAIL %s (%s)\n' "$label" "$*" >&2; exit 1; fi
}
fixture() {
	label="$pm $1"
	root=$work/$pm-$1
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" "$2"
	if [ "$2" != bound ]; then
		for dir in "$root" "$root/rom"; do
			cfg=$dir/etc/config/gl-cloud
			if [ -f "$cfg" ]; then sed -i '/option bindtime/d; /option token/d' "$cfg"; fi
		done
	fi
	chmod 755 "$root"
	chmod 775 "$root/etc" "$root/rom/etc"
}
run() {
	want=$1; shift
	code=0
	# shellcheck disable=SC2086
	FYGC_ROOT="$root" $shell "$engine" "$@" >"$work/out" 2>"$work/err" || code=$?
	if grep -qE 'SECRET-CANARY-7731|1700000000' "$work/out" "$work/err"; then
		echo 'config value in output' >&2; exit 1
	fi
	case "$want/$code" in
	refuse/3|refuse/4|refuse/5) n=$((n+1)) ;;
	*) check test "$code" = "$want" ;;
	esac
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
	check cmp -s "$work/before" "$work/after"
}
mode_only() {
	snapshot >"$work/before"
	sed 's|^\./etc 775 |./etc 755 |' "$work/before" >"$work/expected"
	run "$@"
	snapshot >"$work/after"
	check cmp -s "$work/expected" "$work/after"
	check test "$(stat -c %a "$root/etc")" = 755
}
no_offer() {
	unchanged 0 status
	check test "$(grep -c '^preparation ' "$work/out")" = 0
}

for pm in opkg apk; do
	fixture fresh ddns-on
	unchanged 0 status
	check grep -qxF 'state stock' "$work/out"
	check grep -qxF 'preparation required' "$work/out"
	unchanged 12 remove --dry-run
	unchanged 12 remove
	unchanged 12 remove --yes
	unchanged 2 prepare
	unchanged 2 prepare --yes
	unchanged 2 prepare --confirm-0755 --dry-run
	unchanged 2 prepare --confirm-0755 --confirm-0755
	unchanged 2 prepare --confirm-0755 --with-ddns
	unchanged 2 remove --confirm-0755
	unchanged 0 prepare --dry-run
	exec 9<"$root/etc"
	flock -n 9
	unchanged 4 prepare --confirm-0755
	exec 9<&-
	mode_only 0 prepare --confirm-0755
	no_offer
	unchanged refuse prepare --confirm-0755
	# The second invocation must repeat preflight even after preparation succeeded.
	echo ERROR >"$root/tmp/procd-gl-cloud"
	unchanged 4 remove
	rm "$root/tmp/procd-gl-cloud"
	unchanged 0 remove --dry-run
	run 0 remove
	check grep -qxF 'parent=0755' "$root/$state/state"
	unchanged 0 verify
	unchanged 0 reapply
	check test ! -s "$work/out"
	no_offer
	# Explicit recovery after the upgrade archive has gone. Automatic
	# reapply and ordinary preparation still refuse the writable parent.
	chmod 775 "$root/etc"
	unchanged 6 reapply
	unchanged refuse remove --yes
	unchanged refuse prepare --confirm-0755
	unchanged 2 prepare --recover-0755 --yes
	cp "$root/$state/state" "$work/original"
	sed -i 's/^sha256=./sha256=ff/' "$root/$state/state"
	unchanged refuse prepare --recover-0755
	cp "$work/original" "$root/$state/state"
	chmod 777 "$root/etc"
	unchanged refuse prepare --recover-0755
	chmod 775 "$root/etc"
	mode_only 0 prepare --recover-0755
	unchanged refuse prepare --recover-0755
	unchanged 0 verify
	# Keep files only. Parent directory metadata is recreated by the new image.
	(cd "$root" && find "$state" -type f -print | tar -czf "$work/keep.tgz" -T -)
	# GL eMMC restores an uncompressed tar in sticky /tmp. Model an
	# interrupted upgrade with the same payload and restored parent modes.
	# Files can return while the removal receipt and a truncated next
	# checkpoint survive. No failed boot check may mutate this fixture.
	fixture checkpoints ddns-on
	(cd "$root" && tar -xzf "$work/keep.tgz")
	cp "$work/keep.tgz" "$root/sysupgrade.tgz"
	chmod 600 "$root/sysupgrade.tgz"
	temp=$root/$state/state.tmp.987
	for size in 0 1 80; do
		head -c "$size" "$root/$state/state" >"$temp"
		chmod 600 "$temp"
		for parent in 775 755; do
			chmod "$parent" "$root/etc"
			chmod 755 "$root/$state" "$root/$state/saved"
			unchanged 3 reapply
			check grep -qx 'archive guard temporary' "$work/out"
			FYGC_CORE_ONLY=1 unchanged 0 status
			check grep -qx 'checkpoint pending' "$work/out"
			check grep -qx 'permission recovery unavailable' "$work/out"
		done
		chmod 700 "$root/$state" "$root/$state/saved"
		FYGC_CORE_ONLY=1 unchanged 0 status
		check grep -qx 'state stock' "$work/out"
		check grep -qx 'checkpoint pending' "$work/out"
	done
	for variant in plain manual late loose missing root-mode rom-mode journal stat unreadable chmod second unsafe both altered mismatch duplicate linked writable; do
		fixture "emmc-$variant" ddns-on
		(cd "$root" && tar -xzf "$work/keep.tgz")
		chmod 1777 "$root/tmp"
		plain=$root/tmp/sysupgrade.tar
		gzip -dc "$work/keep.tgz" >"$plain"
		case "$variant" in
		manual|late|loose|missing)
			rm "$plain"
			unchanged 6 reapply
			check grep -qx "archive guard absent" "$work/out"
			[ "$variant" != loose ] || chmod 755 "$root/etc"
			FYGC_CORE_ONLY=1 unchanged 0 status
			check grep -qxE 'gl-fygc-helper [0-9]+\.[0-9]+\.[0-9]+' "$work/out"
			token=$(sed -n 's/^permission recovery //p' "$work/out")
			check test "${#token}" = 64
			FYGC_CORE_ONLY=1 FYGC_REVIEW=$(printf '%064d' 0) unchanged 22 repair-permissions
			FYGC_REVIEW=$token unchanged 2 repair-permissions
			if [ "$variant" = manual ]; then
				chmod 755 "$root/etc"
				FYGC_CORE_ONLY=1 FYGC_REVIEW=$token unchanged 22 repair-permissions
				chmod 775 "$root/etc"
			fi
			if [ "$variant" = missing ]; then
				echo x >>"$root/$state/saved/etc/config/gl-cloud"
				FYGC_CORE_ONLY=1 unchanged 0 status
				check grep -qx 'permission recovery unavailable' "$work/out"
				FYGC_CORE_ONLY=1 FYGC_REVIEW=$token unchanged 22 repair-permissions
				continue
			fi
			if [ "$variant" = late ]; then
				# Simulate an upgrade starting immediately after tightening /etc.
				# shellcheck disable=SC2016
				{ echo 'chmod() { command chmod "$@" || return 1; if [ "$1" = g-w ]; then touch "$FYGC_ROOT/tmp/late"; fi; }'; sed '/^update_idle() {/a [ ! -e "$ROOT/tmp/late" ] || return 1' "$engine"; } >"$work/marker"
				original=$engine; engine=$work/marker
				FYGC_CORE_ONLY=1 FYGC_REVIEW=$token run 4 repair-permissions
				check test "$(stat -c %a "$root/etc")" = 755
				check test "$(stat -c %a "$root/$state")" = 755
				rm "$root/tmp/late"
				engine=$original
				continue
			fi
			FYGC_CORE_ONLY=1 FYGC_REVIEW=$token run 0 repair-permissions
			unchanged 0 verify
			check test "$(stat -c %a "$root/etc")" = 755
			for dir in "$state" "$state/saved"; do check test "$(stat -c %a "$root/$dir")" = 700; done
			FYGC_CORE_ONLY=1 FYGC_REVIEW=$token unchanged 22 repair-permissions
			continue ;;
		plain)
			FYGC_CORE_ONLY=1 unchanged 0 status
			check grep -qx 'permission recovery unavailable' "$work/out"
			# Use the BusyBox tar applet as well as the host implementation.
			old_path=$PATH
			if [ "$shell" = 'busybox sh' ]; then
				mkdir "$work/$pm-tools"
				ln -s "$(command -v busybox)" "$work/$pm-tools/tar"
				PATH=$work/$pm-tools:$PATH
			fi
			mode_only 7 reapply
			PATH=$old_path
			run 0 reapply
			unchanged 0 verify
			continue ;;
		root-mode) chmod 750 "$root" ;;
		rom-mode) chmod 755 "$root/rom/etc" ;;
		unreadable) echo truncated >"$plain" ;;
		journal|stat|chmod|second)
			original=$engine
			# Fail inside the guard, after ordinary validation succeeds.
			# shellcheck disable=SC2016
			case "$variant" in
			journal) sed '/^first_boot_archive() (/a single_file() { return 1; }' "$original" ;;
			stat) echo 'ls() { case "$2" in */sysupgrade.tar) return 1;; esac; command ls "$@"; }'; cat "$original" ;;
			chmod) echo 'chmod() { return 1; }'; cat "$original" ;;
			second) sed '/^repair_boot_parent() {/a exact_dir() { return 1; }' "$original" ;;
			esac >"$work/fault"
			engine=$work/fault
			unchanged 6 reapply
			reason=$variant
			if [ "$variant" = second ]; then reason='root-mode'; fi
			check grep -qx "archive guard $reason" "$work/out"
			engine=$original
			continue ;;
		unsafe) chmod 777 "$root/tmp" ;;
		both) cp "$work/keep.tgz" "$root/sysupgrade.tgz" ;;
		altered) tar -cf "$plain" -C "$root" "$state/manifest" ;;
		mismatch)
			mkdir -p "$work/$pm-wrong/$state"
			sed 's/^engine=.*/engine=9.9.9/' "$root/$state/state" >"$work/$pm-wrong/$state/state"
			tar -cf "$plain" -C "$work/$pm-wrong" "$state/state" ;;
		duplicate) tar -cf "$plain" -C "$root" "$state/state" "$state/state" ;;
		linked) mv "$plain" "$root/other"; ln -s "$root/other" "$plain" ;;
		writable) chmod 666 "$plain" ;;
		esac
		unchanged 6 reapply
		case "$variant" in
		root-mode|rom-mode|unreadable) reason=$variant ;;
		unsafe) reason=tmp-mode ;; both) reason=ambiguous ;; altered|duplicate) reason=member ;;
		mismatch) reason=mismatch ;; linked) reason='file' ;; writable) reason=metadata ;;
		esac
		check grep -qx "archive guard $reason" "$work/out"
		case "$variant" in root-mode|rom-mode|unreadable) continue ;; esac
		unchanged refuse prepare --recover-0755
	done
	fixture upgrade ddns-on
	(cd "$root" && tar -xzf "$work/keep.tgz")
	unchanged 6 reapply
	cp "$work/keep.tgz" "$root/sysupgrade.tgz"
	chmod 600 "$root/sysupgrade.tgz"
	unchanged refuse prepare --confirm-0755
	unchanged refuse prepare --recover-0755
	mode_only 7 reapply
	run 0 reapply
	check grep -qxF reapplied "$work/out"
	unchanged 0 verify
	unchanged 0 reapply
	run 0 restore
	check test ! -e "$root/$state"
	check test "$(stat -c %a "$root/etc")" = 755
	no_offer

	for variant in bound mesh; do
		fixture "$variant" "$variant"
		unchanged 0 prepare --dry-run
		if [ "$variant" = mesh ]; then
			unchanged 12 remove
			mode_only 0 prepare --confirm-0755
			unchanged 0 remove --dry-run
			run 0 remove
			unchanged 0 verify
			continue
		fi
		check grep -qxF "check $variant removal-confirmation-required" "$work/out"
		unchanged 2 prepare --confirm-0755 --yes
		unchanged 5 remove
		unchanged 12 remove --yes
		mode_only 0 prepare --confirm-0755
		unchanged 5 remove --dry-run
		unchanged 5 remove
		check grep -qxF "check $variant confirm" "$work/out"
		check grep -qF 'gl-fygc-helper remove --yes --dry-run' "$work/out"
		unchanged 0 remove --yes --dry-run
	done
	for trial in unsafe root rom setgid archive dangling journal dangling-state alias runtime \
		partial removed none dependent hwswitch s2s-on goodpas-on changed-bin; do
		variant=stock
		case "$trial" in
		partial|removed|none|dependent|hwswitch|s2s-on|goodpas-on|changed-bin) variant=$trial ;;
		esac
		fixture "$trial" "$variant"
		case "$trial" in
		unsafe) chmod 777 "$root/etc" ;;
		root) chmod 775 "$root" ;;
		rom) chmod 755 "$root/rom/etc" ;;
		setgid) chmod 2775 "$root/etc" ;;
		archive) : >"$root/sysupgrade.tgz" ;;
		dangling) ln -s missing "$root/sysupgrade.tgz" ;;
		journal) mkdir -m 700 "$root/$state" ;;
		dangling-state) ln -s missing "$root/$state" ;;
		alias) mv "$root/etc" "$root/other"; ln -s other "$root/etc" ;;
		runtime) echo ERROR >"$root/tmp/procd-gl-cloud" ;;
		esac
		unchanged refuse prepare --dry-run
		unchanged refuse prepare --confirm-0755
		case "$trial" in
		unsafe|root|rom|setgid|archive|dangling|alias)
			unchanged refuse remove --dry-run
			unchanged refuse remove --yes ;;
		esac
		case "$trial" in
		unsafe|root|rom|setgid|archive|dangling|partial|removed|none) no_offer ;;
		esac
	done
done
printf '%s: %s preparation checks passed\n' "$shell" "$n"
