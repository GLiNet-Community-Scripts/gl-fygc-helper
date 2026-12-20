#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Trace real shell operations in the same isolated namespace as migration.sh.
set -eu
case "$*" in dash|"busybox sh") ;; *) exit 2 ;; esac
test "$(readlink /proc/1/exe)" = /usr/bin/bwrap
cd "$(dirname "$0")/.."
export PATH="$PWD/tests/stubs:$PATH" FYGC_ROOT="$PWD/tests/tmp/trace" TRACE="$PWD/tests/tmp/order"
mkdir "$FYGC_ROOT"
tests/mkfixture.sh "$FYGC_ROOT" opkg ddns-on
sed -i '/bindtime/d; /option token/d' "$FYGC_ROOT/etc/config/gl-cloud"
engine=$PWD/src/scripts/gl-fygc-helper
shell=$*
probe() {
 # shellcheck disable=SC2086,SC2016
 $shell -c '
 sync() { command sync || return 1; echo flush >>"$TRACE"; }
 mv() {
   command mv "$@" || return 1
   case "$2" in
    */gl-fygc-helper/state) echo state >>"$TRACE";;
    */gl-fygc-helper/saved/*) echo save >>"$TRACE";;
    */.gl-fygc-restored/journal) kill -TERM "$$";;
   esac
   case "$1" in *.fygc-tmp) echo publish >>"$TRACE";; esac
   return 0
 }
 cp() { command cp "$@" || return 1; case "$*" in *.fygc-tmp) echo copied >>"$TRACE";; esac; return 0; }
 uci() { case "$*" in *" commit "*) echo commit >>"$TRACE";; esac; command uci "$@"; }
 rm() { case "$*" in *"$FYGC_ROOT"/etc/config/*|*"$FYGC_ROOT"/etc/rc.d/*) echo unlink >>"$TRACE";; esac; command rm "$@"; }
 . "$0"' "$engine" "$@"
}
probe remove > tests/tmp/remove
rc=0
probe restore > tests/tmp/restore || rc=$?
test "$rc" = 143
test -d "$FYGC_ROOT/etc/.gl-fygc-restored/journal"
test ! -e "$FYGC_ROOT/etc/gl-fygc-helper"
failed=0
awk '
 /^flush$/ {dirty=""}
 /^(state|save|copied)$/ {dirty=$0; seen[$0]++}
 /^(commit|unlink|publish)$/ {
   seen[$0]++
   if (dirty!="") {print dirty,"before",$0,"without flush"; bad=1}
 }
 END {
   if (!seen["state"] || !seen["save"] || !seen["copied"] || !seen["unlink"] ||
       !seen["commit"] || seen["publish"]!=seen["copied"]) exit 1
   exit bad
 }' "$TRACE" || failed=1
rc=0
# shellcheck disable=SC2086
$shell "$engine" restore > tests/tmp/retry || rc=$?
echo "restore retry status $rc"
test ! -e "$FYGC_ROOT/etc/.gl-fygc-restored"
test "$rc" = 0 || failed=1
grep -qxF "restore cleanup completed" tests/tmp/retry || failed=1
# A second request with no receipt and no journal must still refuse.
rc=0
# shellcheck disable=SC2086
$shell "$engine" restore > tests/tmp/empty 2>&1 || rc=$?
test "$rc" = 3
exit "$failed"
