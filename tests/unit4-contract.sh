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
	"$@" src/scripts/gl-fygc-helper remove >"$work/remove"
	check_ddns >"$work/after"
	cmp "$work/before" "$work/after"
	"$@" src/scripts/gl-fygc-helper status >"$work/removed"
	"$@" src/scripts/gl-fygc-helper verify >"$work/verify"
	"$@" src/scripts/gl-fygc-helper restore >"$work/restore"
	check_ddns >"$work/after"
	cmp "$work/before" "$work/after"
	"$@" src/scripts/gl-fygc-helper status >"$work/restored"
	! grep -q 'gl_ddns stop' "$FYGC_ROOT/tmp/fygc-calls" 2>/dev/null || exit 1
	FYGC_CONTRACT="$work" texlua tests/unit4-rpc.lua
	echo "$pm $* helper contract and enabled DDNS passed"
done
