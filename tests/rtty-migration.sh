#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Synthetic opkg transition. Run in the same bwrap sandbox as migration.sh.
set -eu
case "$*" in dash|'busybox sh') ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) exit 2 ;; esac
shell=$*
work=$(mktemp -d "$PWD/tests/tmp/rtty.XXXXXX")
engine=$PWD/src/scripts/gl-fygc-helper
export PATH="$PWD/tests/stubs:$PATH"
root=$work/router
export FYGC_ROOT="$root"
current=$engine
git show v1.0.6:src/scripts/gl-fygc-helper >"$work/v106"
git show v1.0.8:src/scripts/gl-fygc-helper >"$work/v108"
mkdir "$root"
tests/mkfixture.sh "$root" opkg booted
run() {
	want=$1; shift
	rc=0
	# shellcheck disable=SC2086
	$shell "$engine" "$@" >"$work/out" 2>"$work/err" || rc=$?
	if [ "$rc" != "$want" ]; then cat "$work/out" "$work/err"; exit 1; fi
}
info=usr/lib/opkg/info
rpc=usr/lib/oui-httpd/rpc/rtty
init=etc/init.d/rtty
state=$root/etc/gl-fygc-helper
old=$root/root/fygc-old-record
for tree in "$root" "$root/rom"; do
	mkdir -p "$tree/${rpc%/*}"
	mv "$tree/usr/lib/rtty/ui.lua" "$tree/$rpc"
	# Match the two Flint 3 beta 2 opkg lists, including config ownership.
	printf '%s\n' /etc/uci-defaults/50_rtty "/$rpc" >"$tree/$info/gl-sdk4-rtty.list"
	printf '%s\n' /etc/config/rtty /usr/sbin/rtty "/$init" >"$tree/$info/rtty-openssl.list"
done
# Preserve an installation where the boot link was still present as well.
ln -s ../init.d/rtty "$root/etc/rc.d/S99rtty"
# Stop the released writer after the boot links and before the first file.
cp -a "$root" "$work/original"
awk '/bootlink .* removed/ {armed=1} armed && /^scan_procs$/ {print "exit 72"; armed=0} {print}' "$work/v106" >"$work/b-only"
engine=$work/b-only
run 72 remove --yes
grep -q S99rtty "$state/manifest"
for tree in "$root" "$root/rom"; do
	sed -i '\|^/etc/init.d/rtty$|d' "$tree/$info/rtty-openssl.list"
	rm -f "$tree/$init" "$tree/etc/rc.d/S99rtty"
done
engine=$current
# A pre-marker interruption has no seal. Neither a preview nor an explicit
# write may adopt it. Complete the removal with the prior release first.
cp -a "$root" "$work/unsealed"
for flag in --dry-run ''; do
	# shellcheck disable=SC2086
	run 3 restore $flag
	# shellcheck disable=SC2086
	run 4 remove --yes $flag
	diff -r --no-dereference "$work/unsealed" "$root"
done
git show v1.0.9:src/scripts/gl-fygc-helper >"$work/v109"
engine=$work/v109
run 1 restore --dry-run
run 0 remove --yes --dry-run
run 0 remove --yes
run 0 verify
engine=$current
cp -a "$root" "$work/removed"
run 0 restore --dry-run
diff -r --no-dereference "$work/removed" "$root"
# A stale owner list or a missing required program is not a retired init.
for fault in owner binary shutdown; do
	case "$fault" in
	owner) echo "/$init" >>"$root/$info/rtty-openssl.list" ;;
	binary) rm "$root/rom/usr/sbin/rtty" ;;
	shutdown) ln -s ../init.d/rtty "$root/etc/rc.d/K10rtty" ;;
	esac
	cp -a "$root" "$work/$fault"
	run 4 restore
	diff -r --no-dereference "$work/$fault" "$root"
	rm -rf "$root"; cp -a "$work/removed" "$root"
done
check_links() {
	test ! -e "$state"
	test ! -e "$root/$init"
	test ! -L "$root/etc/rc.d/S99rtty"
	for link in S99gl-cloud S95gl_s2s; do
		test "$(readlink "$root/etc/rc.d/$link")" = "../init.d/${link#???}"
	done
	cmp "$root/usr/sbin/rtty" "$root/rom/usr/sbin/rtty"
}
run 0 restore
check_links

# Reproduce the user rebuilding a record after a v1.0.8 partial restore.
rm -rf "$root"; cp -a "$work/original" "$root"
rm "$root/etc/rc.d/S99rtty" "$root/etc/rc.d/S89mptun" "$root/etc/rc.d/S90gl-alarm"
engine=$work/v106
run 0 remove --yes
engine=$work/v108
for tree in "$root" "$root/rom"; do
	sed -i '\|^/etc/init.d/rtty$|d' "$tree/$info/rtty-openssl.list"
done
rm "$root/rom/$init" "$root/rom/etc/rc.d/S99rtty"
run 1 restore
grep -qx 'bootlink S99gl-cloud deferred' "$work/out"
grep -qx 'bootlink S95gl_s2s deferred' "$work/out"
mkdir -p "$root/root"
mv "$state" "$old"
run 0 remove --yes
run 0 verify
rm -rf "$old"
engine=$current
run 0 restore --dry-run
run 0 restore
check_links
echo "PASS $shell interrupted and completed rtty migrations"
