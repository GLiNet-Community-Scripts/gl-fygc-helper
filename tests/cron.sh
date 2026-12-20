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
	*) check test "$code" = "$want" ;;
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
for pm in opkg apk; do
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
