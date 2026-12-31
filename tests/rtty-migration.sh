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
run 1 restore --dry-run
run 0 remove --yes --dry-run
cp -a "$root" "$work/unsealed"
run 0 remove --yes
run 0 verify
run 0 restore --dry-run
grep -qx 'WOULD bootlink S99rtty retired' "$work/out"
mv "$root" "$work/new"
mv "$work/unsealed" "$root"
engine=$work/v108
run 0 remove --yes
engine=$current
if grep -q "/$init" "$state/manifest"; then exit 1; fi
echo "/$init" >"$root/$info/other.list"
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'recovery review' "$work/out"
rm "$root/$info/other.list"
run 0 restore --dry-run
grep -qx 'WOULD bootlink S99rtty retired' "$work/out"
run 0 restore
test ! -L "$root/etc/rc.d/S99rtty"
test ! -e "$state"
mv "$root" "$work/finished"
# A customized script is a saved configuration, not a retired firmware file.
cp -a "$work/original" "$root"
echo '# locally customized' >>"$root/$init"
cp "$root/$init" "$work/custom"
engine=$work/v106
run 0 remove --yes
for tree in "$root" "$root/rom"; do
	sed -i '\|^/etc/init.d/rtty$|d' "$tree/$info/rtty-openssl.list"
done
rm "$root/rom/$init" "$root/rom/etc/rc.d/S99rtty"
engine=$current
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'recovery review' "$work/out"
grep -qx "review custom startup" "$work/out"
FYGC_CORE_ONLY=1 run 13 restore
test ! -e "$root/$init"
test ! -L "$root/etc/rc.d/S99rtty"
run 0 restore
cmp "$work/custom" "$root/$init"
test -L "$root/etc/rc.d/S99rtty"
mv "$root" "$work/custom-restored"
mv "$work/original" "$root"
engine=$work/v106
run 0 remove --yes
engine=$current
mv "$root/rom/$init" "$work/init"
mv "$root/rom/etc/rc.d/S99rtty" "$work/link"
review() {
	FYGC_CORE_ONLY=1 run 0 status
	grep -qx 'recovery review' "$work/out"
}
review
for tree in "$root" "$root/rom"; do
	sed -i '\|^/etc/init.d/rtty$|d' "$tree/$info/rtty-openssl.list"
done
cp -a "$root" "$work/clean"
for fault in owner live link rpc list binary changed shutdown mixed unsealed; do
	case "$fault" in
	owner) echo "/$init" >"$root/$info/other.list" ;;
	live) cp "$work/init" "$root/$init" ;;
	link) ln -s ../init.d/rtty "$root/rom/etc/rc.d/S91rtty" ;;
	rpc) rm "$root/rom/$rpc" ;;
	list) echo /other >>"$root/$info/gl-sdk4-rtty.list" ;;
	binary) rm "$root/rom/usr/sbin/rtty" ;;
	changed) echo changed >"$root/usr/sbin/rtty" ;;
	shutdown) ln -s ../init.d/rtty "$root/rom/etc/rc.d/K90rtty" ;;
	mixed) mkdir -p "$root/lib/apk/packages" ;;
	unsealed) sed -i '/^format=/d; /^sha256=/d' "$state/state" ;;
	esac
	if [ "$fault" = mixed ]; then
		FYGC_CORE_ONLY=1 run 3 status
		grep -q 'package manager not determined' "$work/err"
	elif [ "$fault" = changed ]; then
		run 1 restore --dry-run
		grep -q "restore incomplete" "$work/out" || { cat "$work/out" "$work/err"; exit 1; }
		grep -qx changed "$root/usr/sbin/rtty"
	else review; fi
	rm -rf "$root"; cp -a "$work/clean" "$root"
done
run 0 verify
FYGC_CORE_ONLY=1 run 0 status
! grep -q 'recovery review' "$work/out" || exit 1
run 0 restore --dry-run
grep -qx "WOULD retired /$init" "$work/out"
grep -qx 'WOULD bootlink S99rtty retired' "$work/out"
run 3 restore --firmware-links --dry-run
# Change ownership metadata after the payload copies, before journal cleanup.
# Expand in the injected shell function, not the test runner.
# shellcheck disable=SC2016
{ echo 'ln() { command ln "$@" || return 1; echo /etc/init.d/rtty >>"$FYGC_ROOT/usr/lib/opkg/info/rtty-openssl.list"; }'; cat "$current"; } >"$work/changed"
engine=$work/changed
run 3 restore
grep -q 'RTTY layout changed' "$work/err"
test -f "$state/state"
engine=$current
rm -rf "$root"; cp -a "$work/clean" "$root"
run 0 restore
test ! -e "$root/$init" && test ! -L "$root/etc/rc.d/S99rtty" || exit 1
test -L "$root/etc/rc.d/S99gl-cloud"
test -L "$root/etc/rc.d/S95gl_s2s"
# Model the older partial restore with an unclaimed missing script. No rtty
# boot link on a normally booted unit. Drop other synthetic-only boot links.
rm -rf "$root"; cp -a "$work/clean" "$root"
cp "$work/init" "$root/rom/$init"
cp -P "$work/link" "$root/rom/etc/rc.d/S99rtty"
run 0 restore
rm "$root/etc/rc.d/S99rtty" "$root/etc/rc.d/S89mptun" "$root/etc/rc.d/S90gl-alarm"
for tree in "$root" "$root/rom"; do
	echo "/$init" >>"$tree/$info/rtty-openssl.list"
done
engine=$work/v106
run 0 remove --yes
engine=$work/v108
for tree in "$root" "$root/rom"; do
	sed -i '\|^/etc/init.d/rtty$|d' "$tree/$info/rtty-openssl.list"
done
rm "$root/rom/$init" "$root/rom/etc/rc.d/S99rtty"
review
run 1 restore
grep -qx 'bootlink S99gl-cloud deferred' "$work/out"
grep -qx 'bootlink S95gl_s2s deferred' "$work/out"
# Finish the v1.0.8 partial restore in place using the new engine.
cp -a "$root" "$work/interrupted"
engine=$current
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'interrupted engine 1.0.8' "$work/out"
if grep -q '^can ' "$work/out"; then exit 1; fi
run 0 restore --dry-run
grep -qx "WOULD retired /$init" "$work/out"
run 0 restore
test ! -e "$state"
test -L "$root/etc/rc.d/S95gl_s2s"
test -L "$root/etc/rc.d/S99gl-cloud"
rm -rf "$root"; cp -a "$work/interrupted" "$root"
engine=$work/v108
mkdir "$root/root"
mv "$state" "$old"
run 0 remove --yes
run 0 verify
engine=$current
# The customer deleted both backups. No external journal is available.
rm -rf "$old"
cp -a "$root" "$work/normal"
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'startup defaults available' "$work/out"
run 0 restore
for link in S99gl-cloud S95gl_s2s; do test ! -L "$root/etc/rc.d/$link"; done
rm -rf "$root"; cp -a "$work/normal" "$root"
run 0 restore --dry-run
if grep -q 'bootlink S' "$work/out"; then exit 1; fi
run 0 restore --firmware-links --dry-run
grep -qx 'WOULD bootlink S99gl-cloud restored' "$work/out"
grep -qx 'WOULD bootlink S95gl_s2s restored' "$work/out"
snapshot() (
	cd "$root"
	find . -printf '%p %m %U %G %y %l %i %T@\n' | sort
	find . -type f -exec sha256sum {} + | sort
)
refused() {
	snapshot >"$work/before"
	run 3 restore --firmware-links
	snapshot >"$work/after"
	cmp "$work/before" "$work/after"
}
mv "$root/rom/etc/rc.d/S99gl-cloud" "$work/saved-link"
refused
mv "$work/saved-link" "$root/rom/etc/rc.d/S99gl-cloud"
ln -s ../init.d/gl-cloud "$root/etc/rc.d/S98gl-cloud"
refused
rm "$root/etc/rc.d/S98gl-cloud"
echo changed >"$root/etc/config/gl_s2s"
refused
rm "$root/etc/config/gl_s2s"
FYGC_CORE_ONLY=1 run 2 restore --firmware-links
run 2 restore --firmware-links --keep-duplicates
test ! -e "$root/etc/init.d/gl-cloud"
# Interrupt before publishing intent. Only a fresh explicit retry may
# authorize firmware links. Refuse an unrelated temporary, even with consent.
# shellcheck disable=SC2016
{ echo 'mv() { case "$2" in */gl-fygc-helper/state) if grep -qx links=firmware "$1"; then exit 73; fi;; esac; command mv "$@"; }'; cat "$current"; } >"$work/pre-rename"
engine=$work/pre-rename
run 73 restore --firmware-links
engine=$current
set -- "$state"/state.tmp.*
test "$#" = 1
grep -qx links=firmware "$1"
cp "$1" "$work/published"
cp "$state/state" "$work/sealed"
engine=$work/v108
run 0 status
run 3 reapply
grep -q 'unrecognized boot temporary' "$work/err"
cmp "$1" "$work/published"
engine=$current
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'interrupted firmware links' "$work/out"
grep -qx 'state partial' "$work/out"
if grep -q '^can ' "$work/out"; then exit 1; fi
run 0 remove --yes --dry-run
grep -qx 'WOULD discard unpublished checkpoint' "$work/out"
cmp "$1" "$work/published"
run 0 remove --yes
test ! -e "$1"
cmp "$state/state" "$work/sealed"
run 0 verify
for size in 0 1 80; do
	head -c "$size" "$work/published" >"$1"
	chmod 600 "$1"
	engine=$work/v108
	run 3 reapply
	grep -q 'unrecognized boot temporary' "$work/err"
	engine=$current
	FYGC_CORE_ONLY=1 run 13 restore
	grep -qx 'check checkpoint pending' "$work/out"
	FYGC_CORE_ONLY=1 run 0 status
	grep -qx 'checkpoint pending removed' "$work/out"
	grep -qx 'state partial' "$work/out"
	if grep -q '^interrupted firmware links' "$work/out"; then exit 1; fi
	run 3 reapply
	test -f "$1"
	run 0 remove --yes --dry-run
	grep -qx 'WOULD discard unpublished checkpoint' "$work/out"
	test -f "$1"
	run 0 remove --yes
	test ! -e "$1"
	cmp "$state/state" "$work/sealed"
done
# A second warning must not hide a pending checkpoint.
cp "$work/published" "$1"
chmod 600 "$1"
mv "$root/rom/usr/sbin/rtty" "$work/held"
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'checkpoint pending' "$work/out"
grep -qx 'recovery review' "$work/out"
mv "$work/held" "$root/rom/usr/sbin/rtty"
# A retained, private candidate alongside a 0775 parent needs independent
# proof of the active record on boot, or explicit approval after boot.
cp -a "$root" "$work/parent-test"
chmod 755 "$root"
chmod 775 "$root/etc" "$root/rom/etc"
chmod 755 "$state" "$state/saved"
tar -czf "$root/sysupgrade.tgz" -C "$root" etc/gl-fygc-helper/state
chmod 600 "$root/sysupgrade.tgz"
echo extra >>"$1"
run 3 reapply
test "$(stat -c %a "$root/etc")" = 775
cp "$work/published" "$1"
run 7 reapply
run 0 reapply
test ! -e "$1"
cmp "$state/state" "$work/sealed"
rm "$root/sysupgrade.tgz"
chmod 775 "$root/etc"
cp "$work/published" "$1"
chmod 600 "$1"
run 6 reapply
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'checkpoint pending' "$work/out"
token=$(sed -n 's/^permission recovery //p' "$work/out")
test "${#token}" = 64
echo extra >>"$1"
FYGC_CORE_ONLY=1 FYGC_REVIEW=$token run 22 repair-permissions
test "$(stat -c %a "$root/etc")" = 775
cp "$work/published" "$1"
FYGC_CORE_ONLY=1 FYGC_REVIEW=$token run 0 repair-permissions
test ! -e "$1"
cmp "$state/state" "$work/sealed"
mv "$root" "$work/parent-done"
mv "$work/parent-test" "$root"
head -c 90 "$work/published" >"$1"
# A later writer must still recognize the earlier unpublished candidate.
sed 's/^VERSION="1.0.9"/VERSION="1.0.10"/;s/^RELEASED_STATE_WRITERS="/RELEASED_STATE_WRITERS="1.0.9 /' "$current" >"$work/next"
engine=$work/next
run 0 reapply
engine=$current
test ! -e "$1"
cmp "$state/state" "$work/sealed"
cp "$work/published" "$1"
chmod 600 "$1"
echo extra >>"$1"
run 3 reapply
run 3 remove --yes
test -f "$1"
run 1 restore --firmware-links --dry-run
head -c 90 "$work/published" >"$1"
run 0 restore --firmware-links --dry-run
sed 's/^sha256=./sha256=z/' "$work/published" >"$1"
run 1 restore --firmware-links --dry-run
cp "$work/published" "$1"
run 1 restore --dry-run
run 0 restore --firmware-links --dry-run
test -f "$1"
# Fault after the first link. The sealed retry must preserve the choice.
# Expand in the injected shell function, not the test runner.
# shellcheck disable=SC2016
{ echo 'ln() { case "$3" in */S99gl-cloud) return 1 ;; esac; command ln "$@"; }'; cat "$current"; } >"$work/fault"
engine=$work/fault
run 1 restore --firmware-links
test -L "$root/etc/rc.d/S95gl_s2s"
test ! -L "$root/etc/rc.d/S99gl-cloud"
engine=$current
FYGC_CORE_ONLY=1 run 0 status
grep -qx 'interrupted firmware links' "$work/out"
if grep -q '^can ' "$work/out"; then exit 1; fi
engine=$work/v108
run 3 status
engine=$current
run 3 restore
test -e "$state/state"
run 0 restore --firmware-links --dry-run
run 0 restore --firmware-links
test ! -e "$state"
test "$(readlink "$root/etc/rc.d/S99gl-cloud")" = ../init.d/gl-cloud
test "$(readlink "$root/etc/rc.d/S95gl_s2s")" = ../init.d/gl_s2s
test ! -L "$root/etc/rc.d/S99rtty"
echo "RTTY migration and firmware links passed ($shell)"
