#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Execute only synthetic init scripts, in a dedicated PID and mount namespace.
set -eu
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) exit 2 ;; esac
case "$*" in sh|dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
umask 022
work=$(mktemp -d "$PWD/tests/tmp/defaults.XXXXXX")
PATH=$PWD/tests/stubs:$PATH
export PATH FYGC_ROOT
engine=src/scripts/gl-fygc-helper
run() {
	want=$1; shift
	rc=0
	# shellcheck disable=SC2086
	$shell "$engine" "$@" >"$work/out" 2>"$work/err" || rc=$?
	if grep -qE 'CANARY|1700000000' "$work/out" "$work/err"; then echo 'secret leaked'; exit 1; fi
	if [ "$rc" != "$want" ]; then
		echo "$pm $* returned $rc, expected $want"
		tail -6 "$work/out"; tail -6 "$work/err"; exit 1
	fi
}
fresh() {
	FYGC_ROOT=$(mktemp -d "$work/root.XXXXXX")
	r=$FYGC_ROOT
	tests/mkfixture.sh "$r" "$pm" "$1"
	j=$r/etc/gl-fygc-helper
	case "$pm" in opkg) lists=/usr/lib/opkg/info ;; apk) lists=/lib/apk/packages ;; esac
	sed -i '/token/d;/bindtime/d' "$r/rom/etc/config/gl-cloud"
	: >"$r/rom/etc/config/rtty"
}
remove() { run 0 remove --yes --firmware-defaults; }
for pm in opkg apk; do
	# Never dispatch restore as remove, even for a pre-1.1 interrupted record.
	for kind in stock half-removed; do
		fresh "$kind"
		cp -a "$r" "$r.before"
		run 3 restore --dry-run
		run 3 restore
		diff --no-dereference -r "$r.before" "$r"
	done
	# Protect interpreted code even if no execute bit or familiar suffix remains.
	fresh stock
	for f in libx.so.1 cloud.uc cloud.conf; do
		for tree in "$r" "$r/rom"; do
			echo "/usr/lib/$f" >>"$tree$lists/gl-sdk4-cloud.list"
			echo stock >"$tree/usr/lib/$f"
		done
		echo changed >"$r/usr/lib/$f"
	done
	run 4 remove --yes
	for f in libx.so.1 cloud.uc cloud.conf; do
		sum=$(sha256sum <"$r/usr/lib/$f")
		grep -qxF "modified /usr/lib/$f ${sum%% *}" "$work/out"
	done
	# A new config layout blocks a fresh removal or a restore, but a sealed
	# intent still removes uniquely owned files. A foreign owner still blocks.
	fresh stock
	remove
	cp -a "$r/rom/." "$r/"
	for tree in "$r" "$r/rom"; do
		echo /etc/config/gl-cloud-extra >>"$tree$lists/gl-sdk4-cloud.list"
		echo stock >"$tree/etc/config/gl-cloud-extra"
		echo "config rtty 'general'" >"$tree/etc/config/rtty"
	done
	echo /etc/config/gl-cloud-extra >"$r$lists/other.list"
	run 4 reapply
	test -f "$r/usr/bin/gl-cloud"
	rm "$r$lists/other.list"
	run 0 reapply
	run 0 verify
	test ! -e "$r/etc/config/gl-cloud-extra"
	run 4 restore
	test ! -e "$r/usr/bin/gl-cloud"
	fresh stock
	remove
	cp -a "$r/rom/." "$r/"
	temp=$j/state.tmp.4242
	for tree in "$r" "$r/rom"; do echo 9.9.8 >"$tree/etc/glversion"; done
	head -c 80 "$j/state" >"$temp"; chmod 600 "$temp"
	cp "$temp" "$work/prefix"
	printf '!' >>"$temp"
	run 3 reapply
	test -f "$r/usr/bin/gl-cloud"
	cp "$work/prefix" "$temp"
	run 0 reapply
	test ! -e "$temp"
	run 0 verify
	# An old unsealed record is inspectable but never authorizes a write.
	sed -i '1,2d;s/options=defaults/options=core/;s/engine=.*/engine=0.3.0/' "$j/state"
	FYGC_CORE_ONLY=1 run 0 status
	grep -qx 'recovery review' "$work/out"
	run 0 verify
	run 3 restore
	run 3 reapply
	run 3 remove --yes
	test ! -e "$r/usr/bin/gl-cloud"
	cp -a "$r/rom/." "$r/"
	FYGC_CORE_ONLY=1 run 0 status
	grep -qx "recovery review" "$work/out"
	run 3 reapply
	test -f "$r/usr/bin/gl-cloud"
	printf 'PASS %s removal guards and boot recovery\n' "$pm"
	# A bare CLI confirmation now uses the same policy as a new dashboard.
	fresh extra
	# A previously excluded cellular uplink returns to the image default.
	printf "config interface 'modem_0000_4'\n\toption enable '1'\n" >>"$r/rom/etc/config/mptun"
	printf "config interface 'modem_0000_4'\n\toption enable '0'\n" >>"$r/etc/config/mptun"
	run 0 remove --yes
	grep -qx options=defaults "$j/state"
	test ! -e "$r/etc/mptun/mp_token"
	test -z "$(ls -A "$j/saved")"
	run 0 restore
	test ! -e "$r/etc/mptun/mp_token"
	test "$(uci -q -c "$r/etc/config" get mptun.global.enable)" = 0
	test "$(uci -q -c "$r/etc/config" get mptun.modem_0000_4.enable)" = 1
	fresh changed-bin
	hash=$(sha256sum <"$r/usr/sbin/rtty")
	run 4 remove --yes
	grep -Fx "modified /usr/sbin/rtty ${hash%% *}" "$work/out"
	test ! -e "$j"
	test -f "$r/usr/bin/gl-cloud"
	test "$hash" = "$(sha256sum <"$r/usr/sbin/rtty")"
	# A file-only settings transfer must use the recipient's packages,
	# defaults and startup order, never the donor's credentials or links.
	fresh stock
	run 0 status
	grep -qx 'bound yes' "$work/out"
	remove
	(cd "$r"; find etc/gl-fygc-helper -type f | tar -czf "$work/intent.tgz" -T -)
	donor=$pm
	if [ "$pm" = apk ]; then pm=opkg; else pm=apk; fi
	fresh booted
	for tree in "$r" "$r/rom"; do
		echo 10.0.2 >"$tree/etc/glversion"
		# Force restoration to disable both services even if the ROM enables them.
		sed -i "s/enable '0'/enable '1'/" "$tree/etc/config/gl_s2s" "$tree/etc/config/mptun"
		for svc in gl_s2s mptun; do
			test "$(uci -q -c "$tree/etc/config" get "$svc.global.enable")" = 1
		done
		mv "$tree/etc/rc.d/S99gl-cloud" "$tree/etc/rc.d/S73gl-cloud"
		echo 'recipient payload' >"$tree/usr/bin/gl-cloud"
		printf "\toption region 'destination'\n" >>"$tree/etc/config/gl-cloud"
	done
	cp "$r/etc/config/gl_ddns" "$work/ddns"
	# Record the initialized stock files before importing any state.
	# The stock rtty and alarm links are deliberately not re-enabled.
	mkdir "$work/stock-$pm"
	cp -a "$r/." "$work/stock-$pm/"
	(cd "$r"; tar -xzf "$work/intent.tgz")
	run 0 reapply
	run 0 verify
	test ! -s "$j/manifest"
	test ! -s "$j/modes"
	test ! -L "$r/etc/rc.d/S73gl-cloud"
	# Fail the second link after the payload is present. No partial
	# restore may start a service or put the account binding back.
	original=$engine
	{
		cat <<'SH'
ln() {
	for last do :; done
	[ "$last" != "$FYGC_ROOT/etc/rc.d/S95gl_s2s" ] || return 1
	command ln "$@"
}
SH
		cat "$original"
	} >"$work/link-fault"
	engine=$work/link-fault
	run 3 restore
	engine=$original
	grep -qx phase=restoring "$j/state"
	test -L "$r/etc/rc.d/S89mptun"
	test ! -L "$r/etc/rc.d/S95gl_s2s"
	test ! -L "$r/etc/rc.d/S73gl-cloud"
	test ! -s "$r/tmp/fygc-calls"
	test -s "$r/etc/config/gl-cloud"
	if grep -Eq 'CANARY|1700000000' "$r/etc/config/gl-cloud"; then exit 1; fi
	run 0 restore
	run 0 status
	grep -qx 'bound no' "$work/out"
	grep -qx 'state stock' "$work/out"
	test ! -e "$j"
	test ! -L "$r/etc/rc.d/S99gl-cloud"
	test ! -L "$r/etc/rc.d/S99rtty"
	test ! -L "$r/etc/rc.d/S90gl-alarm"
	for link in S73gl-cloud S95gl_s2s S89mptun; do
		test "$(readlink "$r/etc/rc.d/$link")" = "../init.d/${link#???}"
	done
	for list in "$r$lists"/*.list; do
		while IFS= read -r path; do
			case "$path" in
			/etc/uci-defaults/*) test ! -e "$r$path" ;;
			/etc/config/gl-cloud|/etc/config/rtty|/etc/config/gl_s2s|/etc/config/mptun)
				test "$(stat -c %a "$r$path")" = 600 ;;
			*) cmp "$work/stock-$pm$path" "$r$path"
				test "$(stat -c %a "$work/stock-$pm$path")" = "$(stat -c %a "$r$path")" ;;
			esac
		done <"$list"
	done
	for key in 'gl-cloud.@cloud[0].enable' gl_s2s.global.enable mptun.global.enable rtty.general.ssh_en rtty.general.web_en; do
		test "$(uci -q -c "$r/etc/config" get "$key")" = 0
	done
	test "$(uci -q -c "$r/etc/config" get 'gl-cloud.@cloud[0].region')" = destination
	if grep -Eq 'CANARY|1700000000' "$r/etc/config/gl-cloud"; then exit 1; fi
	cmp "$work/ddns" "$r/etc/config/gl_ddns"
	echo "PASS $donor to $pm transferred defaults and initialized stock comparison"
	pm=$donor
	# Simulate a sealed v1.0.9 record without depending on Git history.
	fresh stock
	cp "$r/etc/config/gl-cloud" "$work/old"
	grep -q CANARY "$work/old"
	remove
	mkdir -m 700 "$j/saved/etc" "$j/saved/etc/config"
	cp "$work/old" "$j/saved/etc/config/gl-cloud"
	chmod 600 "$j/saved/etc/config/gl-cloud"
	printf 'C\t/etc/config/gl-cloud\nF\t/etc/init.d/retired\n' >"$j/manifest"
	printf '0600\t/etc/config/gl-cloud\n' >"$j/modes"
	sed -e '1,2d' -e 's/options=defaults/options=core/' -e 's/^engine=.*/engine=1.0.9/' "$j/state" >"$work/fields"
	seal=$({ cat "$work/fields"; for item in manifest modes saved/etc/config/gl-cloud; do sha256sum <"$j/$item"; done; } | sha256sum)
	{ printf 'format=2\nsha256=%s\n' "${seal%% *}"; cat "$work/fields"; } >"$j/state"
	cp -a "$j" "$r/reference"
	run 0 restore --dry-run
	FYGC_CORE_ONLY=1 run 0 status
	grep -qx 'firmware defaults' "$work/out"
	diff -r "$j" "$r/reference"
	printf tampered >>"$j/saved/etc/config/gl-cloud"
	run 3 reapply
	cp "$work/old" "$j/saved/etc/config/gl-cloud"
	run 0 restore
	test ! -e "$j"
	! grep -q CANARY "$r/etc/config/gl-cloud" || exit 1
	# A changed script from a previous firmware is evidence, never a
	# restore source. Keep it private, drop old credentials and reapply.
	cp -a "$r/reference" "$j"
	mkdir -m 700 "$j/saved/etc/init.d"
	mkdir -m 700 "$j/saved/etc/mptun"
	echo script >"$j/saved/etc/mptun/x.sh"
	chmod 600 "$j/saved/etc/mptun/x.sh"
	printf 'C\t/etc/mptun/x.sh\n' >>"$j/manifest"
	printf '0755\t/etc/mptun/x.sh\n' >>"$j/modes"
	echo changed >"$j/saved/etc/init.d/gl-cloud"
	chmod 600 "$j/saved/etc/init.d/gl-cloud"
	printf 'C\t/etc/init.d/gl-cloud\n' >>"$j/manifest"
	printf '0755\t/etc/init.d/gl-cloud\n' >>"$j/modes"
	seal=$({ cat "$work/fields"; for item in manifest modes saved/etc/config/gl-cloud saved/etc/mptun/x.sh saved/etc/init.d/gl-cloud; do sha256sum <"$j/$item"; done; } | sha256sum)
	{ printf 'format=2\nsha256=%s\n' "${seal%% *}"; cat "$work/fields"; } >"$j/state"
	hash=$(sha256sum <"$j/saved/etc/init.d/gl-cloud")
	dir=$r/etc/gl-fygc-evidence
	ln -s "$r/tmp" "$dir"
	run 4 reapply
	test -f "$j/saved/etc/init.d/gl-cloud"
	rm "$dir"
	run 0 reapply
	run 0 verify
	test -z "$(ls -A "$j/saved")"
	test "$(stat -c %a "$dir")" = 700
	grep -qx script "$dir"/*:etc:mptun:x.sh
	evidence=$dir/${hash%% *}:etc:init.d:gl-cloud
	test "$(stat -c %a "$evidence")" = 600
	grep -qx changed "$evidence"
	run 0 status
	grep -qxF "evidence /etc/init.d/gl-cloud ${hash%% *}" "$work/out"
	run 0 restore
	cmp "$r/rom/etc/init.d/gl-cloud" "$r/etc/init.d/gl-cloud"
	grep -qx changed "$evidence"
	# A v1.0.x duplicate-settings archive must be recognized, not guessed.
	archive=$r/etc/gl-fygc-conflicts
	cp -a "$r/reference" "$archive"
	sed 's/^phase=removed/phase=restoring/' "$work/fields" >"$work/restore-fields"
	seal=$({ cat "$work/restore-fields"; for item in manifest modes saved/etc/config/gl-cloud; do sha256sum <"$archive/$item"; done; } | sha256sum)
	{ printf 'format=2\nsha256=%s\n' "${seal%% *}"; cat "$work/restore-fields"; } >"$archive/state"
	cp -a "$r/reference" "$j"
	cp -a "$r/rom/." "$r/"
	run 0 reapply
	run 0 verify
	grep -qx options=defaults "$j/state"
	test ! -s "$j/manifest" && test ! -s "$j/modes" || exit 1
	# A power cut after publishing intent but before removing saved data.
	cp -a "$r/reference/saved/." "$j/saved/"
	cp "$r/reference/manifest" "$r/reference/modes" "$j/"
	run 0 reapply
	test ! -e "$r/etc/gl-fygc-legacy"
	test ! -e "$archive"
	test ! -e "$archive.cleanup"
	test -z "$(ls -A "$j/saved")"
	run 0 verify
	run 0 restore
	test ! -e "$r/etc/init.d/retired"
	! grep -q CANARY "$r/etc/config/gl-cloud" || exit 1
	echo "PASS $pm automatic old settings cleanup"
	for owner in orphan other; do
		fresh stock
		for tree in "$r" "$r/rom"; do
			sed -i "\|^/etc/config/mptun$|d" "$tree$lists/mptun-core.list"
			rm "$tree/etc/rc.d/S89mptun"
			if [ "$owner" = other ]; then echo /etc/config/mptun >"$tree$lists/other.list"; fi
		done
		rm "$r/rom/etc/config/mptun"
		if [ "$owner" = orphan ]; then sed -i "s/'0'/'1'/" "$r/etc/config/mptun"; fi
		mkdir "$r/etc/gl-fygc-conflicts"
		echo sentinel >"$r/etc/gl-fygc-conflicts/unrelated"
		cp "$r/etc/config/mptun" "$work/mptun"
		run 0 remove --yes --dry-run
		if [ "$owner" = orphan ]; then expected=hide; else expected='preserve unlisted'; fi
		test "$(grep -F ' /etc/config/mptun' "$work/out")" = "WOULD $expected /etc/config/mptun"
		cmp "$work/mptun" "$r/etc/config/mptun"
		run 0 remove --yes
		run 0 restore
		grep -qx sentinel "$r/etc/gl-fygc-conflicts/unrelated"
		if [ "$owner" = other ]; then cmp "$work/mptun" "$r/etc/config/mptun"
		else test ! -e "$r/etc/config/mptun"; fi
	done
	echo "PASS $pm obsolete config and foreign ownership"
	for variant in absolute duplicate; do
		fresh stock
		change_link() {
			case "$variant" in
			absolute) ln -sfn /etc/init.d/gl-cloud "$1/etc/rc.d/S99gl-cloud" ;;
			duplicate) ln -s ../init.d/gl-cloud "$1/etc/rc.d/S72gl-cloud" ;;
			esac
		}
		change_link "$r/rom"
		run 4 remove --yes --firmware-defaults
		test ! -e "$j"
		fresh stock
		remove
		cp -a "$r/rom/." "$r/"
		change_link "$r/rom"
		change_link "$r"
		run 0 reapply
		run 0 verify
		test ! -L "$r/etc/rc.d/S99gl-cloud"
		test ! -L "$r/etc/rc.d/S72gl-cloud"
		cp "$j/state" "$work/pre-restore"
		FYGC_CORE_ONLY=1 run 4 restore
		test "$(cat "$work/out")" = 'check restore refuse links'
		cmp "$j/state" "$work/pre-restore"
		test ! -e "$r/usr/bin/gl-cloud"
	done
	fresh stock
	remove
	cp -a "$r/rom/." "$r/"
	ln -sfn ../init.d/gl_ddns "$r/etc/rc.d/S99gl-cloud"
	run 3 reapply
	test "$(readlink "$r/etc/rc.d/S99gl-cloud")" = ../init.d/gl_ddns
	test -f "$r/usr/bin/gl-cloud"
	fresh stock
	mkdir -p "$r/sys/class/net/wg1"
	run 4 remove --yes
	grep -qx 'check interface refuse gl_s2s' "$work/out"
	for reply in '{}' '{"gl_s2s":{"triggers":[]}}'; do
		echo "$reply" >"$r/tmp/procd-gl_s2s"
		run 4 remove --yes --firmware-defaults
		grep -qx 'check interface refuse gl_s2s' "$work/out"
		test ! -e "$j"
	done
	rmdir "$r/sys/class/net/wg1"
	run 0 remove --yes
	mkdir "$r/sys/class/net/wg1"
	run 0 verify
	run 0 reapply
	fresh stock
	mkdir -m 700 "$j" "$j/saved"
	touch "$j/manifest" "$j/modes"
	chmod 600 "$j/manifest" "$j/modes"
	FYGC_CORE_ONLY=1 run 0 status
	grep -qx 'state stock' "$work/out"
	FYGC_CORE_ONLY=1 remove
	run 0 verify
	for stage in folder saved manifest; do
		fresh stock
		mkdir -m 700 "$j"
		if [ "$stage" != folder ]; then mkdir -m 700 "$j/saved"; fi
		if [ "$stage" = manifest ]; then touch "$j/manifest"; chmod 600 "$j/manifest"; fi
		FYGC_CORE_ONLY=1 run 0 status
		grep -qx 'state stock' "$work/out"
		test ! -e "$j/state"
		test ! -e "$j/modes"
		FYGC_CORE_ONLY=1 remove
		run 0 verify
	done
	# Interrupt the very first rename. No change to the payload can precede it.
	first_write() {
		fresh stock
		original=$engine
		{
			cat <<'SH'
mv() {
	for last do :; done
	[ "$last" != "$FYGC_ROOT/etc/gl-fygc-helper/state" ] || return 1
	command mv "$@"
}
SH
			cat "$original"
		} >"$r/fault"
		engine=$r/fault
		run 3 remove --yes "$@"
		engine=$original
		test ! -e "$j/state"
		test -f "$r/usr/bin/gl-cloud"
		set -- "$j"/state.tmp.*
		temp=$1
		grep -qx 'parent=0755' "$temp"
	}
	first_write
	grep -qx 'options=defaults' "$temp"
	FYGC_CORE_ONLY=1 run 5 remove
	test -f "$r/usr/bin/gl-cloud"
	FYGC_CORE_ONLY=1 remove
	run 0 verify
	first_write --firmware-defaults
	: >"$temp"
	FYGC_CORE_ONLY=1 run 0 status
	FYGC_CORE_ONLY=1 remove
	run 0 verify
	first_write --firmware-defaults
	cp "$temp" "$work/sealed"
	FYGC_CORE_ONLY=1 run 0 status
	grep -qx 'state stock' "$work/out"
	run 0 remove --yes --firmware-defaults --dry-run
	cmp "$temp" "$work/sealed"
	for fault in garbage extra backup hardlink symlink mode duplicate; do
		case "$fault" in
		duplicate) cp "$temp" "$j/state.tmp.99999999"; chmod 600 "$j/state.tmp.99999999" ;;
		garbage) echo junk >"$temp" ;;
		extra) touch "$j/.unexpected" ;;
		backup) touch "$j/saved/.backup" ;;
		hardlink) ln "$temp" "$r/alias" ;;
		symlink) rm "$temp"; ln -s "$work/sealed" "$temp" ;;
		mode) chmod 644 "$temp" ;;
		esac
		FYGC_CORE_ONLY=1 run 3 status
		grep -qx 'check recovery refuse missing' "$work/out"
		if [ "$fault" = backup ]; then run 3 remove --yes --firmware-defaults
		else run 4 remove --yes --firmware-defaults; fi
		test -f "$temp"
		test -f "$r/usr/bin/gl-cloud"
		rm -f "$temp" "$j/state.tmp.99999999" "$j/.unexpected" "$j/saved/.backup" "$r/alias"
		cp "$work/sealed" "$temp"; chmod 600 "$temp"
	done
	head -c 21 "$work/sealed" >"$temp"
	FYGC_CORE_ONLY=1 run 0 status
	FYGC_CORE_ONLY=1 remove
	test ! -e "$temp"
	run 0 verify
	fresh stock
	for tree in "$r" "$r/rom"; do
		# shellcheck disable=SC2016
		printf '%s\n' '(sleep 1; rmdir "$root/sys/class/net/wg1") </dev/null >/dev/null 2>&1 &' >>"$tree/etc/init.d/gl_s2s"
	done
	mkdir -p "$r/sys/class/net/wg1"
	echo '{"gl_s2s":{"instances":{"worker":{"running":true}}}}' >"$r/tmp/procd-gl_s2s"
	remove
	test ! -d "$r/sys/class/net/wg1"
	mkdir "$r/sys/class/net/wg1"
	run 0 verify
	run 0 restore
	test -d "$r/sys/class/net/wg1"
	for service in mptun gl_s2s; do
		case "$service" in
		mptun) device=mptun0; other=wg1 ;;
		gl_s2s) device=wg1; other=mptun0 ;;
		esac
		fresh stock
		mkdir -p "$r/sys/class/net/$device"
		printf '{"%s":{"instances":{"worker":{"running":true}}}}\n' "$service" >"$r/tmp/procd-$service"
		run 4 remove --firmware-defaults --yes
		grep -qx phase=removing "$j/state"
		run 4 restore
		FYGC_CORE_ONLY=1 run 0 status
		if grep -q 'can resume-removal' "$work/out"; then exit 1; fi
		grep -qx "interrupted interface $device" "$work/out"
		mkdir "$r/sys/class/net/$other"
		FYGC_CORE_ONLY=1 run 0 status
		if grep -Eq 'interrupted interface|can resume-removal' "$work/out"; then exit 1; fi
		rmdir "$r/sys/class/net/$other"
		run 4 remove --yes --firmware-defaults
		grep -qx "check interface refuse $service" "$work/out"
		grep -qx phase=removing "$j/state"
		rmdir "$r/sys/class/net/$device"
		FYGC_CORE_ONLY=1 run 0 status
		grep -Eq '^can resume-removal [0-9a-f]{64}$' "$work/out"
		if grep -q 'interrupted interface' "$work/out"; then exit 1; fi
		run 0 reapply
		run 0 verify
		run 0 restore
	done
	for boot in raw initialized; do
		fresh stock
		cp "$r/etc/config/rtty" "$work/initialized"
		remove
		cp -a "$r/rom/." "$r/"
		for tree in "$r" "$r/rom"; do echo 10.0.1 >"$tree/etc/glversion"; done
		if [ "$boot" = initialized ]; then cp "$work/initialized" "$r/etc/config/rtty"; fi
		printf "\toption bindtime '1700000000'\n" >>"$r/etc/config/gl-cloud"
		run 0 reapply
		run 0 verify
		test ! -L "$r/etc/rc.d/S99gl-cloud"
		test ! -L "$r/etc/rc.d/S95gl_s2s"
		test -z "$(ls -A "$j/saved")"
		run 0 restore
	done
	fresh stock
	for tree in "$r" "$r/rom"; do
		mv "$tree/etc/rc.d/S99gl-cloud" "$tree/etc/rc.d/S72gl-cloud"
	done
	remove
	ln -s ../init.d/gl-cloud "$r/rom/etc/rc.d/S73gl-cloud"
	run 4 restore
	rm "$r/rom/etc/rc.d/S73gl-cloud"
	run 0 restore
	test -L "$r/etc/rc.d/S72gl-cloud"
	test ! -e "$r/etc/rc.d/S99gl-cloud"
	fresh stock
	mkdir -m 700 "$j"
	touch "$j/modes"; chmod 600 "$j/modes"
	FYGC_CORE_ONLY=1 run 3 status
	grep -qx 'check recovery refuse missing' "$work/out"
	run 4 remove --yes --firmware-defaults
	grep -qx 'check recovery refuse existing' "$work/out"
	fresh extra
	cp "$r/etc/config/gl_ddns" "$work/ddns"
	for svc in gl-cloud gl_s2s mptun; do printf '{"%s":{"instances":{"worker":{"running":true}}}}\n' "$svc" >"$r/tmp/procd-$svc"; done
	sed -i "s/enable '0'/enable '1'/" "$r/etc/config/gl_s2s" "$r/etc/config/mptun"
	run 0 remove --firmware-defaults --yes --dry-run
	test ! -e "$j"
	test ! -e "$r/tmp/fygc-calls"
	remove
	run 0 verify
	test ! -e "$r/etc/mptun/mp_token"
	test ! -s "$j/manifest" && test ! -s "$j/modes" || exit 1
	test -z "$(ls -A "$j/saved")"
	grep -qx 'options=defaults' "$j/state"
	if grep -rEq 'CANARY|1700000000' "$j"; then exit 1; fi
	run 0 reapply
	run 0 restore --dry-run
	test ! -e "$r/usr/bin/gl-cloud"
	FYGC_TEST_FREE_KB=0 run 4 restore
	test ! -e "$r/usr/bin/gl-cloud"
	run 0 restore
	test ! -e "$j"
	test ! -e "$r/etc/rc.d/S99rtty"
	test ! -e "$r/etc/uci-defaults/50_rtty"
	test ! -e "$r/etc/mptun/mp_token"
	test -L "$r/etc/rc.d/S99gl-cloud"
	test -L "$r/etc/rc.d/S95gl_s2s"
	for key in 'gl-cloud.@cloud[0].enable' gl_s2s.global.enable mptun.global.enable rtty.general.ssh_en rtty.general.web_en; do
		test "$(uci -q -c "$r/etc/config" get "$key")" = 0
	done
	cmp "$work/ddns" "$r/etc/config/gl_ddns"
	run 0 status
	grep -qx 'state stock' "$work/out"
	fresh stock
	remove
	# Same release string, changed image. Simulate a retained local binding.
	cp "$r/rom/etc/config/gl-cloud" "$r/etc/config/gl-cloud"
	printf "\toption bindtime '1700000000'\n" >>"$r/etc/config/gl-cloud"
	for tree in "$r" "$r/rom"; do sed -i '\|^/etc/init.d/rtty$|d' "$tree$lists/rtty-openssl.list"; done
	rm "$r/rom/etc/init.d/rtty" "$r/rom/etc/rc.d/S99rtty"
	run 0 reapply
	run 0 verify
	run 0 restore
	test ! -e "$r/etc/init.d/rtty"
	test ! -e "$r/etc/rc.d/S99rtty"
	# Interrupt both operations after the durable intent has been written.
	fresh stock
	# BusyBox can bypass PATH for applets. Interpose on this test copy only.
	original=$engine
	{
		cat <<'SH'
fault() (
	tool=$1; shift
	for last do :; done
	if [ "$last" = "$FYGC_ROOT/usr/bin/gl-cloud" ]; then exit 1; fi
	exec "/bin/$tool" "$@"
)
rm() { fault rm "$@"; }
mv() { fault mv "$@"; }
SH
		cat "$original"
	} >"$r/fault"
	engine=$r/fault
	run 3 remove --firmware-defaults --yes
	engine=$original
	grep -qx phase=removing "$j/state"
	FYGC_CORE_ONLY=1 run 0 status
	if grep -q 'can rollback-removal' "$work/out"; then exit 1; fi
	token=$(awk '$2=="resume-removal"{print $3}' "$work/out")
	test "${#token}" = 64 || { tail "$work/out"; exit 1; }
	FYGC_REVIEW=$token FYGC_CORE_ONLY=1 run 0 resume-removal
	run 0 verify
	engine=$r/fault
	run 3 restore
	engine=$original
	grep -qx phase=restoring "$j/state"
	ln -s "$r/etc/config/gl-cloud" "$j/restore.payload"
	run 3 restore
	test -L "$j/restore.payload"
	rm "$j/restore.payload"
	head -c 3 "$r/rom/usr/bin/gl-cloud" >"$j/restore.payload"
	chmod 600 "$j/restore.payload"
	run 0 restore --dry-run
	test -s "$j/restore.payload"
	FYGC_CORE_ONLY=1 run 0 status
	token=$(awk '$2=="retry-restore"{print $3}' "$work/out")
	test "${#token}" = 64 || { tail "$work/out"; exit 1; }
	FYGC_REVIEW=$token FYGC_CORE_ONLY=1 run 0 retry-restore
	test ! -e "$j"
	fresh stock
	run 2 remove --firmware-defaults
	echo /usr/bin/gl-cloud >"$r$lists/other.list"
	run 4 remove --yes --firmware-defaults
	rm "$r$lists/other.list"
	echo /etc/config/gl_ddns >>"$r$lists/gl-sdk4-cloud.list"
	run 4 remove --yes --firmware-defaults
	test ! -e "$j"
	fresh stock
	echo "unsupported" >>"$r/rom/etc/config/rtty"
	run 4 remove --yes --firmware-defaults
	test ! -e "$j"
	fresh changed-etc
	run 4 remove --firmware-defaults --yes
	test ! -e "$j"
	echo "PASS $shell $pm firmware defaults"
done
