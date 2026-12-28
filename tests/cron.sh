#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Synthetic schedules only. Run in bwrap with a private PID namespace and tests/tmp tmpfs.
set -eu
umask 022
export LC_ALL=C
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) echo 'requires bwrap PID namespace' >&2; exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/cron.XXXXXX")
PATH="$repo/tests/stubs:$PATH"
export PATH
engine=$repo/src/scripts/gl-fygc-helper
job=/etc/gl_crontabs/crontabs.d/aw_arp_scan
n=0
check() {
	if "$@"; then n=$((n+1))
	else printf 'FAIL %s (%s)\n' "$label" "$1" >&2; exit 1; fi
}
run() {
	want=$1; shift
	code=0
	# shellcheck disable=SC2086
	FYGC_ROOT="$root" $shell "$engine" "$@" >"$work/out" 2>"$work/err" || code=$?
	if grep -qE 'CRON-CANARY|SECRET-CANARY|1700000000' "$work/out" "$work/err"; then
		echo 'schedule or config value in engine output' >&2; exit 1
	fi
	case "$want" in
	refuse) check test "$code" -ne 0 ;;
	*) if [ "$code" != "$want" ]; then
			printf '%s %s expected %s, got %s\n' "$label" "$*" "$want" "$code" >&2
		fi
		check test "$code" = "$want" ;;
	esac
}
snapshot() (
	cd "$root"
	/usr/bin/find . -printf '%p %m %y %l %T@ %i\n' | sort
	find . -type f -exec cksum {} + | sort
)
unchanged() {
	snapshot >"$work/before"
	run "$@"
	snapshot >"$work/after"
	check cmp -s "$work/before" "$work/after"
}
fixture() {
	label="$pm $1"
	root=$work/$pm-$1
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" stock
	case "$pm" in opkg) lists=$root/usr/lib/opkg/info ;; apk) lists=$root/lib/apk/packages ;; esac
	printf '%s\n' "$job" >>"$lists/mptun-core.list"
	mkdir -p "$root${job%/*}" "$root/rom${job%/*}"
	printf '*/1 * * * * /dummy/CRON-CANARY-target\n' >"$root$job"
	chmod 755 "$root$job"
	cp -p "$root$job" "$root/rom$job"
	dir=$root/tmp/gl_crontabs
	parts=$dir/crontabs.d
	tab=$dir/root
	part=$parts/aw_arp_scan
	held=$dir/.gl-fygc-aw
	[ "$1" != absent ] || return 0
	mkdir -p "$parts"
	printf '0 1 * * * /dummy/CRON-CANARY-before\n' >"$parts/alpha"
	printf '*/3 * * * * /dummy/CRON-CANARY-target-extra\n' >"$parts/omega"
	chmod 755 "$parts/alpha" "$parts/omega"
	cp -p "$root$job" "$part"
	cat "$parts/alpha" "$part" "$parts/omega" >"$tab"
	cat "$parts/alpha" "$parts/omega" >"$work/clean"
	cp -p "$tab" "$work/original"
}
removed() {
	check test ! -e "$part"
	check test ! -e "$root$job"
	check cmp -s "$tab" "$work/clean"
	check test "$(stat -c %a "$tab")" = 644
	check cmp -s "$held" "$root/rom$job"
	run 0 verify
}
restored() {
	unchanged 0 restore --dry-run
	check grep -qxF 'WOULD cron aw_arp_scan restored' "$work/out"
	run 0 restore
	check grep -qxF 'cron aw_arp_scan restored' "$work/out"
	check cmp -s "$part" "$root/rom$job"
	check cmp -s "$root$job" "$root/rom$job"
	check test "$(stat -c %a "$part")" = 755
	check cmp -s "$tab" "$work/original"
	check test "$(stat -c %a "$tab")" = 644
	check test ! -e "$held"
}
# Replace only the pinned digest in a temporary engine so no vendor
# schedule is tracked and the production engine has no test override.
original_engine=$engine
check grep -qxF 'LEGACY_AW_SHA256=be5bfcc3df139b4aff887260d70eccdaeb1e4a2b6ab71a0af6fcfad4161da250' "$engine"
legacy() {
	sed -i '/aw_arp_scan/d' "$lists/mptun-core.list"
	rm "$root/rom$job"
	digest=$(sha256sum <"$part")
	engine=$work/synthetic-engine
	sed "s/^LEGACY_AW_SHA256=.*/LEGACY_AW_SHA256=${digest%% *}/" "$original_engine" >"$engine"
}
# Start each firmware change with an unbound fixture so a binding cannot block boot reapply.
unbound() {
	fixture "$1"
	sed -i '/bindtime/d; /option token/d' "$root/etc/config/gl-cloud" "$root/rom/etc/config/gl-cloud"
	state=$root/etc/gl-fygc-helper
}
one_retirement() {
	# shellcheck disable=SC2016
	check awk -v job="$job" '$2==job {n++; kind=$1} END {exit !(n==1 && kind=="X")}' "$state/manifest"
	check cmp -s "$state/saved$job" "$work/pinned"
}
for pm in opkg apk; do
	for defect in clean copy-dir copy-empty copy-prefix copy-zeroed copy-long copy-hard copy-link copy-perms copy-final copy-foreign copy-extra copy-mode pending parked interrupted interrupted-table interrupted-live interrupted-backup stop-failed changed claimed rom-claimed altered duplicate alias unsafe unrelated truncated multiline absent conflict; do
		unbound "isolate-$defect"
		legacy
		engine=$original_engine
		cp "$part" "$work/unknown"
		archive=$root/etc/gl-fygc-scan
		case "$defect" in
		copy-*)
			mkdir -m 700 "$archive"
			copy=$archive/aw_arp_scan.${digest%% *}.part
			case "$defect" in
			copy-dir) ;;
			copy-extra) touch "$archive/.other" ;;
			copy-empty) touch "$copy"; chmod 600 "$copy" ;;
			copy-prefix) head -c 8 "$part" >"$copy"; chmod 600 "$copy" ;;
			copy-zeroed) dd if=/dev/zero bs=8 count=1 of="$copy" 2>/dev/null; chmod 600 "$copy" ;;
			copy-long) cp "$part" "$copy"; echo more >>"$copy"; chmod 600 "$copy" ;;
			copy-hard) ln "$work/unknown" "$copy"; chmod 600 "$copy" ;;
			copy-link) ln -s "$work/unknown" "$copy" ;;
			copy-perms) chmod 755 "$archive"; touch "$copy"; chmod 600 "$copy" ;;
			copy-final) head -c 8 "$part" >"$archive/aw_arp_scan"; chmod 600 "$archive/aw_arp_scan" ;;
			copy-foreign) echo foreign >"$archive/foreign.part"; chmod 600 "$archive/foreign.part" ;;
			copy-mode) head -c 8 "$part" >"$copy"; chmod 644 "$copy" ;;
			esac ;;
		pending|parked|interrupted*)
			mkdir -m 700 "$archive"
			cp "$part" "$archive/aw_arp_scan"; chmod 600 "$archive/aw_arp_scan"
			mv "$part" "$held"
			if [ "$defect" != pending ]; then cp "$work/clean" "$tab"; fi
			# Power loss between unlinking the held copy and the persistent file.
			case "$defect" in interrupted*) rm "$held" ;; esac
			case "$defect" in
			interrupted-table) echo '# changed' >>"$tab" ;;
			interrupted-live) cp "$work/original" "$tab" ;;
			interrupted-backup) echo '# changed' >>"$archive/aw_arp_scan" ;;
			esac ;;
		stop-failed)
			echo '{"gl-cloud":{"instances":{"instance1":{"running":true}}}}' >"$root/tmp/procd-gl-cloud"
			echo 'exit 1' >>"$root/etc/init.d/gl-cloud"
			cp -p "$root/etc/init.d/gl-cloud" "$root/rom/etc/init.d/gl-cloud" ;;
		claimed) echo "$job" >"$lists/other.list" ;;
		rom-claimed) echo "$job" >"$root/rom${lists#"$root"}/other.list" ;;
		altered) echo '# changed' >>"$tab" ;;
		duplicate) cp "$part" "$parts/extra"; cat "$parts"/* >"$tab" ;;
		alias) ln "$root$job" "$root/alias" ;;
		unsafe) chmod 777 "$parts" ;;
		unrelated) printf 'MAILTO=other\n' >"$part"; cp "$part" "$root$job"; cat "$parts"/* >"$tab" ;;
		truncated) printf 'no newline' >"$parts/alpha"; cat "$parts"/* >"$tab" ;;
		multiline) cat "$work/unknown" >>"$part"; cp "$part" "$root$job"; cat "$parts"/* >"$tab" ;;
		absent) rm "$part"; cp "$work/clean" "$tab" ;;
		conflict) mkdir -m 700 "$archive"; echo conflict >"$archive/aw_arp_scan"; chmod 600 "$archive/aw_arp_scan" ;;
		esac
		unchanged 2 isolate-scan
		export FYGC_CORE_ONLY=1
		if [ "$defect" = clean ]; then
			chmod 775 "$root/etc" "$root/rom/etc"
			run 0 prepare --confirm-0755
			check cmp -s "$tab" "$work/original"
			check test ! -e "$archive"
		fi
		case "$defect" in
		clean|copy-dir|copy-prefix|copy-empty|copy-zeroed|pending|parked|interrupted|stop-failed|changed)
			unchanged 0 status
			if [ "$defect" = interrupted ]; then check grep -qxF 'scan backup retained' "$work/out"; fi
			if [ "$defect" = copy-prefix ]; then check test "$(grep -c '^scan backup ' "$work/out")" = 0; fi
			unchanged 21 remove
			check test "$(tail -n 1 "$work/out")" = "scan ${digest%% *}"
			unchanged 18 isolate-scan
			export FYGC_SCAN_SHA256="${digest%% *}"
			if [ "$defect" = changed ]; then
				sed -i 's/target/changed/' "$part"; cp "$part" "$root$job"; cat "$parts"/* >"$tab"
				unchanged 18 isolate-scan
				check test "$(grep -cxF 'scan isolated' "$work/out")" = 0
			else
				if [ "$defect" = stop-failed ]; then
					run 4 isolate-scan
					check grep -qxF 'check runtime refuse gl-cloud' "$work/out"
				else run 0 isolate-scan; fi
				check test "$(grep -cxF 'scan isolated' "$work/out")" = 1
				unchanged 0 status
				check grep -qxF 'scan backup retired' "$work/out"
				check test ! -e "$archive/aw_arp_scan.${digest%% *}.part"
				check test ! -e "$part"
				check test ! -e "$held"
				check test ! -e "$root$job"
				check cmp -s "$tab" "$work/clean"
				check cmp -s "$archive/aw_arp_scan" "$work/unknown"
				check test "$(stat -c %a "$archive/aw_arp_scan")" = 600
				check test "$(stat -c %a "$archive")" = 700
				if [ "$defect" = stop-failed ]; then
					check test -f "$root/usr/bin/gl-cloud"
					unset FYGC_CORE_ONLY FYGC_SCAN_SHA256
					continue
				fi
				run 0 verify
				run 0 restore
				check test ! -e "$root$job"
				check cmp -s "$tab" "$work/clean"
				check cmp -s "$archive/aw_arp_scan" "$work/unknown"
			fi ;;
		*)
			unchanged 18 remove
			export FYGC_SCAN_SHA256="${digest%% *}"
			unchanged 18 isolate-scan ;;
		esac
		unset FYGC_CORE_ONLY FYGC_SCAN_SHA256
	done
	for defect in valid sole changed runtime table duplicate permissions link claimed listlink absent interrupted; do
		fixture retained-$defect
		legacy
		case "$defect" in
		sole)
			rm "$parts/alpha" "$parts/omega"; cp "$part" "$tab"; : >"$work/clean"
			# Firmware dropped the tunnel package but retained its UCI file.
			for tree in "$root" "$root/rom"; do
				rm "$tree/usr/bin/mptun" "$tree/etc/init.d/mptun" "$tree/etc/rc.d/S89mptun"
				rm "$tree${lists#"$root"}/mptun-core.list" "$tree${lists#"$root"}/aw-s2s.list"
			done
			rm "$root/rom/etc/config/mptun"
			printf '# CRON-CANARY-preserve\n' >>"$root/etc/config/mptun"
			cp "$root/etc/config/mptun" "$work/shared"
			;;
		changed) echo 'CRON-CANARY-edit' >>"$root$job"; cp "$root$job" "$part"; cat "$parts"/* >"$tab" ;;
		runtime) echo 'CRON-CANARY-edit' >>"$part"; cat "$parts"/* >"$tab" ;;
		table) echo 'CRON-CANARY-edit' >>"$tab" ;;
		duplicate) cp "$part" "$parts/other"; cat "$parts"/* >"$tab" ;;
		permissions) chmod 775 "$root${job%/*}" ;;
		link) ln "$root$job" "$root/alias" ;;
		listlink) ln -s other "$lists/unknown.list" ;;
		claimed) echo "$job" >>"$lists/other.list" ;;
		absent) rm "$part"; cp "$work/clean" "$tab" ;;
		esac
		chmod 775 "$root/etc" "$root/rom/etc"
		case "$defect" in
		valid|sole|interrupted) ;;
		*)
			unchanged 3 prepare --dry-run
			check grep -q 'cannot verify GL schedule' "$work/err"
			export FYGC_CORE_ONLY=1
			unchanged 18 prepare --confirm-0755
			unset FYGC_CORE_ONLY
			chmod 755 "$root/etc"
			unchanged 3 remove --yes
			export FYGC_CORE_ONLY=1
			unchanged 18 remove --yes
			unset FYGC_CORE_ONLY
			continue ;;
		esac
		unchanged 0 prepare --dry-run
		run 0 prepare --confirm-0755
		unchanged 0 remove --yes --dry-run
		check grep -q 'retire legacy' "$work/out"
		run 0 remove --yes
		saved=$root/etc/gl-fygc-helper/saved$job
		check test "$(stat -c %a "$saved")" = 600
		if [ "$defect" = interrupted ]; then
			cp "$saved" "$root$job"; chmod 755 "$root$job"
			cp -p "$root$job" "$held"; cp "$work/original" "$tab"
			run 1 verify
			run 0 reapply
		fi
		check test ! -e "$part"
		check test ! -e "$held"
		check test ! -e "$root$job"
		check cmp -s "$tab" "$work/clean"
		run 0 verify
		if [ "$defect" = valid ]; then
			cat "$saved" >>"$tab"
			unchanged 1 verify
			unchanged 3 restore --dry-run
			unchanged 3 restore
			export FYGC_CORE_ONLY=1
			unchanged 18 restore
			unset FYGC_CORE_ONLY
			cp "$work/clean" "$tab"
		fi
		run 0 remove --yes
		unchanged 0 restore --dry-run
		run 0 restore
		check grep -qxF "retired $job" "$work/out"
		if [ "$defect" = sole ]; then check cmp -s "$work/shared" "$root/etc/config/mptun"; fi
		check test ! -e "$root$job"
		check test ! -e "$part"
		check cmp -s "$tab" "$work/clean"
	done

	# Interrupt the actual retirement path at four distinct filesystem states.
	for cut in stage parked held root; do
		unbound cut-$cut
		legacy
		cp "$part" "$work/pinned"
		# shellcheck disable=SC2016
		case "$cut" in
		stage) anchor='hide_file "$AW" extra stage' ;;
		parked) anchor='if [ "$legacy_job" = 2 ]; then' ;;
		held) anchor='[ "$(cron_state)" = parked ] && rm -f "$HELD_AW"' ;;
		root) anchor='[ "$(cron_state)" = absent ] && legacy_aw && rm -f "$ROOT$AW"' ;;
		esac
		awk -v anchor="$anchor" -v cut="$cut" '
			cut=="parked" && $0==anchor {print "exit 77"; hits++}
			{print}
			cut!="parked" && index($0,anchor) {print "exit 77"; hits++}
			END {exit (hits!=1)}' "$engine" >"$work/interrupted"
		engine=$work/interrupted
		run 77 remove --yes
		engine=$work/synthetic-engine
		check grep -qxF phase=removing "$state/state"
		one_retirement
		if [ "$cut" = parked ]; then check cmp -s "$work/pinned" "$held"
		else check test ! -e "$held"; fi
		if [ "$cut" = stage ]; then
			check cmp -s "$tab" "$work/original"
			check cmp -s "$part" "$work/pinned"
			check cmp -s "$root$job" "$work/pinned"
			echo CRON-CANARY-edit >>"$root$job"
			unchanged 3 restore
			cp -p "$part" "$root$job"
			unchanged 0 restore --dry-run
			run 0 restore
			check cmp -s "$root$job" "$work/pinned"
			check cmp -s "$part" "$work/pinned"
			check cmp -s "$tab" "$work/original"
		else
			check test ! -e "$part"
			check cmp -s "$tab" "$work/clean"
			if [ "$cut" != root ]; then
				check cmp -s "$root$job" "$work/pinned"
				cp -a "$root" "$root-retry"
				echo CRON-CANARY-edit >>"$tab"
				unchanged 3 restore
				export FYGC_CORE_ONLY=1
				unchanged 18 restore --dry-run
				unset FYGC_CORE_ONLY
				cp "$work/clean" "$tab"
				unchanged 0 restore --dry-run
				# Force a race after mutation. Use the dashboard error mapping
				# only here because recovery from "removing" is CLI-only.
				# shellcheck disable=SC2016
				awk '
					{ print }
					/if \[ "\$finish_legacy" = 1 \]; then/ {
						print "FYGC_CORE_ONLY=1"
						print "echo CRON-CANARY-edit >>\"$ROOT/tmp/gl_crontabs/root\""
						hits++
					}
					END {exit (hits!=1)}' "$engine" >"$work/changed-table"
				engine=$work/changed-table
				run 3 restore
				check grep -qxF phase=restoring "$state/state"
				check grep -q 'cannot retire .* GL job during restore' "$work/err"
				check cmp -s "$root$job" "$work/pinned"
				engine=$work/synthetic-engine
				cp "$work/clean" "$tab"
				run 0 restore
				check test ! -e "$root$job"
				check test ! -e "$held"
				check test ! -e "$state"
				check cmp -s "$tab" "$work/clean"
				root=$root-retry
				state=$root/etc/gl-fygc-helper
				tab=$root/tmp/gl_crontabs/root
			else check test ! -e "$root$job"; fi
			run 0 remove --yes
			one_retirement
			run 0 verify
			run 0 restore
			check test ! -e "$root$job"
			check cmp -s "$tab" "$work/clean"
		fi
		check test ! -e "$state"
	done

	# A late timer copy is removable only if its bytes, mode, ownership
	# and complete table still agree with the retired X and other jobs.
	unbound late
	legacy
	cp "$part" "$work/pinned"
	run 0 remove --yes
	cp -p "$work/pinned" "$part"
	cp "$work/original" "$tab"
	echo CRON-CANARY-edit >>"$part"
	unchanged 3 remove --yes
	cp -p "$work/pinned" "$part"
	echo "$job" >"$lists/foreign.list"
	unchanged 3 remove --yes
	rm "$lists/foreign.list"
	unchanged 1 verify
	run 0 reapply
	one_retirement
	check test ! -e "$held"
	check test ! -e "$part"
	check cmp -s "$tab" "$work/clean"
	cp -p "$work/pinned" "$held"
	unchanged 1 verify
	run 0 reapply
	check test ! -e "$held"
	one_retirement
	run 0 verify
	run 0 restore
	check test ! -e "$root$job"
	check cmp -s "$tab" "$work/clean"

	# Carry a completed removal that never saw a scan into a boot before gl_timer.
	unbound no-scan
	legacy
	rm "$root$job" "$part"
	cp "$work/clean" "$tab"
	run 0 remove --yes
	previous=$state
	unbound early-boot
	legacy
	cp -a "$previous" "$state"
	rm "$tab"
	unchanged 3 reapply
	mv "$dir" "$root/tmp/late"
	run 0 reapply
	one_retirement
	check test ! -e "$root$job"
	check test ! -e "$dir"
	run 0 verify

	# The scan returns as a package file with new bytes. Only the new ROM can restore it.
	previous=$state
	unbound returning
	printf '*/7 * * * * /dummy/CRON-CANARY-returning\n' >"$root$job"
	cp -p "$root$job" "$root/rom$job"
	cp -p "$root$job" "$part"
	cat "$parts"/* >"$tab"
	cp "$tab" "$work/original"
	cp -a "$previous" "$state"
	run 0 reapply
	one_retirement
	removed
	run 0 remove --yes
	one_retirement
	unchanged 0 status
	check grep -qxF 'state removed' "$work/out"
	restored

	# A previously shipped scan disappears entirely. An unrelated exact table is safe,
	# but neither an orphan line nor a renamed fragment containing the old job is safe.
	unbound shipped
	run 0 remove --yes
	previous=$state
	unbound dropped
	legacy
	rm "$root$job" "$part"
	cp "$work/clean" "$tab"
	cp -a "$previous" "$state"
	run 0 reapply
	check test ! -e "$state/saved$job"
	cat "$work/pinned" >>"$tab"
	unchanged refuse restore
	cp "$work/pinned" "$parts/renamed"
	cat "$parts"/* >"$tab"
	unchanged refuse restore
	rm "$parts/renamed"
	cp "$work/clean" "$tab"
	export FYGC_CORE_ONLY=1
	unchanged 0 restore --dry-run
	run 0 restore
	unset FYGC_CORE_ONLY
	check test ! -e "$state"
	check test ! -e "$root$job"
	check test ! -e "$part"
	check cmp -s "$tab" "$work/clean"
	check cmp -s "$root/usr/bin/gl-cloud" "$root/rom/usr/bin/gl-cloud"

	engine=$original_engine
	fixture roundtrip
	unchanged 0 remove --yes --dry-run
	check grep -qxF 'WOULD cron aw_arp_scan removed' "$work/out"
	run 0 remove --yes
	check grep -qxF 'cron aw_arp_scan removed' "$work/out"
	removed
	run 0 remove --yes
	removed
	restored

	for command in remove reapply; do
		fixture legacy-$command
		run 0 remove --yes
		# Recreate the exact runtime state left by an older removal.
		rm "$held"
		cp -p "$root/rom$job" "$part"
		cp -p "$work/original" "$tab"
		unchanged 0 status
		check grep -qxF 'state partial' "$work/out"
		unchanged 1 verify
		check grep -qxF 'FOUND cron aw_arp_scan' "$work/out"
		unchanged 0 remove --yes --dry-run
		check grep -qxF 'WOULD cron aw_arp_scan removed' "$work/out"
		run 0 "$command"
		removed
		restored
	done

	for recovery in remove restore; do
		fixture interrupted-$recovery
		run 0 remove --yes
		# A legacy cleanup stopped between parking the fragment and publishing root.
		cp -p "$work/original" "$tab"
		unchanged 1 verify
		check grep -qxF 'FOUND cron aw_arp_scan' "$work/out"
		if [ "$recovery" = remove ]; then
			unchanged 0 remove --yes --dry-run
			check grep -qxF 'WOULD cron aw_arp_scan removed' "$work/out"
			run 0 remove --yes
			removed
		fi
		restored
	done

	fixture reboot
	run 0 remove --yes
	rm "$held"
	restored

	for defect in edited duplicate writable symlink; do
		fixture reboot-$defect
		run 0 remove --yes
		rm "$held"
		case "$defect" in
		edited) cat "$root/rom$job" >>"$tab" ;;
		duplicate) cp "$root/rom$job" "$parts/extra"; cat "$parts"/* >"$tab" ;;
		writable) chmod 777 "$parts" ;;
		symlink) mv "$tab" "$root/other"; ln -s "$root/other" "$tab" ;;
		esac
		unchanged refuse restore --dry-run
		unchanged refuse restore
	done

	for timer in idle active disabled unlinked modified failed; do
		fixture timer-$timer
		rm "$parts/alpha" "$parts/omega"
		cp "$part" "$tab"
		cp "$tab" "$work/original"
		run 0 remove --yes
		rm "$held"
		check test ! -s "$tab"
		init=$root/etc/init.d/gl_timer
		cat >"$init" <<'END'
#!/bin/sh
[ "$1" = start ] || exit 1
echo start >>"$FYGC_ROOT/tmp/starts"
[ ! -f "$FYGC_ROOT/tmp/fail" ] || exit 1
# GL copies the fragment again and regenerates the table under the
# caller's umask. Model the target BusyBox behavior even on GNU hosts.
dir=$FYGC_ROOT/tmp/gl_crontabs
job=crontabs.d/aw_arp_scan
rm "$dir/$job" "$dir/root"
cp "$FYGC_ROOT/etc/gl_crontabs/$job" "$dir/$job"
cat "$dir/$job" >"$dir/root"
cp "$FYGC_ROOT/tmp/active" "$FYGC_ROOT/tmp/procd-gl_timer"
END
		chmod 775 "$init"
		cp -p "$init" "$root/rom/etc/init.d/gl_timer"
		echo '{"gl_timer":{"instances":{"timer":{"running":true}}}}' >"$root/tmp/active"
		ln -s ../init.d/gl_timer "$root/etc/rc.d/S50gl_timer"
		enable=1
		case "$timer" in
		active) cp "$root/tmp/active" "$root/tmp/procd-gl_timer" ;;
		disabled) enable=0 ;;
		unlinked) rm "$root/etc/rc.d/S50gl_timer" ;;
		modified) echo '#' >>"$init" ;;
		failed) touch "$root/tmp/fail" ;;
		esac
		printf "config global 'global'\n option enable '%s'\n" "$enable" >"$root/etc/config/gl_timer"
		case "$timer" in
		modified) unchanged refuse restore; continue ;;
		failed)
			run refuse restore
			check cmp -s "$tab" "$work/original"
			rm "$root/tmp/fail"
			run 0 restore
			check test "$(wc -l <"$root/tmp/starts")" = 2
			continue ;;
		esac
		restored
		if [ "$timer" = idle ]; then check test "$(cat "$root/tmp/starts")" = start
		else check test ! -e "$root/tmp/starts"; fi
	done

	fixture edited-after-cleanup
	run 0 remove --yes
	echo 'CRON-CANARY-owner-edit' >>"$tab"
	unchanged refuse restore --dry-run
	unchanged refuse restore

	fixture absent
	run 0 remove --yes
	check test ! -e "$dir"
	run 0 restore
	check test ! -e "$dir"

	for cause in changed unmatched duplicate part-link tab-link part-hard tab-hard writable-dir writable-file; do
		fixture "$cause"
		case "$cause" in
		changed) echo 'CRON-CANARY-modified' >>"$part"; cat "$parts"/* >"$tab" ;;
		unmatched) echo 'CRON-CANARY-extra' >>"$tab" ;;
		duplicate) cp -p "$part" "$parts/duplicate"; cat "$parts"/* >"$tab" ;;
		part-link) mv "$part" "$root/other"; ln -s "$root/other" "$part" ;;
		tab-link) mv "$tab" "$root/other"; ln -s "$root/other" "$tab" ;;
		part-hard) ln "$part" "$root/other" ;;
		tab-hard) ln "$tab" "$root/other" ;;
		writable-dir) chmod 777 "$parts" ;;
		writable-file) chmod 666 "$tab" ;;
		esac
		unchanged refuse remove --yes --dry-run
		unchanged refuse remove --yes
	done
done
printf '%s: %s cron checks passed\n' "$shell" "$n"
