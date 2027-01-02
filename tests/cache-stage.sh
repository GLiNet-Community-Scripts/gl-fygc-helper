#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Exercise the actual cache writer without signing or touching the host package manager.
set -eu
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/fygc-stage.XXXXXX")
trap 'rm -rf "$work"' EXIT
ROOT=$work
# The sourced engine functions read these variables.
MODE=fixture
offline=3
plugin_engine=/engine
CACHE=$ROOT/etc/gl-fygc-cache
mkdir "$ROOT/etc" "$ROOT/source"
touch "$ROOT/engine"
sed -n '/^exists()/p; /^regular()/p; /^valid_path()/,/^}/p; /^safe_dir()/,/^)/p;
 /^safe_file()/,/^}/p; /^mode_of()/,/^}/p; /^single_file()/,/^}/p; /^exact_dir()/,/^)/p;
 /^cache_safe()/,/^# Return a nonnumeric sentinel/p; /^cache_stop()/,/^}/p;
 /^install_update()/,/^)/p' src/scripts/gl-fygc-helper >"$work/functions"
sed -n '/^fail()/p; /^absent()/p; /^fresh()/,/^}/p' packaging/install.sh.in |
	sed "s|/etc/|$ROOT/etc/|g; s/@FILES@//; s/\$3==0 \&\& \$4==0/\$3==$(id -u) \&\& \$4==$(id -g)/" >>"$work/functions"
# shellcheck disable=SC1091
. "$work/functions"
cd "$ROOT/source"
for path in /etc/gl-fygc-cache.pending /etc/gl-fygc-cache.pending/gl-fygc-cache/release; do
	if valid_path "$path"; then exit 1; fi
done
verifier=true
advisory=-
export MODE offline plugin_engine verifier
update_idle() { return 0; }
package_ok() { return 0; }
registration_count() { if [ "${fault#cleanup-}" = database ] && [ -e "$CACHE/release" ]; then echo broken; else echo 1; fi; }
df() {
	free=4096
	case "$fault" in
	tight) free=1048 ;;
	drop) [ ! -f "$CACHE.pending/gl-fygc-cache/release.sig" ] || free=1023 ;;
	esac
	echo "overlay 9000 0 $free 50% /"
}
mv() {
	[ "$1" = -n ] || return 1
	if [ "$fault" = collision ]; then mkdir "$CACHE"; echo foreign > "$CACHE/other"; fi
	command mv "$@"
}
rmdir() {
	case "$fault" in
	cleanup*) if [ "$1" = "$CACHE.pending" ] && [ -f "$CACHE/release.sig" ]; then return 1; fi ;;
	esac
	command rmdir "$@"
}
logger() { echo "$*" >>"$work/logger"; return 1; }
sync() { :; }
for name in payload.ipk payload.apk release release.sig; do echo test >"$name"; done
mkdir "$CACHE"
echo old > "$CACHE/release"
refuse() {
	rc=0
	result=$(cache_pair 1.0.8 "$1") || rc=$?
	if [ "$rc" != 14 ] || [ "$result" != "cache reason $2" ] || [ -e "$CACHE.pending" ]; then
		echo "unexpected $fault: rc=$rc $result"; exit 1
	fi
}
for fault in tight drop; do
	refuse replace space
	grep -qx old "$CACHE/release"
done
fault=ok
cache_pair 1.0.8 replace
grep -qx test "$CACHE/release"
clear_cache
fault=collision
refuse missing publication
grep -qx foreign "$CACHE/other"
[ ! -e "$CACHE/gl-fygc-cache" ]
rm "$CACHE/other"; rmdir "$CACHE"
fault=database
refuse missing unconfirmed
grep -qx test "$CACHE/release"
clear_cache
fault=cleanup-database
rc=0
result=$(cache_pair 1.0.8 missing) || rc=$?
[ "$rc" = 14 ] && [ "$result" = 'cache reason unconfirmed' ] || exit 1
[ ! -e "$work/logger" ]
clear_cache
fault=cleanup
cache_pair 1.0.8 missing
grep -q 'Staging directory cleanup deferred' "$work/logger"
[ -d "$CACHE.pending" ]
fault=ok
clear_pending_cache
[ ! -e "$CACHE.pending" ]
mkdir "$CACHE.pending"
ln -s "$CACHE" "$CACHE.pending/gl-fygc-cache"
if clear_pending_cache; then exit 1; fi
rm "$CACHE.pending/gl-fygc-cache"
mkdir -p "$CACHE.pending/gl-fygc-cache"
touch "$CACHE.pending/gl-fygc-cache/release"
touch "$CACHE.pending/.other"
if clear_pending_cache; then exit 1; fi
[ -f "$CACHE.pending/gl-fygc-cache/release" ]
rm "$CACHE.pending/.other"
clear_pending_cache
[ ! -e "$CACHE.pending" ]
for name in payload.ipk payload.apk release release.sig; do cmp -s "$name" "$CACHE/$name"; done
clear_cache
# Exercise the direct-install preflight with no network or real manager.
scheduled=0
PHASE=none
N_PACKAGES=0
fault=ok
cache_status() { echo 'cache missing'; }
dashboard_dirs() { return 0; }
purge() { return 0; }
preflight() {
	rc=0
	result=$(install_update 9<&-) || rc=$?
	[ "$rc" = "$1" ] && [ "$result" = "cache reason $2" ] || exit 1
}
preflight 4 none
N_PACKAGES=1
touch "$ROOT/engine.purging"
preflight 4 uninstalling
rm "$ROOT/engine.purging"
preflight 14 lock
idle() { return 0; }
engine=$ROOT/engine
db=$ROOT/db
export scheduled PHASE N_PACKAGES engine db
echo 'Package: base' >"$db"
mkdir -p "$ROOT/etc/nginx/gl-conf.d"
chmod 755 "$ROOT/etc/nginx" "$ROOT/etc/nginx/gl-conf.d"
(fresh)
mkdir -p "$CACHE.pending/gl-fygc-cache"
for name in release .foreign; do
	touch "$CACHE.pending/gl-fygc-cache/$name"
	if result=$(fresh 2>&1); then exit 1; fi
	case "$result" in 'FYGC: Existing FYGC files or recovery data.'*) ;; *) exit 1 ;; esac
	test -f "$CACHE.pending/gl-fygc-cache/$name"
done
echo "Cache reserve, collision, publication and interruption checks passed"
