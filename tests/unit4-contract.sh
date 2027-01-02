#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Synthetic helper outputs for the Lua parser, with DDNS enabled throughout.
set -eu
cd "$(dirname "$0")/.."
case "$*" in dash|'busybox sh') ;; *) exit 2 ;; esac
mkdir -p tests/tmp
work=$(mktemp -d "$PWD/tests/tmp/contract.XXXXXX")
trap 'rm -rf "$work"' EXIT
PATH="$PWD/tests/stubs:$PATH"
export PATH FYGC_CORE_ONLY=1
for pm in opkg apk; do
	FYGC_ROOT="$work/$pm"
	export FYGC_ROOT
	mkdir "$FYGC_ROOT"
	tests/mkfixture.sh "$FYGC_ROOT" "$pm" ddns-on
	# Model an unbound owner. No forced confirmation is available to the dashboard.
	sed -i '/bindtime/d; /option token/d' "$FYGC_ROOT/etc/config/gl-cloud"
	check_ddns() {
		(cd "$FYGC_ROOT" && sha256sum etc/config/gl_ddns usr/bin/ddns-gl etc/init.d/gl_ddns &&
			readlink etc/rc.d/S95gl_ddns && readlink etc/rc.d/K10gl_ddns)
	}
	check_ddns >"$work/before"
	"$@" src/scripts/gl-fygc-helper status >"$work/stock"
	# Both fixed RPC commands must parse but refuse a fixture. Missing consent is a usage error.
	rc=0
	"$@" src/scripts/gl-fygc-helper repo-status >"$work/repo" || rc=$?
	[ "$rc" = 4 ] && [ ! -s "$work/repo" ] || exit 1
	rc=0
	"$@" src/scripts/gl-fygc-helper repo-add --confirm-repository >"$work/repo" || rc=$?
	[ "$rc" = 4 ] && [ ! -s "$work/repo" ] || exit 1
	rc=0
	"$@" src/scripts/gl-fygc-helper repo-add >"$work/repo" 2>"$work/usage" || rc=$?
	[ "$rc" = 2 ] && [ ! -s "$work/repo" ] || exit 1
	# Active cloud switches must not prevent an explicit removal.
	for name in single mixed; do
		sed -i "s/enable '0'/enable '1'/" "$FYGC_ROOT/etc/config/mptun"
		if [ "$name" = mixed ]; then sed -i "s/enable '0'/enable '1'/" "$FYGC_ROOT/etc/config/gl_s2s"; fi
		rc=0
		"$@" src/scripts/gl-fygc-helper remove --yes --dry-run >"$work/$name" || rc=$?
		[ "$rc" = 0 ] && [ ! -e "$FYGC_ROOT/etc/gl-fygc-helper" ] || exit 1
	done
	"$@" src/scripts/gl-fygc-helper remove --yes --firmware-defaults >"$work/remove"
	check_ddns >"$work/after"
	cmp "$work/before" "$work/after"
	"$@" src/scripts/gl-fygc-helper status >"$work/removed"
	"$@" src/scripts/gl-fygc-helper verify >"$work/verify"
	"$@" src/scripts/gl-fygc-helper restore >"$work/restore"
	check_ddns >"$work/after"
	cmp "$work/before" "$work/after"
	"$@" src/scripts/gl-fygc-helper status >"$work/restored"
	! grep -q 'gl_ddns stop' "$FYGC_ROOT/tmp/fygc-calls" 2>/dev/null || exit 1
	# Feed the real partial-removal output to the RPC parser. The unknown
	# file must survive unchanged even when the other components are gone.
	case "$pm" in apk) lists=lib/apk/packages ;; opkg) lists=usr/lib/opkg/info ;; esac
	sed -i '\|^/usr/bin/mptun$|d' "$FYGC_ROOT/$lists/mptun-core.list"
	cp "$FYGC_ROOT/$lists/mptun-core.list" "$FYGC_ROOT/rom/$lists/mptun-core.list"
	rm "$FYGC_ROOT/rom/usr/bin/mptun"
	sum=$(sha256sum <"$FYGC_ROOT/usr/bin/mptun")
	"$@" src/scripts/gl-fygc-helper status >"$work/unknown"
	rc=0
	"$@" src/scripts/gl-fygc-helper remove --yes --firmware-defaults >"$work/partial-result" || rc=$?
	[ "$rc" = 19 ]
	[ ! -e "$FYGC_ROOT/usr/bin/gl-cloud" ]
	[ "$sum" = "$(sha256sum <"$FYGC_ROOT/usr/bin/mptun")" ]
	"$@" src/scripts/gl-fygc-helper status >"$work/partial"
	grep -qxF "unrecognized /usr/bin/mptun ${sum%% *}" "$work/partial"
	check_ddns >"$work/after"
	cmp "$work/before" "$work/after"
	for session in legacy beta2 beta3; do
		FYGC_CONTRACT="$work" FYGC_TEST_SESSION="$session" texlua tests/unit4-rpc.lua
	done
	echo "$pm $* helper contract and enabled DDNS passed"
done
