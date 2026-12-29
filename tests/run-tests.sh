#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# run-tests.sh: test suite for the gl-fygc-helper engine (status and verify).
#
# usage: tests/run-tests.sh [shell words...]
# The words name the shell that runs the engine (default: sh). Examples:
#   tests/run-tests.sh dash
#   tests/run-tests.sh busybox sh
# Trees are built under tests/tmp/. Exit 0 when every check passes, 1 otherwise.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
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
		# Interrupt only this engine process at the selected commit or rename boundary.
		# SH_CMD names shell words. The tested interpreter expands the wrapper.
		# shellcheck disable=SC2086,SC2016
		FYGC_ROOT="$t" CUT_BEFORE="$CUT_BEFORE" ENGINE_PATH="$ENGINE" $SH_CMD -c '
			uci() {
				command uci "$@" || return 1
				case "$CUT_BEFORE/$4/$5" in
				switch-*/commit/gl-cloud)
					config=$3/gl-cloud
					cp "$config" "$config.new" && chmod 600 "$config.new" &&
						command mv "$config.new" "$config" || return 1
					if [ "$CUT_BEFORE" = switch-fail ]; then return 1; fi
					kill -TERM "$$" ;;
				esac
			}
			mv() {
				case "$CUT_BEFORE/${1##*/}/$2" in
				restore-start/state.tmp.*/"$FYGC_ROOT/etc/gl-fygc-helper/state")
					command mv "$@" || return 1
					kill -TERM "$$" ;;
				state/state.tmp.*/"$FYGC_ROOT/etc/gl-fygc-helper/state"|copy/copy.tmp.*/"$FYGC_ROOT/etc/gl-fygc-helper/saved/etc/config/rtty"|promote/promote.tmp.*/"$FYGC_ROOT/etc/gl-fygc-helper/manifest")
					kill -TERM "$$" ;;
				intent-*/saving.tmp.*/"$FYGC_ROOT/etc/gl-fygc-helper/saving")
					case "$CUT_BEFORE" in
					intent-empty) : >"$1" ;;
					intent-short) printf "%s\t/etc/conf" "$$" >"$1" ;;
					esac
					kill -TERM "$$" ;;
				pending-*/pending.tmp.*/"$FYGC_ROOT/etc/gl-fygc-helper/pending")
					case "$CUT_BEFORE" in
					pending-empty) : >"$1" ;;
					pending-short) printf "/usr/sha" >"$1" ;;
					esac
					kill -TERM "$$" ;;
				esac
				command mv "$@"
			}
			. "$ENGINE_PATH"
		' "$ENGINE" "$@" >"$out" 2>"$err"
		result=$?
	elif [ -n "${FAULT_DIR:-}" ]; then
		# Desktop ash resolves several applets internally. Shell functions inject the same
		# deterministic failure under both interpreters, leaving normal invocations unchanged.
		# SH_CMD is a word list. Expand the fault functions inside the tested interpreter.
		# shellcheck disable=SC2086,SC2016
		FYGC_ROOT="$t" ENGINE_PATH="$ENGINE" FAULT_DIR="$FAULT_DIR" $SH_CMD -c '
			cmp() { "$FAULT_DIR/cmp" "$@"; }
			grep() { "$FAULT_DIR/grep" "$@"; }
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
	for file in gl-cloud rtty; do
		sed "s/^\([[:space:]]*option \(enable\|ssh_en\|web_en\) \)'1'$/\1'0'/" \
			"$t/etc/config/$file" >"$expect/etc/config/$file"
	done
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
	FYGC_CORE_ONLY=1 run remove; want 11 'dashboard transient before writes'
	snapshot_check 'dashboard transient before writes'
	line 'check runtime unavailable gl-alarm'
	[ ! -e "$t/tmp/fygc-calls" ] && [ ! -e "$st/state" ]
	check "$pm dashboard transient no stops or journal" $?
	run remove; want 4 'CLI preserves transient exit'
	echo invalid >"$t/tmp/procd-rtty"
	FYGC_CORE_ONLY=1 run remove; want 4 'hard refusal wins over transient'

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
		if [ "$recovery" = resume ]; then
			run remove --yes; want 0 resume; line 'verify clean'
			printf 'rtty stop\ngl-cloud stop\n' | cmp -s - "$t/tmp/fygc-calls"
			check "$pm resumed stops" $?
		fi
		run restore; want 0 "late $recovery restore"
		[ ! -d "$st" ] && [ -f "$t/etc/init.d/gl-cloud" ]; check "$pm late recovery complete" $?
	done
	newtree mesh
	cp "$t/etc/config/gl-mesh" "$TMP/mesh"
	run status; want 0 mesh; line 'mesh on'; line 'bound no'
	run remove; want 0 mesh; line 'verify clean'
	run restore; want 0 mesh
	cmp -s "$TMP/mesh" "$t/etc/config/gl-mesh"; check "$pm mesh unchanged" $?
	printf "\toption bindtime '1'\n" >>"$t/etc/config/gl-cloud"
	snap "$t" >"$TMP/before"; run remove; want 5 mesh-bound; line 'check bound confirm'; snapshot_check mesh-bound
	for damage in broken linked; do
		newtree mesh "$damage"
		m=$t/etc/config/gl-mesh
		if [ "$damage" = broken ]; then printf 'malformed\n' >"$m"
		else mv "$m" "$t/outside-mesh"; ln -s ../../outside-mesh "$m"; fi
		run status; want 0 mesh; line 'mesh unknown'
		run remove; want 0 mesh; line 'verify clean'
	done
	for variant in bound goodpas-on s2s-on hwswitch dependent changed-bin escape badpath dirpath norom nomarker; do
		newtree "$variant"
		set -- --yes
		case "$v" in
		bound) set --; code=5 ;;
		goodpas-on|s2s-on|hwswitch|dependent|changed-bin) code=4 ;;
		*) code=3 ;;
		esac
		snap "$t" >"$TMP/before"; run remove "$@"; want "$code" refusal; snapshot_check refusal
		case "$v" in
		bound) line "check $v confirm" ;;
		goodpas-on|s2s-on) line "check ${v%-on} refuse enabled" ;;
		hwswitch) line 'check hwswitch refuse assigned' ;;
		dependent) line 'check dependent refuse foo-extra needs gl-sdk4-cloud' ;;
		changed-bin) line 'check changed refuse /usr/sbin/rtty' ;;
		escape) [ "$(cat "$t.outside/canary")" = untouched ]; check "$pm escape canary intact" $? ;;
		badpath) [ "$(grep -c 'invalid .* line' "$err")" = 3 ]; check "$pm all bad lines" $? ;;
		nomarker)
			run restore; want 3 restore; run remove --yes --dry-run; want 0 preview; snapshot_check image
			! grep -q "^check mesh " "$out"; check "$pm no mesh preflight in image mode" $?
			run status; line 'proc skipped image-mode'; line 'switch skipped image-mode'; line 'mesh unknown'
			;;
		esac
	done
	for variant in v2ray-mptun v2ray-other stray changed-etc extra lowspace half-removed half-restored upgraded; do
		newtree "$variant"
		run status; want 0 status
		case "$v" in
		half-removed) half=$(wc -l <"$st/manifest") ;;
		v2ray-mptun) line 'pkg v2ray-core present 3/3' ;;
		v2ray-other) ! grep -Eq 'v2ray-core|/usr/bin/v2ray' "$out"; check "$pm unrelated v2ray omitted" $? ;;
		stray)
			hash=$(sha256sum <"$t/usr/bin/mptun")
			run verify; want 1 verify; line "unrecognized /usr/bin/mptun ${hash%% *}"
			preview_review /usr/bin/mptun ;;
		changed-etc) cp -p "$t/etc/init.d/rtty" "$TMP/orig-init"; cp -p "$t/etc/uci-defaults/50_rtty" "$TMP/orig-first" ;;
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
			run status; want 0 status; line 'state partial'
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
		changed-etc)
			[ "$(stat -c '%a' "$st/saved/etc/init.d/rtty")" = 600 ] &&
				[ "$(stat -c '%a' "$st/saved/etc/uci-defaults/50_rtty")" = 600 ]; check "$pm changed scripts backed up" $? ;;
		extra) has "$t/tmp/fygc-calls" "gl-cloud stop"; check "$pm extra active stop" $?
			for f in mpnet.json mpnet_conf mp_token; do
			[ ! -e "$t/etc/mptun/$f" ] && [ "$(stat -c '%a' "$st/saved/etc/mptun/$f")" = 600 ] &&
				cmp -s "$TMP/extra-$pm/$f" "$st/saved/etc/mptun/$f"; check "$pm extra protected $f" $?
			done ;;
		lowspace)
			snap "$t" >"$TMP/before"; export FYGC_TEST_FREE_KB=1
			run restore; want 4 restore; grep -Eq '^check space refuse need=[0-9]+ free=1$' "$out"
			check "$pm low space diagnostic" $?; snapshot_check space; unset FYGC_TEST_FREE_KB ;;
		half-removed)
			[ "$half" -eq "$(($(wc -l <"$st/manifest")/2))" ]; check "$pm exactly half journaled" $? ;;
		half-restored)
			CUT_BEFORE=restore-start; run restore; want 143 'interrupted just after restore publication'; unset CUT_BEFORE
			half=$(awk -F '\t' '$1 ~ /^[CFUX]$/ {n++} END{print int(n/2)}' "$st/manifest")
			awk -F '\t' -v half="$half" '$1 ~ /^[FU]$/ && $2!="/usr/sbin/rtty" && ++n<=half {print $2}' "$st/manifest" |
				while IFS= read -r path; do cp -p "$t/rom$path" "$t$path"; done
			back=0
			while read -r kind path _; do
				case "$kind" in C|F|U|X) if [ -e "$t$path" ]; then back=$((back+1)); fi ;; esac
			done <"$st/manifest"
			[ "$back" -eq "$half" ]; check "$pm exactly half of files restored" $?
			printf '/usr/sbin/rtty\n' >"$st/pending"
			rm -f "$t/usr/sbin/rtty"; printf 'partial copy\n' >"$t/usr/sbin/rtty.fygc-tmp" ;;
		upgraded)
			cp -p "$st/saved/etc/config/gl-cloud" "$TMP/saved-first"
			# A regenerated factory config lacks the original binding.
			sed -i '/bindtime\|token/d' "$t/rom/etc/config/gl-cloud"
			awk -F '\t' '$1 ~ /^[FCU]$/ {print $2}' "$st/manifest" |
				while IFS= read -r path; do cp -p "$t/rom$path" "$t$path"; done
			ln -s /etc/init.d/rtty "$t/etc/rc.d/S99rtty"
			run remove --yes; want 0 again
			[ "$(grep -c "$(printf '^B\tS99rtty\t')" "$st/manifest")" = 1 ] &&
				grep -qxF "$(printf 'B\tS99rtty\t../init.d/rtty')" "$st/manifest"
			check "$pm retained first boot target spelling" $?
			cmp -s "$TMP/saved-first" "$st/saved/etc/config/gl-cloud" &&
				grep -qF "$CANARY_A" "$st/saved/etc/config/gl-cloud" &&
				! grep -q '^D' "$st/manifest"; check "$pm first saved config retained" $? ;;
		esac
		if [ "$v" = changed-etc ]; then
			run restore --dry-run; want 0 preview; line 'WOULD bootlink S99rtty restored'
		fi
		run restore; want 0 restore; line 'restore done'
		case "$v" in
		changed-etc)
			cmp -s "$TMP/orig-init" "$t/etc/init.d/rtty" && [ "$(stat -c '%a' "$t/etc/init.d/rtty")" = 751 ] &&
				cmp -s "$TMP/orig-first" "$t/etc/uci-defaults/50_rtty" && [ "$(stat -c '%a' "$t/etc/uci-defaults/50_rtty")" = 750 ]
			check "$pm changed script contents and original modes" $? ;;
		extra) diff -r "$TMP/extra-$pm" "$t/etc/mptun" >/dev/null; check "$pm all extras restored" $? ;;
		half-removed|half-restored) run status; line 'state stock'; line 'firstboot 2/2' ;;
		esac
	done
	# An interrupted journal cannot authenticate an edited startup script.
	newtree changed-etc unsealed-init; run remove --yes; want 0 remove
	sed -i '/^sha256=/d; /^format=/d; s/^phase=removed/phase=removing/' "$st/state"
	printf '# changed again\n' >>"$st/saved/etc/init.d/rtty"
	snap "$t" >"$TMP/before"
	run restore --dry-run; want 1 preview; line 'WOULD bootlink S99rtty skipped unverified'
	run restore; want 1 restore; line 'bootlink S99rtty skipped unverified'
	run remove --yes; want 4 retry; line 'check unsealed refuse /etc/init.d/rtty'
	snapshot_check 'unsealed startup script refused before writes'
	cat "$t/rom/etc/init.d/rtty" >"$st/saved/etc/init.d/rtty"
	run remove --yes; want 4 'unsealed mode differs'
	sed -i '/rtty$/s/^0751/0755/' "$st/modes"
	run remove --yes; want 0 'firmware init and mode accepted'
	grep -q '^sha256=' "$st/state"; check "$pm verified retry sealed" $?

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
	run restore --dry-run; want 1 preview; line 'WOULD bootlink S99gl-cloud deferred'
	snapshot_check 'module conflict preview'
	run restore; want 1 restore; line 'bootlink S99gl-cloud deferred'
	[ ! -L "$t/etc/rc.d/S99gl-cloud" ] && [ ! -L "$t/etc/rc.d/S99rtty" ] &&
		has "$st/state" phase=restoring && has "$t$module" changed
	check "$pm no links after supporting file conflict" $?
	rm "$t$module"; run restore; want 0 retry
	[ -L "$t/etc/rc.d/S99gl-cloud" ] && [ -L "$t/etc/rc.d/S99rtty" ]
	check "$pm retry restores links" $?

	# Keep a second tree's private state throughout corruption/recovery exercises.
	newtree stock guard; run remove --yes; want 0 remove; guard=$st; snap "$guard" >"$TMP/guard"
	newtree extra conflicts; run remove --yes; want 0 remove
	printf 'different generated data\n' >"$t/etc/mptun/mp_token"
	run remove --yes; want 0 reremove
	grep -qxF "$(printf 'D\t/etc/mptun/mp_token\t/etc/mptun/mp_token.fygc-1')" "$st/manifest" &&
		[ "$(stat -c '%a' "$st/saved/etc/mptun/mp_token.fygc-1")" = 600 ]; check "$pm recorded duplicate" $?
	run restore; want 1 ambiguous
	grep -qF 'EXTRA-CANARY-8149' "$t/etc/mptun/mp_token" && [ -f "$st/saved/etc/mptun/mp_token.fygc-1" ]
	check "$pm both unique copies survive restore" $?
	newtree stock conflict; run remove --yes; want 0 remove
	printf 'owner version\n' >"$t/etc/config/gl-cloud"
	run restore; want 1 conflict
	[ "$(cat "$t/etc/config/gl-cloud")" = 'owner version' ] && grep -qF "$CANARY_A" "$st/saved/etc/config/gl-cloud"
	check "$pm destination conflict preserves owner and backup" $?
	rm "$t/etc/config/gl-cloud"; run restore; want 0 retry
	snap "$guard" >"$TMP/current"; cmp -s "$TMP/guard" "$TMP/current"; check "$pm other state directory intact" $?
	newtree stock corrupt; run remove --yes; want 0 remove
	printf 'F\t/../../outside\n' >>"$st/manifest"
	snap "$t" >"$TMP/before"; run restore; want 3 malformed; snapshot_check 'invalid manifest'
	# A missing list database must have no bearing on a recorded recovery.
	newtree stock no-lists; run remove --yes; want 0 remove
	if [ "$pm" = opkg ]; then rm -rf "$t/usr/lib/opkg"; else rm -rf "$t/lib/apk"; fi
	run restore; want 0 'restore without lists'
	newtree stock broken-tail; run remove --yes; want 0 remove
	printf 'C\t/etc/config/unfinished' >>"$st/manifest"
	snap "$t" >"$TMP/before"; run restore; want 3 'incomplete record'; snapshot_check 'incomplete record'
	newtree stock saved-link; run remove --yes; want 0 remove
	mv "$st/saved/etc/config/rtty" "$TMP/private-$pm"
	ln -s "$TMP/private-$pm" "$st/saved/etc/config/rtty"
	snap "$t" >"$TMP/before"; run restore; want 3 'linked backup'; snapshot_check 'linked backup'
	newtree stock bad-boot; rm "$t/etc/rc.d/S99rtty"; ln -s ../../outside "$t/etc/rc.d/S99rtty"
	snap "$t" >"$TMP/before"; run remove --yes; want 3 'unsafe boot target'; snapshot_check 'unsafe boot target'
	newtree stock missing-image; run remove --yes; want 0 remove
	rm "$t/rom/usr/sbin/rtty"
	run restore; want 1 'missing image'; line 'bootlink S99rtty skipped unverified'
	[ -f "$st/manifest" ]; check "$pm missing image retains journal" $?
	newtree stock failures
	mkdir -p "$TMP/fault-$pm"
	saved_path=$PATH
	printf '#!/bin/sh\ncase "$*" in *"set "*) exit 0;; esac\nexec "%s" "$@"\n' "$HERE/stubs/uci" >"$TMP/fault-$pm/uci"
	chmod +x "$TMP/fault-$pm/uci"; PATH=$TMP/fault-$pm:$saved_path
	run remove --yes; want 3 'switch readback'; PATH=$saved_path
	[ -f "$t/etc/config/gl-cloud" ] && [ ! -e "$st/saved/etc/config/gl-cloud" ]; check "$pm failed switch leaves source" $?
	run remove --yes; want 0 'resume remove'
	printf '#!/bin/sh\ncase "$*" in *rtty.fygc-tmp*) exit 2;; esac\nexec "%s" "$@"\n' 		"$(command -v cmp)" >"$TMP/fault-$pm/cmp"
	chmod +x "$TMP/fault-$pm/cmp"; ln -s "$(command -v grep)" "$TMP/fault-$pm/grep"
	FAULT_DIR=$TMP/fault-$pm; run restore; want 1 'failed copy compare'; unset FAULT_DIR
	rm -f "$TMP/fault-$pm/grep"
	[ ! -e "$t/usr/sbin/rtty" ] && [ ! -e "$t/usr/sbin/rtty.fygc-tmp" ] && [ -f "$st/manifest" ]
	check "$pm failed restore comparison never installs file" $?
	run restore; want 0 'restore retry'
	# Make the manifest verifier return an I/O error when it reads back this just-appended record.
	newtree stock journal-fault
	tab=$(printf '\t'); export FAIL_RECORD="F${tab}/usr/sbin/rtty"
	real_grep=$(command -v grep)
	cat >"$TMP/fault-$pm/grep" <<SCRIPT
#!/bin/sh
"$real_grep" "\$@"
rc=\$?
if [ "\$rc" = 0 ] && [ "\${2:-}" = "\$FAIL_RECORD" ]; then exit 2; fi
exit "\$rc"
SCRIPT
	chmod +x "$TMP/fault-$pm/grep"
	rm -f "$TMP/fault-$pm/uci" "$TMP/fault-$pm/cmp"
	ln -s "$(command -v cmp)" "$TMP/fault-$pm/cmp"
	FAULT_DIR=$TMP/fault-$pm; run remove --yes; want 3 'manifest verification failure'; unset FAULT_DIR
	[ -f "$t/usr/sbin/rtty" ]; check "$pm failed record leaves original in place" $?
	unset FAIL_RECORD
	newtree changed-etc mode-conflict; run remove --yes; want 0 remove
	cp -p "$st/saved/etc/init.d/rtty" "$t/etc/init.d/rtty"
	run restore; want 1 'matching bytes, different mode'
	[ "$(stat -c '%a' "$t/etc/init.d/rtty")" = 600 ] &&
		[ "$(stat -c '%a' "$st/saved/etc/init.d/rtty")" = 600 ]; check "$pm mode conflict preserves backup" $?
	chmod 751 "$t/etc/init.d/rtty"; run restore; want 0 'mode conflict resolved'
	newtree stock mode-bin
	chmod 700 "$t/usr/bin/gl-cloud"
	snap "$t" >"$TMP/before"
	run remove --yes --dry-run; want 4 'changed binary mode preview'; line 'check changed refuse /usr/bin/gl-cloud'
	run remove --yes; want 4 'changed binary mode'; line 'check changed refuse /usr/bin/gl-cloud'
	snapshot_check 'changed binary mode'
	newtree stock mode-during-stop
	active_service gl-cloud
	cat >>"$t/etc/init.d/gl-cloud" <<'CHANGE'
chmod 700 "${0%/etc/init.d/*}/usr/bin/gl-cloud"
CHANGE
	cp -p "$t/etc/init.d/gl-cloud" "$t/rom/etc/init.d/gl-cloud"
	run remove --yes; want 3 'binary mode changed after preflight'
	[ "$(stat -c %a "$t/usr/bin/gl-cloud")" = 700 ] && [ -f "$st/manifest" ]
	check "$pm binary retained after mode change during stop" $?
	newtree stock mode-etc
	chmod 711 "$t/etc/init.d/rtty" "$t/etc/uci-defaults/50_rtty"
	run remove --yes --dry-run; want 0 'mode-only preview'; preview=$out; line 'WOULD save /etc/init.d/rtty'
	run remove --yes; want 0 'mode-only save'; predicted "$preview" "$out"
	for file in /etc/init.d/rtty /etc/uci-defaults/50_rtty; do
		has "$st/manifest" "C$tab$file" && has "$st/modes" "0711$tab$file" &&
			[ "$(stat -c %a "$st/saved$file")" = 600 ] && cmp -s "$t/rom$file" "$st/saved$file"
		check "$pm mode-only backup $file" $?
	done
	run restore; want 0 'mode-only restore'
	for file in /etc/init.d/rtty /etc/uci-defaults/50_rtty; do
		[ "$(stat -c %a "$t$file")" = 711 ] && cmp -s "$t/rom$file" "$t$file"
		check "$pm restored mode-only change $file" $?
	done
	newtree stock mode-present; run remove --yes; want 0 remove
	for file in /usr/bin/gl-cloud /etc/uci-defaults/50_rtty; do
		cp -p "$t/rom$file" "$t$file"; chmod 700 "$t$file"
	done
	run restore; want 1 'present file mode conflicts'; line 'bootlink S99gl-cloud skipped unverified'; line 'restore incomplete 1'
	for file in /usr/bin/gl-cloud /etc/uci-defaults/50_rtty; do
		[ -f "$st/manifest" ] && [ "$(stat -c %a "$t$file")" = 700 ]
		check "$pm present mode conflict retained $file" $?
		cp -p "$t/rom$file" "$t$file"
	done
	run restore; want 0 'present modes resolved'
	newtree extra mode-duplicate
	chmod 644 "$t/rom/etc/config/gl-cloud"
	chmod 640 "$t/etc/config/gl-cloud" "$t/etc/mptun/mp_token"
	run remove --yes; want 0 remove
	for mode in 600 620 620; do
		cp -p "$t/rom/etc/config/gl-cloud" "$t/etc/config/gl-cloud"
		cp -p "$st/saved/etc/mptun/mp_token" "$t/etc/mptun/mp_token"
		chmod "$mode" "$t/etc/config/gl-cloud" "$t/etc/mptun/mp_token"
		run remove --yes; want 0 "mode-only duplicate $mode"
	done
	[ "$(grep -c '^D' "$st/manifest")" = 4 ]; check "$pm duplicate count by mode" $?
	run restore; want 1 'mode-only duplicates need recovery'
	for file in /etc/config/gl-cloud /etc/mptun/mp_token; do
		[ "$(stat -c %a "$t$file")" = 640 ] && cmp -s "$t$file" "$st/saved$file" &&
			has "$st/modes" "0640$tab$file"
		check "$pm retained original mode $file" $?
		for n in 1 2; do
			if [ "$n" = 1 ]; then mode=0600; else mode=0620; fi
			dup=$file.fygc-$n
			has "$st/manifest" "D$tab$file$tab$dup" && has "$st/modes" "$mode$tab$dup" &&
				[ "$(stat -c %a "$st/saved$dup")" = 600 ] && cmp -s "$t$file" "$st/saved$dup"
			check "$pm retained duplicate mode $dup" $?
		done
	done
	newtree stock cut-state; run remove --yes; want 0 remove
	CUT_BEFORE=state; run restore; want 143 'state write interrupted'; unset CUT_BEFORE
	set -- "$st"/state.tmp.*
	[ "$#" = 1 ] && [ -s "$1" ]; check "$pm interrupted state temporary observed" $?
	run restore; want 0 'restart state write'
	for stage in full partial unique missing changed-mode; do
		newtree stock "cut-copy-$stage"
		CUT_BEFORE=copy; run remove --yes; want 143 'saved copy interrupted'; unset CUT_BEFORE
		set -- "$st"/copy.tmp.*; scratch=$1
		[ -f "$st/saving" ] && cmp -s "$t/etc/config/rtty" "$scratch"
		check "$pm interrupted copy and source observed" $?
		case "$stage" in
		missing|changed-mode)
			grep -q "/etc/config/rtty$" "$st/modes"
			check "$pm interrupted mode published first" $?
			if [ "$stage" = missing ]; then mv "$t/etc/config/rtty" "$TMP/held-$pm"
			else chmod 711 "$t/etc/config/rtty"; fi
			run remove --yes
			[ "$result" != 0 ] && [ -s "$scratch" ] && [ -f "$st/saving" ]
			check "$pm $stage preserves interrupted copy" $?
			if [ "$stage" = missing ]; then mv "$TMP/held-$pm" "$t/etc/config/rtty"
			else chmod "$(cut -f5 "$st/saving")" "$t/etc/config/rtty"; fi ;;
		partial) printf 'con' >"$scratch" ;;
		unique) printf 'unmatched private recovery data\n' >"$scratch"
			run restore; want 1 'unknown contents retained'
			[ -s "$scratch" ] && [ -f "$st/saving" ]; check "$pm unique temporary survives" $?
			continue ;;
		esac
		run remove --yes; want 0 'restart copy'; run restore; want 0 restore
	done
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
		run remove --dry-run --yes; want 3 "$cause switch preview"
		run remove --yes; want 3 "$cause switch remove"; snapshot_check "$cause switch refusal"
		[ ! -e "$t/tmp/fygc-calls" ]; check "$pm $cause switch error before first stop" $?
		PATH=$saved_path
	done
	unset REAL_UCI SHOW_FAULT
	newtree stock promoted; run remove --yes; want 0 remove
	cp -p "$t/rom/etc/init.d/rtty" "$t/etc/init.d/rtty"; printf '# changed after upgrade\n' >>"$t/etc/init.d/rtty"
	cp -p "$t/etc/init.d/rtty" "$TMP/promoted-$pm"
	CUT_BEFORE=promote; run remove --yes; want 143 'interrupted manifest promotion'; unset CUT_BEFORE
	set -- "$st"/promote.tmp.*; [ -s "$1" ] && [ -f "$st/saved/etc/init.d/rtty" ]
	check "$pm interrupted promotion retained both sources" $?
	run remove --yes; want 0 'resume promotion'; run restore; want 0 'restore after promotion'
	cmp -s "$TMP/promoted-$pm" "$t/etc/init.d/rtty"; check "$pm promoted payload restored" $?
	newtree stock mode-during-copy; chmod 640 "$t/etc/config/rtty"
	CUT_BEFORE=copy; run remove --yes; want 143 'interrupted before chmod'; unset CUT_BEFORE
	chmod 600 "$t/etc/config/rtty"; snap "$t" >"$TMP/before"
	run restore; want 1 'chmod during interrupted save'; snapshot_check 'mode conflict before cleanup'
	chmod 640 "$t/etc/config/rtty"; run remove --yes; want 0 'recover original mode'
	run restore; want 0 'restore original mode'; [ "$(stat -c '%a' "$t/etc/config/rtty")" = 640 ]
	check "$pm original permission survives interruption" $?
	for fault in fail interrupt; do
		for recovery in retry direct; do
			newtree stock "switch-$fault-$recovery"
			config=$t/etc/config/gl-cloud
			chmod 640 "$config"
			CUT_BEFORE=switch-$fault; run remove --yes; unset CUT_BEFORE
			if [ "$fault" = fail ]; then want 3 'failed commit'; else want 143 'interrupted commit'; fi
			[ "$(stat -c %a "$config")" = 600 ] && [ ! -e "$st/saved/etc/config/gl-cloud" ]
			check "$pm $fault $recovery commit replaced mode before save" $?
			snap "$t" >"$TMP/before"
			run restore --dry-run; want 0 'switch restore preview'; snapshot_check 'switch restore preview'
			if [ "$recovery" = retry ]; then
				run remove --yes --dry-run; want 0 'switch retry preview'; snapshot_check 'switch retry preview'
				run remove --yes; want 0 'remove after commit interruption'
			fi
			run restore; want 0 'restore after commit interruption'; line 'restore done'
			actual=$(stat -c %a "$config")
			[ "$actual" = 640 ] && [ ! -e "$st" ] && grep -qF "$CANARY_A" "$config"
			check "$pm $fault $recovery original config mode 640 (got $actual) and binding retained" $?
		done
	done
	newtree stock switch-conflict
	chmod 640 "$t/etc/config/gl-cloud"
	CUT_BEFORE=switch-interrupt; run remove --yes; want 143 'cut before journal checks'; unset CUT_BEFORE
	for bad_marker in switch.gl-cloud.0644 switch.gl-mesh.0644 switch.gl-cloud.0680; do
		(umask 077; : >"$st/$bad_marker")
		snap "$t" >"$TMP/before"
		run remove --yes; want 3 'conflicting switch records'; snapshot_check 'switch retry refused'
		run restore; want 1 'conflicting switch records'; snapshot_check 'switch restore refused'
		rm "$st/$bad_marker"
	done
	run restore; want 0 'switch journal resolved'
	for stage in empty short full; do
		newtree stock "cut-intent-$stage"
		CUT_BEFORE=intent-$stage; run remove --yes; want 143 'interrupted intent publication'; unset CUT_BEFORE
		set -- "$st"/saving.tmp.*; [ -f "$1" ] && [ ! -e "$st/saving" ]; check "$pm unpublished intent $stage" $?
		run remove --yes; want 0 'retry intent'; run restore; want 0 'restore after intent'
	done
	newtree stock old-short-intent; run remove --yes; want 0 remove
	printf '12345\t/etc/conf' >"$st/saving"
	run restore; want 0 'old short intent before copy'
	newtree stock unknown-temp; run remove --yes; want 0 remove
	printf 'phase=' >"$st/state.tmp.notes.7"; snap "$t" >"$TMP/before"
	run restore; want 1 'unknown temporary name'; snapshot_check 'unknown temporary preserved'

	# Stop between staging the restore reservation and publishing it. No file copy has
	# started. Only a compatible reservation is eligible for disposal on retry.
	for stage in empty short full legacy content suffix collision double; do
		newtree stock "pending-$stage"; run remove --yes; want 0 remove
		CUT_BEFORE=pending-$stage; run restore; want 143 'interrupted pending rename'; unset CUT_BEFORE
		set -- "$st"/pending.tmp.*; marker=$1
		[ -f "$marker" ] && [ ! -e "$st/pending" ] && [ ! -e "$t/usr/share/ui/cloud.js.fygc-tmp" ]
		check "$pm $stage restore interrupted before destination copy" $?
		case "$stage" in
		legacy) mv "$marker" "$st/pending"; printf '/usr/sha' >"$st/pending" ;;
		content) printf '/usr/share/not-recorded' >"$marker" ;;
		suffix) mv "$marker" "$st/pending.tmp.notes.7" ;;
		collision) printf 'owner data\n' >"$t/usr/share/ui/cloud.js.fygc-tmp" ;;
		double) cp -p "$marker" "$st/pending" ;;
		esac
		snap "$t" >"$TMP/before"
		case "$stage" in
		content|suffix|collision|double)
			run restore; want 1 'unknown or conflicting reservation'
			snapshot_check 'retained reservation and destination' ;;
		*)
			run restore --dry-run; want 0 'interrupted reservation preview'; snapshot_check 'reservation preview'
			run restore; want 0 'resume interrupted reservation'; line 'restore done'
			cmp -s "$t/usr/share/ui/cloud.js" "$t/rom/usr/share/ui/cloud.js"
			check "$pm $stage first destination restored" $? ;;
		esac
	done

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
	sed -i '\|^/usr/bin/mptun$|d; \|^/etc/init.d/mptun$|d' "$t/$lists/mptun-core.list"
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
