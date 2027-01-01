#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# run-tests.sh: test suite for the gl-fygc-helper engine (status and verify).
#
# usage: tests/run-tests.sh [shell words...]
# The words name the shell that runs the engine (default: sh). Examples:
#   tests/run-tests.sh dash
#   tests/run-tests.sh busybox sh
# Run from the repository root with an isolated PID namespace, for example
# bwrap --ro-bind / / --dev /dev --unshare-all --proc /proc --tmpfs /tmp \
#   --tmpfs "$PWD/tests/tmp" -- sh tests/run-tests.sh dash

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
case "$(readlink /proc/1/exe)" in
*/bwrap) ;;
*) echo 'Run in a private bwrap PID namespace (see tests/run-tests.sh).' >&2; exit 2 ;;
esac
test -r "$HERE/defaults.sh" || { echo 'Missing tests/defaults.sh' >&2; exit 2; }
ENGINE="$REPO/src/scripts/gl-fygc-helper"
version=$(sed -n 's/^VERSION="\([0-9.]*\)"$/\1/p' "$ENGINE")
test -n "$version" || exit 1
MKFIX="$HERE/mkfixture.sh"
if [ "$#" -gt 0 ]; then
	SH_CMD="$*"
else
	SH_CMD="sh"
fi
mkdir -p "$HERE/tmp" || exit 1
TMP=$(mktemp -d "$HERE/tmp/suite.XXXXXX") || exit 1
PATH=$HERE/stubs:$PATH
export PATH
CANARY_A='SECRET-CANARY-7731'
CANARY_B='1700000000'

PASS=0
FAIL=0

ok() {
	PASS=$((PASS + 1))
}

bad() {
	FAIL=$((FAIL + 1))
	printf 'FAIL: %s\n' "$1"
}

# check <description> <exit status of the condition>
check() {
	if [ "$2" -eq 0 ]; then ok; else bad "$1"; fi
}

has() { grep -qxF -- "$2" "$1"; }
hasre() { grep -q -- "$2" "$1"; }
lastline() { tail -n 1 "$1"; }

mkdir -p "$TMP/res"
printf 'engine shell: %s\n' "$SH_CMD"

# Defaults fixtures use synthetic stop scripts and require PID isolation.
(cd "$REPO" && sh tests/defaults.sh "$SH_CMD") || exit 1

snap() (
	cd "$1" || exit 1
	/usr/bin/find . -printf '%p %m %s %l\n' | LC_ALL=C sort
	find . -type f -exec cksum {} + | LC_ALL=C sort -k 3
)
PMS="opkg apk"
VARIANTS="stock removed partial linkonly none dependent noversion nopm nodb"

# Build and run everything first; assertions read the saved results.
for pm in $PMS; do
	for v in $VARIANTS; do
		t="$TMP/$pm-$v"
		mkdir -p "$t"
		sh "$MKFIX" "$t" "$pm" "$v" || bad "mkfixture $pm $v"
		if [ "$v" = stock ]; then snap "$t" >"$TMP/snap-$pm-before.txt"; fi
		for key in status verify; do
			# shellcheck disable=SC2086 # SH_CMD is a shell command given as words
			FYGC_ROOT="$t" $SH_CMD "$ENGINE" "$key" >"$TMP/res/$pm-$v.$key.out" 2>"$TMP/res/$pm-$v.$key.err"
			printf '%s\n' "$?" >"$TMP/res/$pm-$v.$key.rc"
		done
	done
done

rc() { cat "$TMP/res/$1-$2.$3.rc"; }
out() { printf '%s\n' "$TMP/res/$1-$2.$3.out"; }

# Run the engine once more with arbitrary arguments (usage tests); result in UOUT, URC.
uengine() {
	# shellcheck disable=SC2086 # SH_CMD is a shell command given as words
	FYGC_ROOT="$TMP/opkg-stock" $SH_CMD "$ENGINE" "$@" >"$TMP/u.out" 2>"$TMP/u.err"
	URC=$?
	cat "$TMP/u.out" "$TMP/u.err" >>"$TMP/res/usage.all"
}

for pm in $PMS; do
	# 1. stock
	f=$(out "$pm" stock verify)
	[ "$(rc "$pm" stock verify)" = 1 ]
	check "1 $pm stock verify exit 1" $?
	has "$f" 'FOUND pkg gl-sdk4-cloud present 7/7'
	check "1 $pm stock verify FOUND pkg gl-sdk4-cloud present" $?
	has "$f" 'FOUND boot gl-cloud S99gl-cloud'
	check "1 $pm stock verify FOUND boot gl-cloud" $?
	n=$(grep -c '^FOUND ' "$f")
	[ "$(lastline "$f")" = "verify failed $n" ]
	check "1 $pm stock verify closing line count equals FOUND lines ($n)" $?
	f=$(out "$pm" stock status)
	[ "$(rc "$pm" stock status)" = 0 ]
	check "1 $pm stock status exit 0" $?
	[ "$(lastline "$f")" = "state stock" ]
	check "1 $pm stock status state stock" $?
	has "$f" 'pkg gl-sdk4-p2p-daemon absent 0/0'
	check "1 $pm stock status absent package" $?
	has "$f" 'bound yes'
	check "1 $pm stock status bound yes" $?
	has "$f" 'proc none'
	check "1 $pm stock status scans processes" $?
	has "$f" 'switch rtty.general.ssh_en 1'
	check "1 $pm stock status reads switches" $?
	has "$f" "gl-fygc-helper $version"
	check "1 $pm stock status version line" $?
	has "$f" "package-manager $pm"
	check "1 $pm stock status package-manager" $?
	has "$f" 'firmware 9.9.9'
	check "1 $pm stock status firmware" $?
	has "$f" 'svc gl_s2s init=yes boot=yes'
	check "1 $pm stock status svc gl_s2s" $?
	hasre "$f" '^root .* fixture$'
	check "1 $pm stock status root line" $?

	# 2. removed
	f=$(out "$pm" removed verify)
	[ "$(rc "$pm" removed verify)" = 0 ] && [ "$(lastline "$f")" = "verify clean" ]
	check "2 $pm removed verify clean exit 0" $?
	f=$(out "$pm" removed status)
	[ "$(lastline "$f")" = "state removed" ]
	check "2 $pm removed status state removed" $?
	has "$f" 'bound no'
	check "2 $pm removed status bound no" $?

	# 3. partial
	f=$(out "$pm" partial verify)
	[ "$(rc "$pm" partial verify)" = 1 ]
	check "3 $pm partial verify exit 1" $?
	has "$f" 'FOUND pkg gl-sdk4-cloud partial 6/7'
	check "3 $pm partial verify FOUND partial" $?
	f=$(out "$pm" partial status)
	[ "$(lastline "$f")" = "state partial" ]
	check "3 $pm partial status state partial" $?

	# 4. linkonly
	f=$(out "$pm" linkonly verify)
	[ "$(rc "$pm" linkonly verify)" = 1 ]
	check "4 $pm linkonly verify exit 1" $?
	[ "$(grep -c '^FOUND ' "$f")" = 1 ] && has "$f" 'FOUND boot gl-cloud S99gl-cloud'
	check "4 $pm linkonly only finding is the boot link" $?
	f=$(out "$pm" linkonly status)
	[ "$(lastline "$f")" = "state partial" ]
	check "4 $pm linkonly status state partial" $?

	# 5. none
	f=$(out "$pm" none verify)
	[ "$(rc "$pm" none verify)" = 0 ] && [ "$(lastline "$f")" = "verify clean none-applicable" ]
	check "5 $pm none verify clean none-applicable" $?
	f=$(out "$pm" none status)
	[ "$(lastline "$f")" = "state none" ]
	check "5 $pm none status state none" $?

	# 6. dependent
	f=$(out "$pm" dependent status)
	has "$f" 'dependent foo-extra needs gl-sdk4-cloud'
	check "6 $pm dependent line" $?
	[ "$(grep -c '^dependent ' "$f")" = 1 ]
	check "6 $pm dependent exactly one line" $?
	f=$(out "$pm" stock status)
	[ "$(grep -c '^dependent ' "$f")" = 0 ]
	check "6 $pm stock has no dependent line" $?

	# 8. DDNS
	f=$(out "$pm" stock status)
	# The fixture's absolute root may itself contain the word ddns.
	[ "$(grep -v '^root ' "$f" | grep -ci 'ddns')" = 0 ]
	check "8 $pm stock status excludes DDNS" $?
	[ "$(rc "$pm" removed verify)" = 0 ] && [ -f "$TMP/$pm-removed/usr/bin/ddns-gl" ]
	check "8 $pm verify clean with DDNS present" $?

	# 9. unreadable systems
	for v in noversion nopm nodb; do
		for key in status verify; do
			[ "$(rc "$pm" "$v" "$key")" = 3 ]
			check "9 $pm $v $key exit 3" $?
			[ "$(grep -c clean "$(out "$pm" "$v" "$key")")" = 0 ]
			check "9 $pm $v $key no 'clean' on stdout" $?
			head -n 1 "$TMP/res/$pm-$v.$key.err" | grep -q '^gl-fygc-helper: '
			check "9 $pm $v $key stderr message prefix" $?
		done
	done
done

# 10. usage
uengine
[ "$URC" = 2 ]
check "10 no command exit 2" $?
uengine bogus
[ "$URC" = 2 ]
check "10 bogus exit 2" $?
uengine status --bogus
[ "$URC" = 2 ]
check "10 status --bogus exit 2" $?
uengine verify extra
[ "$URC" = 2 ]
check "10 verify extra exit 2" $?
uengine help
[ "$URC" = 0 ] && grep -q '^usage:' "$TMP/u.out"
check "10 help exit 0 with usage" $?
! grep -qF -- '--with-ddns' "$TMP/u.out"
check "10 help omits retired option" $?
uengine -h
[ "$URC" = 0 ]
check "10 -h exit 0" $?

# Extra environment checks: root not a directory; trailing slash accepted.
# shellcheck disable=SC2086 # SH_CMD is a shell command given as words
FYGC_ROOT="$TMP/does-not-exist" $SH_CMD "$ENGINE" status >"$TMP/x.out" 2>"$TMP/x.err"
x=$?
[ "$x" = 3 ] && [ ! -s "$TMP/x.out" ]
check "extra: nonexistent FYGC_ROOT exits 3 with empty stdout" $?
# shellcheck disable=SC2086 # SH_CMD is a shell command given as words
FYGC_ROOT="$TMP/opkg-stock/" $SH_CMD "$ENGINE" status >"$TMP/x.out" 2>"$TMP/x.err"
x=$?
[ "$x" = 0 ] && [ "$(lastline "$TMP/x.out")" = "state stock" ] && ! grep -q '^root .*//' "$TMP/x.out"
check "extra: trailing slash on FYGC_ROOT stripped" $?

# 7. near miss, 11. secrets: over every output (stdout and stderr) of every command.
cat "$TMP"/res/*.out "$TMP"/res/*.err "$TMP/res/usage.all" "$TMP/x.out" "$TMP/x.err" >"$TMP/all-output.txt"
[ -s "$TMP/all-output.txt" ]
check "7/11 combined output is not empty (the greps below can see something)" $?
grep -q 'openvpn_init_tap_s2s' "$TMP/all-output.txt"
[ $? -eq 1 ]
check "7 near-miss name appears in no output" $?
grep -qF "$CANARY_A" "$TMP/all-output.txt"
[ $? -eq 1 ]
check "11 canary token appears in no output" $?
grep -qF "$CANARY_B" "$TMP/all-output.txt"
[ $? -eq 1 ]
check "11 canary bind time appears in no output" $?
# Lint of the greps: both strings really are in the trees, so a clean result means something.
grep -rqF "$CANARY_A" "$TMP/opkg-stock/etc/config" && grep -rqF "$CANARY_B" "$TMP/opkg-stock/etc/config"
check "11 lint: the canaries are present in the stock tree" $?
[ -L "$TMP/opkg-stock/etc/rc.d/S12openvpn_init_tap_s2s" ]
check "7 lint: the near-miss link is present in the stock tree" $?

# 12. read-only
for pm in $PMS; do
	t="$TMP/$pm-stock"
	for a in status verify remove; do
		# shellcheck disable=SC2086 # SH_CMD is a shell command given as words
		FYGC_ROOT="$t" $SH_CMD "$ENGINE" "$a" --with-ddns >/dev/null 2>&1
		[ "$?" = 2 ]
		check "12 $pm $a rejects retired --with-ddns" $?
	done
	snap "$t" >"$TMP/snap-$pm-after.txt"
	cmp -s "$TMP/snap-$pm-before.txt" "$TMP/snap-$pm-after.txt"
	check "12 $pm read-only commands and rejected options leave tree unchanged" $?
	[ -s "$TMP/snap-$pm-before.txt" ]
	check "12 $pm lint: the snapshot is not empty" $?
done
# Lint of the snapshot: a change must be seen.
printf 'x\n' >"$TMP/opkg-stock/etc/probe-file"
snap "$TMP/opkg-stock" >"$TMP/snap-lint.txt"
cmp -s "$TMP/snap-opkg-before.txt" "$TMP/snap-lint.txt"
[ $? -eq 1 ]
check "12 lint: the snapshot detects an added file" $?
rm -f "$TMP/opkg-stock/etc/probe-file"

# The engine always receives an absolute, synthetic tree. Keep every result for leak checks.
seqno=0
run() {
	seqno=$((seqno+1)); out=$TMP/res/action-$seqno.out; err=$TMP/res/action-$seqno.err
	if [ -n "${CUT_BEFORE:-}" ]; then
		# Interrupt marker publication before its atomic rename.
		# shellcheck disable=SC2086,SC2016
		FYGC_ROOT="$t" ENGINE_PATH="$ENGINE" $SH_CMD -c '
			mv() {
				case "${1##*/}/$2" in
				state.tmp.*/"$FYGC_ROOT/etc/gl-fygc-helper/state") exit 143 ;;
				esac
				command mv "$@"
			}
			. "$ENGINE_PATH"
		' "$ENGINE" "$@" >"$out" 2>"$err"
		result=$?
	else
		# SH_CMD is the argument vector supplied by the caller.
		# shellcheck disable=SC2086
		FYGC_ROOT="$t" $SH_CMD "$ENGINE" "$@" >"$out" 2>"$err"
		result=$?
	fi
}
want() { [ "$result" = "$1" ]; check "$pm $v $2 exit $1 (got $result, run $seqno)" $?; }
line() { has "$out" "$1"; check "$pm $v run $seqno line $1" $?; }
newtree() {
	v=$1; t=$TMP/$pm-$v-${2:-new}
	mkdir -p "$t" && sh "$MKFIX" "$t" "$pm" "$v" || exit 1
	st=$t/etc/gl-fygc-helper
}
active_service() {
	printf '{"%s":{"instances":{"instance1":{"running":true,"command":["eco","%s"]}}}}\n' "$1" "$CANARY_A" >"$t/tmp/procd-$1"
}
snapshot_check() {
	snap "$t" >"$TMP/current"
	cmp -s "$TMP/before" "$TMP/current"; check "$pm $v $1 snapshot" $?
}
predicted() {
	# The permission notice appears verbatim before the planned actions.
	sed -n '\|^After a Keep Settings upgrade, FYGC may remove group write access from /etc only (0775 to 0755) while GoodCloud is removed\. Restoring GoodCloud leaves 0755 in place\.$|p; s/^WOULD //p' "$1" |
		sed '/^proc /d' >"$TMP/proposed"
	sed '/^verify /,$d; /^proc /d; s/ rc=[0-9]*$//' "$2" >"$TMP/done"
	cmp -s "$TMP/proposed" "$TMP/done"; check "$pm $v ordered preview actions" $?
}
preview_review() {
	snap "$t" >"$TMP/before"
	run remove --yes --dry-run; want 0 preview
	line "WOULD keep unrecognized $1"
	line 'WOULD stop mptun skipped unrecognized'
	line 'WOULD state partial (unrecognized files kept for review)'
	! has "$out" 'WOULD state removed'; check "$pm $v preview does not promise complete removal" $?
	snapshot_check 'preview with unrecognized files'
}
# Build the expected tree with disabled configs and the effects of successful stops.
expected_roundtrip() {
	expect=$TMP/expected-$pm-$v-core
	cp -Rp "$t" "$expect" || exit 1
	rm -f "$expect"/etc/uci-defaults/* "$expect/etc/rc.d/S99rtty" "$expect/etc/rc.d/S90gl-alarm"
	sed "s/enable '1'/enable '0'/" "$t/rom/etc/config/gl-cloud" >"$expect/etc/config/gl-cloud"
	printf "config rtty 'general'\n\toption ssh_en '0'\n\toption web_en '0'\n" >"$expect/etc/config/rtty"
	for file in gl-cloud rtty gl_s2s mptun; do chmod 600 "$expect/etc/config/$file"; done
	if [ -n "$ordered" ]; then
		for svc in $ordered; do rm -f "$expect/tmp/procd-$svc"; done
		(umask 077; for svc in $ordered; do printf '%s stop\n' "$svc"; done >"$expect/tmp/fygc-calls")
	fi
	snap "$expect" >"$TMP/round-expected"
}
for pm in $PMS; do
	for variant in stock booted; do
		newtree "$variant" core
		ordered=; inactive='mptun gl_s2s'
		if [ "$variant" = stock ]; then
			ordered='rtty gl-cloud gl-alarm'
			for svc in $ordered; do active_service "$svc"; done
		else
			inactive="$inactive rtty gl-cloud gl-alarm"
		fi
		expected_roundtrip
		run status; want 0 status; line 'state stock'
		if [ "$variant" = booted ]; then line 'firstboot 0/2'; else line 'firstboot 2/2'; fi
		snap "$t" >"$TMP/before"
		run remove --dry-run --yes; want 0 preview; preview=$out
		snapshot_check preview
		run remove --yes; want 0 remove; predicted "$preview" "$out"
		line 'state removed'; line 'verify clean'
		for svc in $inactive; do line "stop $svc inactive"; done
		for svc in $ordered; do line "stop $svc rc=0"; done
		if [ -n "$ordered" ]; then
			cmp -s "$expect/tmp/fygc-calls" "$t/tmp/fygc-calls"; check "$pm $v stop order" $?
		else
			[ ! -e "$t/tmp/fygc-calls" ]; check "$pm $v no inactive stops" $?
		fi
		[ "$(stat -c '%a' "$st")" = 700 ] &&
			[ -z "$(find "$st/saved" -type d ! -perm 700 -print -o -type f ! -perm 600 -print)" ]
		check "$pm $v private copies" $?
		[ -L "$t/etc/rc.d/K10gl_ddns" ] && [ -L "$t/etc/rc.d/S95gl_ddns" ] &&
			cmp -s "$t/etc/config/gl_ddns" "$expect/etc/config/gl_ddns" &&
			cmp -s "$t/etc/init.d/gl_ddns" "$expect/etc/init.d/gl_ddns" &&
			cmp -s "$t/usr/share/ui/ddns.js" "$expect/usr/share/ui/ddns.js" &&
			cmp -s "$t/usr/bin/ddns-gl" "$expect/usr/bin/ddns-gl"
		check "$pm $v DDNS preserved" $?
		for near in S95gl_s2s_old S9rtty S100rtty S99gl-cloud.bak S12openvpn_init_tap_s2s; do
			[ -L "$t/etc/rc.d/$near" ]; check "$pm $v retained $near" $?
		done
		run verify; want 0 verify; line 'verify clean'
		run status; want 0 status; line 'fygc removed'
		snap "$t" >"$TMP/before"
		run remove --yes; want 0 reremove; snapshot_check reremove
		run restore --dry-run; want 0 preview; snapshot_check 'restore preview'
		run restore; want 0 restore; line 'restore done'
		snap "$t" >"$TMP/round-restored"
		cmp -s "$TMP/round-expected" "$TMP/round-restored"; check "$pm $v complete tree round trip" $?
	done
	# Recheck transient service observations only. Never replay removal.
	newtree stock dashboard
	probe=$t/tmp/procd-mptun
	printf 'timeout\nidle\n' >"$probe.sequence"
	FYGC_CORE_ONLY=1 run remove --yes
	want 0 'dashboard final retry'; line 'verify clean'
	[ "$(wc -l <"$probe.calls")" -eq 2 ] && has "$st/state" 'phase=removed'
	check "$pm dashboard verified before recording removal" $?
	for scenario in transient persistent invalid mixed; do
		: >"$probe.calls"
		printf 'timeout\nidle\n' >"$probe.sequence"
		rc=0; calls=2
		case "$scenario" in
		persistent) printf 'timeout\ntimeout\nidle\n' >"$probe.sequence"; rc=8 ;;
		invalid) echo invalid >"$probe.sequence"; rc=1; calls=1 ;;
		mixed) echo invalid >"$t/tmp/procd-rtty.sequence"; rc=1; calls=1 ;;
		esac
		FYGC_CORE_ONLY=1 run verify; want "$rc" "dashboard $scenario"
		[ "$(wc -l <"$probe.calls")" -eq "$calls" ]
		check "$pm dashboard $scenario query bound" $?
		if [ "$rc" = 0 ]; then
			[ "$(cat "$out")" = 'verify clean' ]; check "$pm exact verification output" $?
		else
			! has "$out" 'verify clean'; check "$pm no false success" $?
		fi
	done
	exec 8<"$t/etc"
	flock -n 8 || exit 1
	for op in status verify restore remove; do
		FYGC_CORE_ONLY=1 run "$op"; want 9 "dashboard busy $op"
	done
	exec 8<&-
	echo conflict >"$probe.sequence"
	FYGC_CORE_ONLY=1 run verify; want 1 'second scan catches new file'
	line 'FOUND file /usr/bin/gl-cloud'
	newtree stock persistent-final
	printf 'timeout\ntimeout\nidle\n' >"$t/tmp/procd-mptun.sequence"
	FYGC_CORE_ONLY=1 run remove --yes; want 8 'unverified removal'
	has "$st/state" 'phase=removing' && ! has "$out" 'verify clean'
	check "$pm failed check leaves journal incomplete" $?

	newtree stock dashboard-preflight
	sed -i '/bindtime/d' "$t/etc/config/gl-cloud"
	echo ERROR >"$t/tmp/procd-gl-alarm"
	snap "$t" >"$TMP/before"
	FYGC_CORE_ONLY=1 run remove --yes; want 11 'dashboard transient before writes'
	snapshot_check 'dashboard transient before writes'
	line 'check runtime unavailable gl-alarm'
	[ ! -e "$t/tmp/fygc-calls" ] && [ ! -e "$st/state" ]
	check "$pm dashboard transient no stops or journal" $?
	run remove --yes; want 4 'CLI preserves transient exit'
	echo invalid >"$t/tmp/procd-rtty"
	FYGC_CORE_ONLY=1 run remove --yes; want 4 'hard refusal wins over transient'

	# A later unknown state must block even the first active stop.
	for cause in error malformed pending wg1 mptun0 missing-active missing-wg1 missing-mptun0; do
		newtree stock "runtime-$cause"
		active_service gl-cloud
		case "$cause" in
		error) echo ERROR >"$t/tmp/procd-gl-alarm" ;;
		malformed) echo '{"gl-alarm":' >"$t/tmp/procd-gl-alarm" ;;
		pending) echo '{"gl-alarm":{"instances":{"instance1":{"running":false}}}}' >"$t/tmp/procd-gl-alarm" ;;
		wg1|mptun0) mkdir -p "$t/sys/class/net/$cause" ;;
		missing-active) rm "$t/etc/init.d/mptun"; active_service mptun ;;
		missing-wg1) rm "$t/etc/init.d/gl_s2s"; mkdir -p "$t/sys/class/net/wg1" ;;
		missing-mptun0) rm "$t/etc/init.d/mptun"; mkdir -p "$t/sys/class/net/mptun0" ;;
		esac
		snap "$t" >"$TMP/before"
		run remove --yes --dry-run; want 4 "$cause preview"; snapshot_check "$cause preview"
		run remove --yes; want 4 "$cause removal"; snapshot_check "$cause removal"
	done
	newtree stock trigger-only
	echo '{"rtty":{"triggers":[]}}' >"$t/tmp/procd-rtty"
	run remove --yes; want 0 'idle trigger registration'; line 'stop rtty inactive'
	[ ! -e "$t/tmp/fygc-calls" ]; check "$pm triggers alone do not cause stops" $?

	# A zero exit alone cannot establish that procd released the service.
	for cause in nonzero persistent; do
		newtree stock "stop-$cause"
		active_service gl-alarm
		if [ "$cause" = nonzero ]; then
			echo 'exit 1' >>"$t/etc/init.d/gl-alarm"
		else
			cp "$t/tmp/procd-gl-alarm" "$t/tmp/respawn"
			# shellcheck disable=SC2016
			echo 'cp "$FYGC_ROOT/tmp/respawn" "$FYGC_ROOT/tmp/procd-gl-alarm"' >>"$t/etc/init.d/gl-alarm"
		fi
		cp -p "$t/etc/init.d/gl-alarm" "$t/rom/etc/init.d/gl-alarm"
		run remove --yes; want 4 "$cause stop"
		has "$t/tmp/fygc-calls" 'gl-alarm stop' && has "$st/state" 'phase=removing' &&
			[ -f "$t/usr/bin/alarm_event_report" ] && ! has "$out" 'verify clean'
		check "$pm $cause stop preserves payload" $?
		run restore; want 4 "no rollback after $cause stop"
		rm -f "$t/tmp/procd-gl-alarm"
		run remove --yes; want 0 resume
		run restore; want 0 "$cause restore"
	done

	# A later stop can bring back a service already checked as idle.
	for cause in procd mptun0 wg1; do
		newtree stock "reactivated-$cause"
		active_service gl-cloud
		init=$t/etc/init.d/gl-cloud
		case "$cause" in
		procd)
			active_service mptun
			mv "$t/tmp/procd-mptun" "$t/tmp/later"
			# shellcheck disable=SC2016
			echo 'mv "$FYGC_ROOT/tmp/later" "$FYGC_ROOT/tmp/procd-mptun"' >>"$init" ;;
		mptun0|wg1)
			# shellcheck disable=SC2016
			printf 'mkdir -p "$FYGC_ROOT/sys/class/net/%s"\n' "$cause" >>"$init" ;;
		esac
		cp -p "$init" "$t/rom/etc/init.d/gl-cloud"
		for dir in etc/config etc/rc.d usr; do snap "$t/$dir"; done >"$TMP/before"
		run remove --yes; want 4 "reactivated $cause"
		line 'stop gl-cloud rc=0'
		[ "$(cat "$t/tmp/fygc-calls")" = 'gl-cloud stop' ] && has "$st/state" 'phase=removing'
		check "$pm $cause reactivation refuses without further stops" $?
		for dir in etc/config etc/rc.d usr; do snap "$t/$dir"; done >"$TMP/current"
		cmp -s "$TMP/before" "$TMP/current"; check "$pm $cause preserves switches, links and payload" $?
		run restore; want 4 "no rollback after $cause reactivation"
		rm -f "$t/tmp/procd-mptun"
		rmdir "$t/sys/class/net/$cause" 2>/dev/null || :
		run remove --yes; want 0 resume
		run restore; want 0 "reactivated $cause restore"
		[ ! -d "$st" ] && [ -f "$t/usr/bin/mptun" ]; check "$pm $cause recovery complete" $?
	done

	# An earlier stop can make a later probe fail after the journal is published.
	for recovery in resume restore; do
		newtree stock "late-$recovery"
		active_service rtty; active_service gl-cloud
		# shellcheck disable=SC2016
		echo 'echo ERROR >"$FYGC_ROOT/tmp/procd-gl-cloud"' >>"$t/etc/init.d/rtty"
		cp -p "$t/etc/init.d/rtty" "$t/rom/etc/init.d/rtty"
		run remove --yes; want 4 "late $recovery"
		[ "$(cat "$t/tmp/fygc-calls")" = 'rtty stop' ] && has "$st/state" 'phase=removing'
		check "$pm late refusal stops only rtty" $?
		run status; want 0 'late status'; line 'state stock'
		active_service gl-cloud
		if [ "$recovery" = restore ]; then run restore; want 4 'no rollback'; fi
			run remove --yes; want 0 resume; line 'verify clean'
			printf 'rtty stop\ngl-cloud stop\n' | cmp -s - "$t/tmp/fygc-calls"
			check "$pm resumed stops" $?
		run restore; want 0 "late $recovery restore"
		[ ! -d "$st" ] && [ -f "$t/etc/init.d/gl-cloud" ]; check "$pm late recovery complete" $?
	done
	newtree mesh
	cp "$t/etc/config/gl-mesh" "$TMP/mesh"
	run status; want 0 mesh; line 'mesh on'; line 'bound no'
	run remove --yes; want 0 mesh; line 'verify clean'
	run restore; want 0 mesh
	cmp -s "$TMP/mesh" "$t/etc/config/gl-mesh"; check "$pm mesh unchanged" $?
	printf "\toption bindtime '1'\n" >>"$t/etc/config/gl-cloud"
	snap "$t" >"$TMP/before"; run remove; want 5 mesh-bound; line 'check settings confirm'; snapshot_check mesh-bound
	for damage in broken linked; do
		newtree mesh "$damage"
		m=$t/etc/config/gl-mesh
		if [ "$damage" = broken ]; then printf 'malformed\n' >"$m"
		else mv "$m" "$t/outside-mesh"; ln -s ../../outside-mesh "$m"; fi
		run status; want 0 mesh; line 'mesh unknown'
		run remove --yes; want 0 mesh; line 'verify clean'
	done
	for variant in goodpas-on s2s-on; do
		newtree "$variant"
		snap "$t" >"$TMP/before"; run remove; want 5 confirmation; snapshot_check confirmation
		run remove --yes; want 0 "$variant confirmed"; run verify; want 0 verify
		run restore; want 0 restore
		for cfg in gl_s2s mptun; do
			[ "$(uci -q -c "$t/etc/config" get "$cfg.global.enable")" = 0 ]
			check "$pm $variant $cfg restored disabled" $?
		done
	done
	for variant in bound changed-etc hwswitch dependent changed-bin escape badpath dirpath norom nomarker; do
		newtree "$variant"
		set -- --yes
		case "$v" in
		bound) set --; code=5 ;;
		nomarker) code=3 ;;
		*) code=4 ;;
		esac
		snap "$t" >"$TMP/before"; run remove "$@"; want "$code" refusal; snapshot_check refusal
		case "$v" in
		bound) line "check settings confirm" ;;
		changed-etc) line "check changed refuse /etc/init.d/rtty" ;;
		hwswitch) line 'check hwswitch refuse assigned' ;;
		dependent) line 'check dependent refuse foo-extra needs gl-sdk4-cloud' ;;
		changed-bin) line 'check changed refuse /usr/sbin/rtty' ;;
		escape) [ "$(cat "$t.outside/canary")" = untouched ]; check "$pm escape canary intact" $? ;;
		badpath) [ "$(grep -c 'invalid .* line' "$err")" = 3 ]; check "$pm all bad lines" $? ;;
		nomarker)
			run restore; want 3 restore; run remove --yes --dry-run; want 4 preview; snapshot_check image
			! grep -q "^check mesh " "$out"; check "$pm no mesh preflight in image mode" $?
			run status; line 'proc skipped image-mode'; line 'switch skipped image-mode'; line 'mesh unknown'
			;;
		esac
	done
	for variant in v2ray-mptun v2ray-other stray extra lowspace; do
		newtree "$variant"
		run status; want 0 status
		case "$v" in
		v2ray-mptun) line 'pkg v2ray-core present 3/3' ;;
		v2ray-other) ! grep -Eq 'v2ray-core|/usr/bin/v2ray' "$out"; check "$pm unrelated v2ray omitted" $? ;;
		stray)
			# An invalid firmware startup link blocks removal. A live-only
			# dangling link is reported without touching the unknown file.
			snap "$t" >"$TMP/before"
			run remove --yes; want 4 'unsafe firmware link'; snapshot_check inventory
			rm "$t/rom/etc/rc.d/S89mptun"
			hash=$(sha256sum <"$t/usr/bin/mptun")
			run verify; want 1 verify; line "unrecognized /usr/bin/mptun ${hash%% *}"
			preview_review /usr/bin/mptun ;;
		extra) active_service gl-cloud; cp -Rp "$t/etc/mptun" "$TMP/extra-$pm"; run verify; line 'FOUND extra /etc/mptun/mp_token' ;;
		esac
		run remove --yes
		if [ "$v" = stray ]; then
			want 19 remove
			line "unrecognized /usr/bin/mptun ${hash%% *}"
			# This fixture has a startup link but no mptun init script.
			line 'unrecognized boot'
			[ -L "$t/etc/rc.d/S89mptun" ] && [ ! -e "$t/etc/init.d/mptun" ] &&
				! grep -q 'All targeted cloud components were removed' "$out"
			check "$pm dangling startup link is reported" $?
			run status; want 0 status; line 'unrecognized boot'
			! has "$out" 'review only'; check "$pm startup link prevents reassurance" $?
			mv "$t/etc/rc.d/S89mptun" "$t/etc/rc.d/K89mptun"
			run remove --yes; want 19 remove; line 'unrecognized shutdown'
			[ -L "$t/etc/rc.d/K89mptun" ] && ! grep -q 'All targeted cloud components were removed' "$out"
			check "$pm dangling shutdown link is reported" $?
			run status; want 0 status; line 'unrecognized shutdown'
			! has "$out" 'review only' && ! has "$out" 'unrecognized boot'
			check "$pm shutdown link prevents reassurance without implying startup" $?
			rm "$t/etc/rc.d/K89mptun"
			run remove --yes; want 19 remove
			line 'All targeted cloud components were removed. FYGC left the unrecognized files in place for review.'
			[ ! -e "$t/usr/bin/gl-cloud" ] && [ "$hash" = "$(sha256sum <"$t/usr/bin/mptun")" ]
			check "$pm removed cloud and preserved unknown program" $?
			run status; want 0 status; line 'state partial'; line "unrecognized /usr/bin/mptun ${hash%% *}"
			line 'review only'
			active_service gl-cloud
			run status; want 0 status; line 'state partial'
			! has "$out" 'review only'; check "$pm active service blocks review-only status" $?
			rm "$t/tmp/procd-gl-cloud"
			cp -p "$st/state" "$TMP/sealed"
			sed -i 's/^sha256=.*/sha256=0000000000000000000000000000000000000000000000000000000000000000/' "$st/state"
			run status; want 3 invalid-seal
			! has "$out" 'review only'; check "$pm invalid seal blocks review-only status" $?
			cp -p "$TMP/sealed" "$st/state"
			run verify; want 1 verify
			! grep -q 'All targeted cloud components were removed' "$out"
			check "$pm verification does not claim successful removal" $?
			# The verified subset retains boot protection even before manual review.
			grep -qx 'phase=removed' "$st/state" && grep -q '^sha256=' "$st/state"
			check "$pm sealed verified subset" $?
			cp -p "$t/rom/usr/bin/gl-cloud" "$t/usr/bin/gl-cloud"
			run status; want 0 status; line 'state partial'
			! has "$out" 'review only'; check "$pm returning cloud blocks review-only status" $?
			run reapply; want 19 reapply
			[ ! -e "$t/usr/bin/gl-cloud" ] && [ "$hash" = "$(sha256sum <"$t/usr/bin/mptun")" ]
			check "$pm reapply removed returning cloud and preserved unknown program" $?
			run remove --yes; want 19 remove
			inode=$(stat -c '%i' "$st/state")
			run reapply; want 19 reapply
			[ "$(stat -c '%i' "$st/state")" = "$inode" ]
			check "$pm warning alone did not rewrite sealed state" $?
			run status; want 0 status; line 'state partial'
			rm "$t/usr/bin/mptun"
			run reapply; want 0 reapply
			run verify; want 0 verify
			continue
		fi
		want 0 remove
		case "$v" in
		v2ray-mptun) [ ! -e "$t/usr/bin/mptun" ]; check "$pm conditional program removed" $? ;;
		v2ray-other) [ -f "$t/usr/bin/v2ray" ] && ! grep -Eq 'v2ray-core|/usr/bin/v2ray' "$out"; check "$pm unrelated binary preserved" $? ;;
		extra) has "$t/tmp/fygc-calls" "gl-cloud stop"; check "$pm extra active stop" $?
			for f in mpnet.json mpnet_conf mp_token; do
				[ ! -e "$t/etc/mptun/$f" ] && [ ! -e "$st/saved/etc/mptun/$f" ]
				check "$pm extra discarded $f" $?
			done ;;
		lowspace)
			snap "$t" >"$TMP/before"; export FYGC_TEST_FREE_KB=1
			run restore; want 4 restore; grep -Eq '^check space refuse need=[0-9]+ free=1$' "$out"
			check "$pm low space diagnostic" $?; snapshot_check space; unset FYGC_TEST_FREE_KB ;;
		esac
		run restore; want 0 restore
		if [ "$v" = extra ]; then
			for f in mpnet.json mpnet_conf mp_token; do
				[ ! -e "$t/etc/mptun/$f" ]; check "$pm extra stays discarded $f" $?
			done
		fi
	done
	# A supporting file can fail after preflight. Defer all links until retry.
	newtree stock module-conflict
	case "$pm" in apk) lists=lib/apk/packages ;; opkg) lists=usr/lib/opkg/info ;; esac
	module=/usr/local/lib/lua/5.3/gl/cloud.so
	for tree in "$t" "$t/rom"; do
		mkdir -p "$tree${module%/*}"
		echo synthetic >"$tree$module"
		echo "$module" >>"$tree/$lists/gl-sdk4-cloud.list"
	done
	run remove --yes; want 0 remove
	echo changed >"$t$module"
	snap "$t" >"$TMP/before"
	run restore --dry-run; want 4 preview
	snapshot_check 'module conflict preview'
	run restore; want 4 restore; snapshot_check conflict
	[ ! -L "$t/etc/rc.d/S99gl-cloud" ] && [ ! -L "$t/etc/rc.d/S99rtty" ] &&
		has "$st/state" phase=removed && has "$t$module" changed
	check "$pm no links after supporting file conflict" $?
	rm "$t$module"; run restore; want 0 retry
	[ -L "$t/etc/rc.d/S99gl-cloud" ] && [ ! -L "$t/etc/rc.d/S99rtty" ]
	check "$pm retry restores links" $?

	newtree stock corrupt; run remove --yes; want 0 remove
	printf 'F\t/../../outside\n' >>"$st/manifest"
	snap "$t" >"$TMP/before"; run restore; want 3 malformed; snapshot_check 'invalid manifest'
	# A missing list database cannot authorize a firmware restore.
	newtree stock no-lists; run remove --yes; want 0 remove
	if [ "$pm" = opkg ]; then rm -rf "$t/usr/lib/opkg"; else rm -rf "$t/lib/apk"; fi
	run restore; want 3 'restore without lists'
	newtree stock broken-tail; run remove --yes; want 0 remove
	printf 'C\t/etc/config/unfinished' >>"$st/manifest"
	snap "$t" >"$TMP/before"; run restore; want 3 'incomplete record'; snapshot_check 'incomplete record'
	newtree stock saved-link; run remove --yes; want 0 remove
	ln -s "$t/etc/config/gl_ddns" "$st/saved/unexpected"
	snap "$t" >"$TMP/before"; run restore; want 3 'linked backup'; snapshot_check 'linked backup'
	newtree stock bad-boot; rm "$t/etc/rc.d/S99rtty"; ln -s ../../outside "$t/etc/rc.d/S99rtty"
	snap "$t" >"$TMP/before"; run remove --yes; want 3 'unsafe boot target'; snapshot_check 'unsafe boot target'
	newtree stock missing-image; run remove --yes; want 0 remove
	rm "$t/rom/usr/sbin/rtty"
	run restore; want 4 'missing image'
	[ -f "$st/manifest" ]; check "$pm missing image retains journal" $?
	newtree stock failures
	mkdir -p "$TMP/fault-$pm"
	saved_path=$PATH
	printf '#!/bin/sh\ncase "$*" in *"set "*) exit 0;; esac\nexec "%s" "$@"\n' "$HERE/stubs/uci" >"$TMP/fault-$pm/uci"
	chmod +x "$TMP/fault-$pm/uci"; PATH=$TMP/fault-$pm:$saved_path
	run remove --yes; want 3 'switch readback'; PATH=$saved_path
	[ -f "$t/etc/config/gl-cloud" ] && [ ! -e "$st/saved/etc/config/gl-cloud" ]; check "$pm failed switch leaves source" $?
	run remove --yes; want 0 'resume remove'
	# Matching bytes use the current image mode even if the live mode differed.
	newtree stock mode-etc
	chmod 711 "$t/etc/init.d/rtty" "$t/usr/bin/gl-cloud"
	run remove --yes; want 0 mode; run restore; want 0 restore
	for f in etc/init.d/rtty usr/bin/gl-cloud; do
		[ "$(stat -c %a "$t/$f")" = "$(stat -c %a "$t/rom/$f")" ]
		check "$pm firmware mode $f" $?
	done
	newtree stock cut-state; run remove --yes; want 0 remove
	CUT_BEFORE=state; run restore; want 143 'state write interrupted'; unset CUT_BEFORE
	set -- "$st"/state.tmp.*
	[ "$#" = 1 ] && [ -s "$1" ]; check "$pm interrupted state temporary observed" $?
	run restore; want 0 'restart state write'
	newtree stock unreadable-control
	printf 'malformed fixture package\n' >"$t/etc/config/gl_s2s"
	snap "$t" >"$TMP/before"; run remove --yes; want 3 'unreadable control'; snapshot_check 'unreadable control'
	[ ! -e "$t/tmp/fygc-calls" ]; check "$pm no stop after unreadable UCI" $?
	newtree stock failed-get; config=$t/etc/config/mptun
	sed -i "s/enable '0'/enable '1'/" "$config"
	"$HERE/stubs/uci" -q -c "$t/etc/config" show mptun &&
		[ "$("$HERE/stubs/uci" -q -c "$t/etc/config" get mptun.global.enable)" = 1 ]
	check "$pm enabled option and readable package before injected fault" $?
	cat >"$TMP/fault-$pm/uci" <<'GET'
#!/bin/sh
if [ "$4/$5" = get/mptun.global.enable ] && [ ! -e "$GET_OBSERVED" ]; then
	: >"$GET_OBSERVED"; exit 1
fi
exec "$REAL_UCI" "$@"
GET
	chmod +x "$TMP/fault-$pm/uci"
	export REAL_UCI="$HERE/stubs/uci" GET_OBSERVED="$TMP/get-failed-$pm"
	PATH=$TMP/fault-$pm:$saved_path; snap "$t" >"$TMP/before"; run remove --yes; PATH=$saved_path
	want 3 'one-time failed control lookup'; snapshot_check 'failed individual lookup'
	[ -e "$GET_OBSERVED" ] && [ ! -e "$t/tmp/fygc-calls" ]; check "$pm failed get stopped preflight" $?
	unset REAL_UCI GET_OBSERVED

	for section in named anonymous absent-package; do
		newtree stock "selector-$section"
		run remove --dry-run --yes; want 0 'stock switch preview'; stock_preview=$out
		config=$t/etc/config/switch-button
		case "$section" in
		named) printf "config main 'Control_09'\n" >"$config" ;;
		anonymous) printf 'config main\n' >"$config" ;;
		absent-package) rm "$config" ;;
		esac
		snap "$t" >"$TMP/before"
		run status; want 0 "$section switch status"; line 'hwswitch other'
		run remove --dry-run --yes; want 0 "$section switch preview"
		cmp -s "$stock_preview" "$out"; check "$pm $section unchanged switch preview" $?
		snapshot_check "$section switch preview"
		run remove --yes; want 0 "$section switch remove"; line 'verify clean'
	done

	# Inject failures only for the selector. For an assigned switch, delegate show to the fixture
	# reader so the regression checks its full section output, including the assignment.
	cat >"$TMP/fault-$pm/uci" <<'SWITCH'
#!/bin/sh
case "$4/$5" in
'get/switch-button.@main[0].func') exit 1 ;;
'show/switch-button.@main[0]')
	case "$SHOW_FAULT" in
	failed-show) printf 'switch-button.controls=main\n'; exit 1 ;;
	bad-name) printf 'switch-button.bad-name=main\n'; exit 0 ;;
	wrong-type) printf 'switch-button.controls=other\n'; exit 0 ;;
	wrong-package) printf 'another.controls=main\n'; exit 0 ;;
	wrong-index) printf 'switch-button.@main[1]=main\n'; exit 0 ;;
	extra-line) printf 'switch-button.controls=main\n\n'; exit 0 ;;
	duplicate) printf 'switch-button.controls=main\nswitch-button.controls=main\n'; exit 0 ;;
	nul) printf 'switch-button.controls=main\000hidden\n'; exit 0 ;;
	esac ;;
esac
exec "$REAL_UCI" "$@"
SWITCH
	chmod +x "$TMP/fault-$pm/uci"
	export REAL_UCI="$HERE/stubs/uci"
	for cause in assigned missing-section unrelated-option malformed failed-show bad-name wrong-type \
			wrong-package wrong-index extra-line duplicate nul; do
		newtree stock "selector-$cause"
		config=$t/etc/config/switch-button
		case "$cause" in
		assigned) printf "config main 'controls'\n\toption func 'GoodPAS'\n" >"$config"
			run status; want 0 'assigned control'; line 'hwswitch goodpas'
			printf "switch-button.controls=main\nswitch-button.controls.func='GoodPAS'\n" >"$TMP/expected-show"
			"$REAL_UCI" -q -c "$t/etc/config" show 'switch-button.@main[0]' >"$TMP/actual-show" &&
				cmp -s "$TMP/expected-show" "$TMP/actual-show"
			check "$pm assigned section shows the selector before injected get failure" $? ;;
		missing-section) printf "config other 'controls'\n" >"$config" ;;
		unrelated-option) printf "config main 'controls'\n\toption another '%s'\n" "$CANARY_A" >"$config" ;;
		malformed) printf 'config main\ninvalid\n' >"$config" ;;
		*) printf 'config main\n' >"$config" ;;
		esac
		export SHOW_FAULT="$cause"; PATH=$TMP/fault-$pm:$saved_path
		snap "$t" >"$TMP/before"
		run status; want 0 "$cause switch status"; line 'hwswitch unknown'
		run remove --dry-run --yes; want 4 "$cause switch preview"
		run remove --yes; want 4 "$cause switch remove"; snapshot_check "$cause switch refusal"
		[ ! -e "$t/tmp/fygc-calls" ]; check "$pm $cause switch error before first stop" $?
		PATH=$saved_path
	done
	unset REAL_UCI SHOW_FAULT
	newtree stock writer-lock
	active_service gl-cloud
	# Keep the first writer paused in its synthetic stop, after publishing phase removing.
	cat >>"$t/etc/init.d/gl-cloud" <<'PAUSE'
printf 'ready\n' >"${0%/etc/init.d/*}/tmp/writer-ready"
ticks=0
while [ ! -e "${0%/etc/init.d/*}/tmp/writer-release" ] && [ "$ticks" -lt 15 ]; do
	sleep 1; ticks=$((ticks+1))
done
PAUSE
	cp -p "$t/etc/init.d/gl-cloud" "$t/rom/etc/init.d/gl-cloud"
	# SH_CMD is the argument vector supplied by the caller.
	# shellcheck disable=SC2086
	FYGC_ROOT="$t" $SH_CMD "$ENGINE" remove --yes >"$TMP/res/lock-$pm.out" 2>"$TMP/res/lock-$pm.err" &
	writer=$!; n=0
	while [ ! -s "$t/tmp/writer-ready" ] && [ "$n" -lt 10 ]; do sleep 1; n=$((n+1)); done
	[ -s "$t/tmp/writer-ready" ] || { wait "$writer"; bad "$pm writer never reached pause"; continue; }
	snap "$t" >"$TMP/before"; run restore; want 4 busy; line 'check busy refuse writer-lock'; snapshot_check busy
	: >"$t/tmp/writer-release"; wait "$writer"; check "$pm original writer completed" $?
	run restore; want 0 'released lock'

done
# All signalled processes below are children started in this test, or their recorded sleep child.
# Capture both sleep children while their parent shells are still alive for cleanup on every exit.
pids=
cleanup() {
	for child in $pids; do kill "$child" 2>/dev/null || :; done
	for child in $pids; do wait "$child" 2>/dev/null || :; done
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$TMP/bin"
ln -s "$(command -v sh)" "$TMP/bin/eco"
ln -s "$(command -v sh)" "$TMP/bin/notlisted"
for pm in $PMS; do
	# Never let an unrecognized init script exempt a recognized daemon.
	# Only synthetic sleep processes under this fixture root are used here.
	newtree v2ray-mptun mixed
	case "$pm" in apk) lists=lib/apk/packages ;; opkg) lists=usr/lib/opkg/info ;; esac
	sed -i '\|^/etc/init.d/mptun$|d' "$t/$lists/v2ray-core.list"
	snap "$t" >"$TMP/before"; run remove --yes; want 4 'ownership mismatch'; snapshot_check ownership
	cp "$t/$lists/v2ray-core.list" "$t/rom/$lists/"
	rm "$t/rom/etc/rc.d/S89mptun"
	cp -p "$(command -v sleep)" "$t/usr/bin/mptun"
	cp -p "$t/usr/bin/mptun" "$t/rom/usr/bin/mptun"
	"$t/usr/bin/mptun" 30 & pids=$!
	snap "$t" >"$TMP/before"
	run verify; want 1 verify; line "FOUND proc /usr/bin/mptun pid=$pids"
	run remove --yes; want 4 remove; line 'check runtime refuse mptun'
	snapshot_check 'active mptun, unlisted init'
	kill -0 "$pids"; check "$pm active daemon untouched on refusal" $?
	cleanup; pids=
	mkdir -p "$t/sys/class/net/mptun0"
	run remove --yes; want 4 remove; line 'check runtime refuse mptun'
	rmdir "$t/sys/class/net/mptun0"
	active_service mptun
	run remove --yes; want 4 remove; line 'check runtime refuse mptun'
	rm "$t/tmp/procd-mptun"
	preview_review /etc/init.d/mptun
	line 'WOULD bootlink S89mptun kept'
	run remove --yes; want 19 remove
	[ -f "$t/etc/init.d/mptun" ] && [ ! -e "$t/usr/bin/mptun" ] && [ ! -e "$t/tmp/fygc-calls" ]
	check "$pm idle listed binary removed without executing unlisted script" $?
	line 'unrecognized boot'
	! grep -q 'All targeted cloud components were removed' "$out"; check "$pm no reassurance for enabled unknown startup" $?
	run status; want 0 status; line 'state partial'; line 'unrecognized boot'
	! has "$out" 'review only' && ! has "$out" 'unrecognized running'
	check "$pm enabled startup is not an idle file or a running process" $?
	mv "$t/etc/rc.d/S89mptun" "$t/etc/rc.d/K89mptun"
	run status; want 0 status; line 'state partial'; line 'unrecognized shutdown'
	! has "$out" 'review only' && ! has "$out" 'unrecognized boot'; check "$pm shutdown link alone does not imply startup" $?
	run remove --yes; want 19 remove; line 'unrecognized shutdown'
	line 'state partial (unrecognized files kept for review)'
	! has "$out" 'state removed' && has "$st/state" phase=removed
	check "$pm protected journal without false CLI success" $?
	[ -L "$t/etc/rc.d/K89mptun" ] && ! grep -q 'All targeted cloud components were removed' "$out"
	check "$pm shutdown hook retained without reassurance" $?
	ln -sfn ../init.d/gl-cloud "$t/etc/rc.d/S89mptun"
	run status; want 0 status; line 'state partial'
	! has "$out" 'review only' && ! has "$out" 'unrecognized boot'
	check "$pm redirected boot link blocks review-only status without claiming a known target" $?

	# Conversely, an unlisted program must survive, even if the init is listed.
	newtree stock unlisted-running
	sed -i '\|^/usr/bin/mptun$|d' "$t/$lists/mptun-core.list"
	snap "$t" >"$TMP/before"; run remove --yes; want 4 'ownership mismatch'; snapshot_check ownership
	cp "$t/$lists/mptun-core.list" "$t/rom/$lists/"
	cp -p "$(command -v sleep)" "$t/usr/bin/mptun"
	"$t/usr/bin/mptun" 30 & pids=$!
	run status; line "proc /usr/bin/mptun pid=$pids"; line 'unrecognized boot'
	run remove --yes; want 19 remove
	kill -0 "$pids" && [ -f "$t/usr/bin/mptun" ] && [ ! -e "$t/etc/init.d/mptun" ] &&
		[ ! -e "$t/tmp/fygc-calls" ] && [ ! -e "$t/usr/bin/gl-cloud" ]
	check "$pm unknown running binary untouched and listed components removed" $?
	line 'unrecognized running'
	! grep -q 'All targeted cloud components were removed' "$out"; check "$pm no reassurance for active unknown binary" $?
	run status; want 0 status; line 'state partial'; line 'unrecognized running'
	! has "$out" 'review only' && ! has "$out" 'unrecognized boot'
	check "$pm unknown process without startup blocks review-only status" $?
	cleanup; pids=
	run status; want 0 status; line 'review only'
	! has "$out" 'unrecognized running'; check "$pm stopped unknown process clears activity" $?

	newtree stock unlisted-both
	rm "$t/rom/etc/rc.d/S89mptun"
	sed -i '\|^/usr/bin/mptun$|d; \|^/etc/init.d/mptun$|d' "$t/$lists/mptun-core.list"
	snap "$t" >"$TMP/before"; run remove --yes; want 4 'ownership mismatch'; snapshot_check ownership
	cp "$t/$lists/mptun-core.list" "$t/rom/$lists/"
	cp -p "$(command -v sleep)" "$t/usr/bin/mptun"
	"$t/usr/bin/mptun" 30 & pids=$!
	run remove --yes; want 19 remove
	run status; want 0 status; line 'state partial'; line 'unrecognized boot'; line 'unrecognized running'
	! has "$out" 'review only' && kill -0 "$pids" && [ -L "$t/etc/rc.d/S89mptun" ] && [ ! -e "$t/usr/bin/gl-cloud" ]
	check "$pm both unknown startup and running process preserved and reported" $?
	cleanup; pids=

	newtree stock processes
	cat >"$t/usr/bin/gl-cloud" <<'SCRIPT'
#!/bin/sh
sleep 30 &
child=$!
printf '%s\n' "$child" >"${0%/usr/bin/gl-cloud}/tmp/child-$$"
wait "$child"
:
SCRIPT
	cp -p "$t/usr/bin/gl-cloud" "$t/rom/usr/bin/gl-cloud"
	cp -p "$(command -v sleep)" "$t/usr/sbin/rtty"; cp -p "$t/usr/sbin/rtty" "$t/rom/usr/sbin/rtty"
	"$TMP/bin/eco" "$t/usr/bin/gl-cloud" & eco=$!; pids="$eco"
	"$TMP/bin/notlisted" "$t/usr/bin/gl-cloud" & near=$!; pids="$pids $near"
	"$t/usr/sbin/rtty" 30 & exe=$!; pids="$pids $exe"
	for parent in "$eco" "$near"; do
		n=0
		while [ ! -s "$t/tmp/child-$parent" ] && [ "$n" -lt 5 ]; do sleep 1; n=$((n+1)); done
		[ -s "$t/tmp/child-$parent" ] || exit 1
		pids="$pids $(cat "$t/tmp/child-$parent")"
	done
	run status; want 0 status; line "proc /usr/bin/gl-cloud pid=$eco"; line "proc /usr/sbin/rtty pid=$exe"
	[ "$(grep -c '^proc ' "$out")" = 2 ]; check "$pm exactly two process lines" $?
	run remove --yes; want 0 remove
	printf 'rtty stop\ngl-cloud stop\n' | cmp -s - "$t/tmp/fygc-calls"; check "$pm exact processes trigger stops" $?
	awk -v ep="$eco" -v rp="$exe" '
		$1=="proc" {if(NF!=4 || $4 !~ /^(term|kill)$/) exit 1
			if($2=="/usr/bin/gl-cloud" && $3=="pid="ep) a++
			if($2=="/usr/sbin/rtty" && $3=="pid="rp) b++}
		END{if(a!=1 || b!=1) exit 1}' "$out"
	check "$pm process records exact fields" $?
	[ ! -d "/proc/$eco" ] && [ ! -d "/proc/$exe" ] && kill -0 "$near"; check "$pm only matched children stopped" $?
	cleanup; pids=

	# An unrelated updater must survive even if it starts during a cloud service stop.
	for form in direct late-shell; do
		newtree stock "ddns-$form"
		active_service gl_ddns
		worker=$t/usr/lib/gl_ddns/dynamic_dns_updater.sh
		mkdir -p "${worker%/*}"
		if [ "$form" = direct ]; then
			cp -p "$(command -v sleep)" "$worker"
			"$worker" 30 & pids=$!
			run status; want 0 'core status'
			! has "$out" 'proc gl_ddns'; check "$pm updater outside core" $?
		else
			active_service rtty
			mkfifo "$t/tmp/hold"
			cat >"$worker" <<'WORKER'
: >"$1/tmp/ready"
read -r unused <"$1/tmp/hold"
WORKER
			cat >>"$t/etc/init.d/rtty" <<'STOP'
: >"$FYGC_ROOT/tmp/start"
n=0
while [ ! -f "$FYGC_ROOT/tmp/ready" ] && [ "$n" -lt 10 ]; do n=$((n+1)); sleep 1; done
test -f "$FYGC_ROOT/tmp/ready"
STOP
			cp -p "$t/etc/init.d/rtty" "$t/rom/etc/init.d/rtty"
			(
				while [ ! -f "$t/tmp/start" ]; do sleep 1; done
				exec sh "$worker" "$t"
			) & pids=$!
		fi
		run remove --yes; want 0 "$form core removal"
		line 'verify clean'
		[ -f "$worker" ] && kill -0 "$pids" && [ -f "$t/tmp/procd-gl_ddns" ]
		check "$pm $form DDNS worker and service retained" $?
		run restore; want 0 "$form updater restore"
		kill -0 "$pids" && [ -f "$t/tmp/procd-gl_ddns" ]
		check "$pm $form DDNS worker and service retained after restore" $?
		cleanup; pids=
	done
done
for needle in "$CANARY_A" "$CANARY_B" 'EXTRA-CANARY-8149'; do
	if grep -Fl -- "$needle" "$TMP"/res/*.out "$TMP"/res/*.err >/dev/null; then bad 'canary in command output'; else ok; fi
	hits=$(find "$TMP" -type f \( -name state -o -name manifest \) -exec grep -lF -- "$needle" {} +)
	[ -z "$hits" ]; check 'state and manifest omit canary' $?
done
for near in S95gl_s2s_old S9rtty S100rtty S99gl-cloud.bak S12openvpn_init_tap_s2s; do
	! grep -F -- "$near" "$TMP"/res/*.out "$TMP"/res/*.err >/dev/null; check "near miss omitted $near" $?
done
printf 'passed: %s failed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
case "$TMP" in "$HERE"/tmp/suite.*) rm -rf "$TMP" ;; *) exit 1 ;; esac
