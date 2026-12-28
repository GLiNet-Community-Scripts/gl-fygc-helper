#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Run in a private PID namespace with tests/tmp on tmpfs, like migration.sh.
set -eu
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/stop-review.XXXXXX")
export PATH="$work:$repo/tests/stubs:$PATH" FYGC_CORE_ONLY=1
cat >"$work/ubus" <<'STUB'
#!/bin/sh
set -eu
test "$1 $2 $3 $4 $5" = '-S -t 3 call service'
case "$6 $7" in
'list {"name":"mptun","verbose":true}') cat "$FYGC_ROOT/tmp/procd-mptun" ;;
'delete {"name":"mptun","instance":"instance1"}')
	echo stop >>"$FYGC_ROOT/tmp/action"
	case "${FAULT:-}" in
	deny) exit 1 ;;
	still-running) exit 0 ;;
	lingering)
		rm "$FYGC_ROOT/tmp/procd-mptun"
		(sleep 1
			test "$(readlink "/proc/$SLEEP_PID/exe")" = "$FYGC_ROOT/usr/bin/mptun" && kill "$SLEEP_PID"
		) </dev/null >/dev/null 2>&1 &
		exit 0 ;;
	timeout) rm "$FYGC_ROOT/tmp/procd-mptun"; exit 0 ;;
	lost-backup) rm "$FYGC_ROOT/etc/gl-fygc-disabled/startup" ;;
	replaced) ln -sfn ../init.d/test "$FYGC_ROOT/etc/rc.d/S89mptun" ;;
	esac
	test "$(readlink "/proc/$SLEEP_PID/exe")" = "$FYGC_ROOT/usr/bin/mptun"
	kill "$SLEEP_PID"
	rm "$FYGC_ROOT/tmp/procd-mptun" ;;
*) exec "$STUBS/ubus" "$@" ;;
esac
STUB
cat >"$work/jsonfilter" <<'STUB'
#!/usr/bin/env python3
import json, sys
d=json.load(sys.stdin)
def normalized(o): return "{ "+", ".join(json.dumps(k)+": "+normalized(v) for k,v in o.items())+" }" if isinstance(o,dict) else json.dumps(o)
assert sys.argv[1::2] == ['-e'] * (len(sys.argv)//2)
for key in sys.argv[2::2]:
    out={'@.mptun.instances':lambda:d['mptun']['instances'],
         '@.instance1':lambda:d['instance1'],
         '@.running':lambda:d['running'],
         '@.pid':lambda:d['pid'],
         '@.command[0]':lambda:d['command'][0]}[key]()
    if isinstance(out,dict): print(normalized(out))
    elif isinstance(out,str): print(out)
    else: print(json.dumps(out))
STUB
chmod 755 "$work/ubus" "$work/jsonfilter"
export STUBS="$repo/tests/stubs"
run() {
	want=$1; shift
	rc=0
	# shellcheck disable=SC2086
	$shell "$repo/src/scripts/gl-fygc-helper" "$@" >"$work/out" 2>"$work/err" || rc=$?
	if [ "$rc" != "$want" ]; then echo "$pm $* returned $rc expected $want" >&2; cat "$work/err" >&2; exit 1; fi
	! grep -q PRIVATE "$work/out" "$work/err" || exit 1
}
start() {
	"$bin" 120 & SLEEP_PID=$!
	export SLEEP_PID
	printf '{"mptun":{"instances":{"instance1":{"running":true,"pid":%s,"command":["%s","PRIVATE"]}}}}\n' "$SLEEP_PID" "$bin" >"$procd"
}
for pm in opkg apk; do
	unset FYGC_REVIEW
	root=$work/$pm
	export FYGC_ROOT="$root"
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" ddns-on
	case "$pm" in opkg) lists=usr/lib/opkg/info ;; apk) lists=lib/apk/packages ;; esac
	bin=$root/usr/bin/mptun
	link=$root/etc/rc.d/S89mptun
	procd=$root/tmp/procd-mptun
	backup=$root/etc/gl-fygc-disabled/startup
	for dir in "$root" "$root/rom"; do
		sed -i '\|^/usr/bin/mptun$|d;\|^/etc/init.d/mptun$|d' "$dir/$lists/mptun-core.list"
	done
	rm "$root/rom/usr/bin/mptun" "$root/rom/etc/init.d/mptun" "$root/rom/etc/rc.d/S89mptun"
	cp "$(command -v sleep)" "$bin"
	chmod 755 "$bin"
	sha256sum "$root/etc/config/gl_ddns" "$bin" "$root/etc/init.d/mptun" >"$work/sums"
	start
	run 0 status
	stop=$(awk '/^can stop-review /{print $3}' "$work/out")
	disable=$(awk '/^can disable-review /{print $3}' "$work/out")
	test "${#stop}" = 64 && test "${#disable}" = 64 && test "$stop" != "$disable" || exit 1
	run 2 stop-review
	export FYGC_REVIEW="$stop"
	FYGC_CORE_ONLY=0 run 2 stop-review
	run 2 stop-review --yes
	run 4 disable-review
	cp "$procd" "$work/service"
	for change in 's/instance1/other/' 's/true/false/' 's/"pid":[0-9]*/"pid":1/' 's|/usr/bin/mptun|/usr/bin/other|' 's/"instances"/"triggers":[1],"instances"/' 's/"instance1"/"other":{},"instance1"/'; do
		sed "$change" "$work/service" >"$procd"
		run 4 stop-review
	done
	cp "$work/service" "$procd"
	mkdir -p "$root/sys/class/net/mptun0"
	run 4 stop-review
	rmdir "$root/sys/class/net/mptun0"
	for dir in "$root" "$root/rom"; do
		echo /usr/bin/mptun >"$dir/$lists/other.list"
		run 4 stop-review
		rm "$dir/$lists/other.list"
	done
	chmod 777 "$bin"; run 4 stop-review; chmod 755 "$bin"
	mv "$bin" "$bin.old"; cp "$bin.old" "$bin"; run 4 stop-review; mv "$bin.old" "$bin"
	kill -0 "$SLEEP_PID"
	test ! -e "$root/tmp/action"
	run 0 stop-review
	wait "$SLEEP_PID" 2>/dev/null || :
	test -L "$link"
	test ! -e "$backup"
	run 0 status
	if grep -q '^can finish-disable ' "$work/out"; then exit 1; fi
	start
	run 4 stop-review
	run 0 status
	FYGC_REVIEW=$(awk '/^can disable-review /{print $3}' "$work/out")
	ln -s ../init.d/mptun "$root/etc/rc.d/S92mptun"
	run 4 disable-review
	rm "$root/etc/rc.d/S92mptun"
	ln -sfn ../init.d/other "$link"; run 4 disable-review; ln -sfn ../init.d/mptun "$link"
	echo /etc/init.d/mptun >"$root/$lists/other.list"
	run 4 disable-review
	rm "$root/$lists/other.list"
	chmod 777 "$root/etc/init.d/mptun"
	run 4 disable-review
	chmod 755 "$root/etc/init.d/mptun"
	mkdir -m 700 "$root/etc/gl-fygc-disabled"
	ln -s "$root/etc/config/gl_ddns" "$backup"
	run 4 disable-review
	rm "$backup"
	test "$(wc -l <"$root/tmp/action")" = 1
	FAULT=deny run 3 disable-review
	FAULT=still-running run 3 disable-review
	test -L "$link"
	kill -0 "$SLEEP_PID"
	run 4 finish-disable
	FAULT=lost-backup run 3 disable-review
	wait "$SLEEP_PID" 2>/dev/null || :
	test ! -e "$backup"
	test -L "$link"
	start
	run 0 status
	FYGC_REVIEW=$(awk '/^can disable-review /{print $3}' "$work/out")
	# The service disappeared, but the executable needs another second.
	FAULT=lingering run 0 disable-review
	wait "$SLEEP_PID" 2>/dev/null || :
	test ! -L "$link"
	ln -s ../init.d/mptun "$link"
	start
	run 0 status
	FYGC_REVIEW=$(awk '/^can disable-review /{print $3}' "$work/out")
	FAULT=timeout run 3 disable-review
	kill -0 "$SLEEP_PID"
	test -L "$link"
	kill "$SLEEP_PID"; wait "$SLEEP_PID" 2>/dev/null || :
	start
	run 0 status
	FYGC_REVIEW=$(awk '/^can disable-review /{print $3}' "$work/out")
	FAULT=replaced run 3 disable-review
	test "$(readlink "$link")" = ../init.d/test
	ln -sfn ../init.d/mptun "$link"
	wait "$SLEEP_PID" 2>/dev/null || :
	run 4 finish-disable
	run 0 status
	FYGC_REVIEW=$(awk '/^can finish-disable /{print $3}' "$work/out")
	test "${#FYGC_REVIEW}" = 64
	calls=$(wc -l <"$root/tmp/action")
	run 4 disable-review
	mv "$backup" "$backup.old"; run 4 finish-disable; mv "$backup.old" "$backup"
	chmod 644 "$backup"; run 4 finish-disable; chmod 600 "$backup"
	cp "$root/etc/init.d/mptun" "$work/init"
	echo changed >>"$root/etc/init.d/mptun"; run 4 finish-disable
	cp "$work/init" "$root/etc/init.d/mptun"
	ln -sfn /etc/init.d/mptun "$link"; run 4 finish-disable; ln -sfn ../init.d/mptun "$link"
	echo ERROR >"$procd"; run 4 finish-disable; rm "$procd"
	start
	run 4 finish-disable
	kill "$SLEEP_PID"; wait "$SLEEP_PID" 2>/dev/null || :
	rm "$procd"
	test -L "$link"
	run 0 finish-disable
	test ! -L "$link"
	run 4 finish-disable
	test "$(wc -l <"$root/tmp/action")" = "$calls"
	test "$(stat -c %a "$backup")" = 600
	grep -q '^S89mptun[[:space:]]../init.d/mptun' "$backup"
	test ! -e "$root/tmp/fygc-calls"
	sha256sum --status -c "$work/sums"
	echo "$pm $shell explicit process and startup review passed"
done
