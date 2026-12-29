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
