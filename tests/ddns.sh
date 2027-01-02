#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# DDNS must remain outside every operation. Use a disposable PID namespace.
set -eu
test "$(readlink /proc/1/exe)" = /usr/bin/bwrap
case "$*" in dash|'busybox sh') engine_shell=$* ;; *) exit 2 ;; esac
cd "$(dirname "$0")/.."
export PATH="$PWD/tests/stubs:$PATH"
work=$(mktemp -d "$PWD/tests/tmp/ddns.XXXXXX")
out=$work/output
run() {
    expected=$1; shift
    rc=0
    # shellcheck disable=SC2086
    $engine_shell src/scripts/gl-fygc-helper "$@" >"$out" 2>&1 || rc=$?
    if grep -q 'CANARY' "$out"; then echo 'unexpected disclosure'; exit 1; fi
    if [ "$rc" != "$expected" ]; then
        echo "$pm $* expected $expected got $rc"; tail -6 "$out"; exit 1
    fi
}
snapshot() (
    cd "$FYGC_ROOT"
    sha256sum etc/config/gl_ddns etc/init.d/gl_ddns usr/bin/ddns-gl usr/share/ui/ddns.js
    readlink etc/rc.d/K10gl_ddns
    readlink etc/rc.d/S95gl_ddns
)
unchanged() {
    snapshot >"$work/after"
    cmp "$work/before" "$work/after"
    if grep -q 'gl_ddns stop' "$FYGC_ROOT/tmp/fygc-calls" 2>/dev/null; then exit 1; fi
}
for pm in opkg apk; do
    for variant in stock ddns-on; do
        FYGC_ROOT=$work/$pm-$variant
        export FYGC_ROOT
        mkdir "$FYGC_ROOT"
        tests/mkfixture.sh "$FYGC_ROOT" "$pm" "$variant"
        snapshot >"$work/before"
        run 2 remove --yes --with-ddns
        test ! -e "$FYGC_ROOT/etc/gl-fygc-helper"
        unchanged
        run 0 remove --yes
        unchanged
        grep -qx 'options=defaults' "$FYGC_ROOT/etc/gl-fygc-helper/state"
        run 0 reapply
        unchanged
        run 0 verify
        run 0 restore
        unchanged
        # A core package list must never authorize removal of the DDNS configuration.
        case "$pm" in opkg) dir=usr/lib/opkg/info ;; apk) dir=lib/apk/packages ;; esac
        list=$FYGC_ROOT/$dir/gl-sdk4-cloud.list
        cp "$list" "$work/list"
        for path in /etc/config/gl_ddns /usr/bin/ddns-gl /usr/lib/oui-httpd/rpc/ddns \
            /usr/lib/oui-httpd/rpc/ddns.so /www/i18n/gl-sdk4-ui-dynamicdns.en.json; do
            echo "$path" >>"$list"
            run 4 remove --yes
            test ! -e "$FYGC_ROOT/etc/gl-fygc-helper"
            unchanged
            cp "$work/list" "$list"
        done
        echo "$pm $engine_shell $variant DDNS preservation passed"
    done
done
