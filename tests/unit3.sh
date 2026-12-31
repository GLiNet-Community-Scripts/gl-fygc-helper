#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Run in a bwrap PID namespace with tests/tmp mounted as a private tmpfs.
set -eu
umask 022
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) echo 'requires bwrap PID namespace' >&2; exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/retention.XXXXXX")
PATH="$repo/tests/stubs:$PATH"
export PATH
engine=$repo/src/scripts/gl-fygc-helper
version=$(sed -n 's/^VERSION="\([0-9.]*\)"$/\1/p' "$engine")
test -n "$version"
notice='After a Keep Settings upgrade, FYGC may remove group write access from /etc only (0775 to 0755) while GoodCloud is removed. Restoring GoodCloud leaves 0755 in place.'
keep=lib/upgrade/keep.d/gl-fygc-helper
state=etc/gl-fygc-helper
n=0
label=setup
check() {
	if "$@"; then n=$((n+1))
	else printf 'FAIL %s (check %s, %s)\n' "$label" "$((n+1))" "$1" >&2; exit 1; fi
}
run() {
	want=$1; shift
	code=0
	# The two supported shell commands are selected above.
	# shellcheck disable=SC2086
	if [ "${CAPTURE_PIPE:-0}" = 1 ]; then
		# Record the actual S11 pipe before exec, independent of fd number.
		# The child shell expands its own pid and arguments.
		# shellcheck disable=SC2016
		outcome=$(FYGC_ROOT="$root" $shell -c '
			pipe=$(readlink /proc/$$/fd/1) || exit 90
			echo "$pipe" >"$FYGC_ROOT/tmp/boot-pipe" || exit 90
			exec "$@"
		' probe $shell "$engine" "$@" 2>"$work/err") || code=$?
		printf '%s\n' "$outcome" >"$work/out"
	else
		FYGC_ROOT="$root" $shell "$engine" "$@" >"$work/out" 2>"$work/err" || code=$?
	fi
	check test "$code" = "$want"
	if grep -qE 'SECRET-CANARY-7731|1700000000|owner-copy-test' "$work/out" "$work/err"; then
		echo 'config value in engine output' >&2; exit 1
	fi
}
fixture() {
	root=$work/$pm-$1
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" "$2"
	lists=$root/usr/lib/opkg/info
	db=$root/usr/lib/opkg/status
	if [ "$pm" = apk ]; then lists=$root/lib/apk/packages; db=$root/lib/apk/db/installed; fi
}
stock_defaults() {
	for dir in "$root" "$root/rom"; do
		p=$dir/etc/config/gl-cloud
		printf "config cloud 'cloud'\n\toption enable '1'\n" >"$p"
	done
}
install_files() {
	mkdir -p "$root/lib/upgrade/keep.d" "$root/usr/bin"
	cp -p "$engine" "$root/usr/bin/gl-fygc-helper"
	cp -p "$repo/src/scripts/fygc-verify" "$root/usr/bin/fygc-verify"
	cp -p "$repo/src/init.d/gl-fygc-helper" "$root/etc/init.d/"
	cp -P "$repo/src/rc.d/S11gl-fygc-helper" "$root/etc/rc.d/"
	cp "$repo/src/upgrade/keep.d/gl-fygc-helper" "$root/$keep"
}
archive() (
	cd "$root"
	# Compare independently against the intended paths before accepting the supplied keep list.
	printf '%s\n' /usr/bin/gl-fygc-helper /usr/bin/fygc-verify /etc/init.d/gl-fygc-helper /etc/rc.d/S11gl-fygc-helper \
		"/$keep" "/$state/" /etc/gl-fygc-updates /etc/gl-fygc-cache/ | sort >"$work/expected"
	sort "$keep" >"$work/actual"
	cmp -s "$work/actual" "$work/expected" || exit 1
	while IFS= read -r path; do
		path=${path#/}
		case "$path" in
		etc/gl-fygc-updates) if [ -f "$path" ]; then printf '%s\n' "$path"; fi ;;
		*/) if [ ! -d "${path%/}" ]; then continue; fi; find "${path%/}" \( -type f -o -type l \) -print ;;
		*) printf '%s\n' "$path" ;;
		esac
	done <"$keep" >"$work/files"
	tar --no-recursion -cf "$1" -T "$work/files"
	tar tf "$1" >"$work/entries"
	if grep -qE '/$' "$work/entries"; then exit 1; fi
)
unpack() (
	umask 022
	cd "$root"
	tar xf "$1"
)
snapshot() (
	cd "$root"
	find . -printf '%p %m %y %l %T@\n' | sort
	find . -type f -exec cksum {} + | sort
)
unchanged() {
	snapshot >"$work/before"
	run "$@"
	snapshot >"$work/after"
	check cmp -s "$work/before" "$work/after"
}
repair_only() {
	snapshot >"$work/before"
	sed 's|^\./etc 775 d |./etc 755 d |' "$work/before" >"$work/expected"
	run 7 reapply
	snapshot >"$work/after"
	check cmp -s "$work/expected" "$work/after"
	check test "$(stat -c %a "$root/etc")" = 755
	check test "$(stat -c %a "$root/$state")" = 755
}
# Keep probe counters outside the fixture so unchanged also catches journal rewrites.
mkdir "$work/probe-bin"
cat >"$work/probe-bin/ubus" <<'PROBE'
#!/bin/sh
set -eu
echo call >>"$PROBE_LOG"
case "$(wc -l <"$PROBE_LOG"):$PROBE_CASE" in
1:*|11:twice) exit 1 ;;
esac
exec "$PROBE_STUB" "$@"
PROBE
chmod 755 "$work/probe-bin/ubus"
for pm in opkg apk; do
	label="$pm clean reapply after intermittent service queries"
	fixture probe stock
	run 0 remove --yes
	normal_path=$PATH
	PATH=$work/probe-bin:$PATH
	export PROBE_LOG="$work/probe-count" PROBE_STUB="$repo/tests/stubs/ubus" PROBE_CASE
	for PROBE_CASE in once twice; do
		label="$pm clean reapply $PROBE_CASE"
		: >"$PROBE_LOG"
		unchanged 8 reapply
		check test ! -s "$work/out"
		# One pass over the five core services. No same-invocation removal.
		check test "$(wc -l <"$PROBE_LOG")" -eq 5
	done
	label="$pm standalone verify reports an unresolved query"
	: >"$PROBE_LOG"
	unchanged 1 verify
	check grep -qxF 'FOUND runtime mptun' "$work/out"
	label="$pm confirmed activity takes priority over transient failure"
	echo '{"gl-alarm":{"instances":{"one":{"running":true}}}}' >"$root/tmp/procd-gl-alarm"
	: >"$PROBE_LOG"
	unchanged 4 reapply
	rm "$root/tmp/procd-gl-alarm"
	PATH=$normal_path
	unset PROBE_LOG PROBE_STUB PROBE_CASE
	label="$pm healthy retry needs no removal"
	unchanged 0 reapply
	check test ! -s "$work/out"

	# Older stock firmware already has 0755. The next image can change to
	# 0775 even though there was no permission preparation on the source.
	label="$pm stock 0755 to 0775"
	fixture stock755 stock
	stock_defaults
	install_files
	chmod 755 "$root/etc" "$root/rom/etc"
	unchanged 0 remove --dry-run
	check grep -qxF "$notice" "$work/out"
	run 0 remove --yes
	check grep -qxF "$notice" "$work/out"
	check grep -qxF parent=0755 "$root/$state/state"
	archive "$work/stock755.tar"
	fixture stock775 stock
	stock_defaults
	unpack "$work/stock755.tar"
	chmod 775 "$root/etc" "$root/rom/etc"
	unchanged 6 reapply
	gzip -c "$work/stock755.tar" >"$root/sysupgrade.tgz"
	repair_only
	run 0 reapply
	check grep -qxF reapplied "$work/out"
	unchanged 0 verify
	run 0 restore

	label="$pm keep-settings guard"
	fixture guard-source stock
	stock_defaults
	install_files
	chmod 755 "$root/etc"
	chmod 775 "$root/rom/etc"
	unchanged 0 remove --dry-run
	run 0 remove
	check grep -qxF "engine=$version" "$root/$state/state"
	check grep -qxF parent=0755 "$root/$state/state"
	archive "$work/guard.tar"
	for trial in repair open-state missing wrong-rom unsafe corrupt changed-state bound lock archive-link archive-writable mesh dependent duplicate; do
		label="$pm guard $trial"
		variant=stock
		case "$trial" in mesh|dependent) variant=$trial ;; esac
		fixture "guard-$trial" "$variant"
		if [ "$trial" != bound ]; then stock_defaults; fi
		unpack "$work/guard.tar"
		chmod 775 "$root/etc" "$root/rom/etc"
		gzip -c "$work/guard.tar" >"$root/sysupgrade.tgz"
		chmod 600 "$root/sysupgrade.tgz"
		want=6
		case "$trial" in
		repair|mesh)
			repair_only
			check test ! -e "$root/tmp/fygc-calls"
			run 0 reapply
			check grep -qx reapplied "$work/out"
			check test ! -e "$root/tmp/fygc-calls"
			run 0 verify
			unchanged 0 reapply
			run 0 restore
			check test ! -e "$root/$state"
			unchanged 0 reapply
			continue ;;
		missing) rm "$root/sysupgrade.tgz" ;;
		wrong-rom) chmod 755 "$root/rom/etc" ;;
		unsafe) chmod 777 "$root/etc"; want=3 ;;
		corrupt) printf x >>"$root/$state/saved/etc/config/gl-cloud"; want=3 ;;
		changed-state|open-state)
			# Metadata refusal must precede the retryable archive mismatch.
			sed -i 's/^firmware=.*/firmware=9.9.8/' "$root/$state/state"
			if [ "$trial" = open-state ]; then chmod 644 "$root/$state/state"; want=3; fi ;;
		archive-link) mv "$root/sysupgrade.tgz" "$root/other"; ln -s other "$root/sysupgrade.tgz" ;;
		archive-writable) chmod 666 "$root/sysupgrade.tgz" ;;
		duplicate) (cd "$root" && tar -czf sysupgrade.tgz "$state/state" "$state/state") ;;
		bound) want=5 ;;
		dependent) want=4 ;;
		lock) exec 9<"$root/etc"; flock -n 9; want=9 ;;
		esac
		unchanged "$want" reapply
		if [ "$trial" = lock ]; then exec 9<&-; fi
	done
	# A second upgrade can catch a sealed removal checkpoint. Capture
	# the actual published state before any subsequent edits.
	label="$pm sealed intermediate"
	fixture mid-source stock
	stock_defaults
	unpack "$work/guard.tar"
	chmod 775 "$root/rom/etc"
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" $shell -c '
		mv() {
			command mv "$@" || return 1
			case "$2" in */gl-fygc-helper/state)
				if grep -qxF phase=removing "$2" && grep -q ^sha256= "$2"; then kill -TERM "$$"; fi ;;
			esac
		}
		. "$0"
	' "$engine" reapply >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = 143
	archive "$work/mid.tar"
	# Interrupt the next edit before its unsealed intent replaces the
	# sealed removing record. A new package member forces an edit.
	for dir in "$root" "$root/rom"; do
		echo 'new content' >"$dir/usr/bin/new-cloud-file"
	done
	echo '/usr/bin/new-cloud-file' >>"$lists/gl-sdk4-cloud.list"
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" $shell -c '
		mv() {
			case "$2" in */gl-fygc-helper/state)
				if grep -qx phase=removing "$1" && ! grep -q ^sha256= "$1"; then exit 73; fi ;;
			esac
			command mv "$@"
		}
		. "$0"
	' "$engine" reapply >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = 73
	check grep -q ^sha256= "$root/$state/state"
	unchanged 3 reapply
	check grep -qx 'archive guard temporary' "$work/out"
	FYGC_CORE_ONLY=1 unchanged 0 status
	check grep -qx 'fygc removing' "$work/out"
	check grep -qx 'state partial' "$work/out"
	resume=$(sed -n 's/^can resume-removal //p' "$work/out")
	check test "${#resume}" = 64
	check grep -q '^can rollback-removal ' "$work/out"
	FYGC_CORE_ONLY=1 FYGC_REVIEW="$resume" run 0 resume-removal
	check test -z "${FYGC_REVIEW:-}${FYGC_CORE_ONLY:-}"
	check grep -qx 'verify clean' "$work/out"
	set -- "$root/$state"/state.tmp.*
	check test ! -e "$1"
	unchanged 0 verify
	for way in boot cli; do
		label="$pm sealed checkpoint $way"
		fixture "mid-$way" stock
		stock_defaults
		unpack "$work/mid.tar"
		chmod 775 "$root/etc" "$root/rom/etc"
		unchanged 6 reapply
		if [ "$way" = boot ]; then
			gzip -c "$work/mid.tar" >"$root/sysupgrade.tgz"
			repair_only
		else
			run 0 prepare --recover-0755
		fi
		run 0 reapply
		check grep -qxF reapplied "$work/out"
		unchanged 0 verify
		run 0 restore
	done
	# Recreate a 0.2.0 development journal with the optional parent field and empty payload.
	label="$pm prior engine journal"
	fixture previous none
	st=$root/$state
	mkdir -m 700 "$st" "$st/saved"
	: >"$st/manifest"
	: >"$st/modes"
	for sample in removed restoring combined; do
		phase=$sample; options=core
		if [ "$sample" = combined ]; then phase=removed; options=core+ddns; fi
		printf 'parent=0755\nphase=%s\nengine=0.2.0\nfirmware=9.9.9\noptions=%s\n' "$phase" "$options" >"$work/fields"
		sum=$({ cat "$work/fields"; sha256sum <"$st/manifest"; sha256sum <"$st/modes"; } | sha256sum)
		printf 'format=2\nsha256=%s\n' "${sum%% *}" >"$work/$sample"
		cat "$work/fields" >>"$work/$sample"
	done
	# Even a correctly sealed combined journal must remain intact for its original helper.
	cp "$work/combined" "$st/state"
	chmod 600 "$st/state" "$st/manifest" "$st/modes"
	for action in status verify remove restore reapply; do
		unchanged 3 "$action"
	done
	cp "$work/removed" "$st/state"
	unchanged 0 reapply
	# Simulate the next engine without relying on a source version bump. A complete
	# sealed checkpoint from a released writer may be discarded at boot. A partial
	# checkpoint, a restore intent or an unknown writer must not pass that gate.
	# begin_edit writes the fields without a seal before changing the journal.
	temp=$st/state.tmp.123
	sed '/^format=/d; /^sha256=/d; s/^phase=.*/phase=removing/' "$st/state" >"$temp"
	chmod 600 "$temp"
	unchanged 3 reapply
	FYGC_CORE_ONLY=1 unchanged 0 status
	check grep -qx 'checkpoint pending' "$work/out"
	rm "$temp"
	current=$engine
	sed 's/^VERSION="[0-9.]*"$/VERSION="9.8.7"/' "$current" >"$work/candidate"
	engine=$work/candidate
	check grep -qxF 'VERSION="9.8.7"' "$engine"
	for writer in 1.0.0 1.0.1 1.0.2 1.0.3 1.0.30; do
		label="$pm prior temporary $writer"
		temp=$st/state.tmp.123
		for phase in restoring removed; do
			printf 'parent=0755\nphase=%s\nengine=%s\nfirmware=9.9.9\noptions=core\n' "$phase" "$writer" >"$work/fields"
			sum=$({ cat "$work/fields"; sha256sum <"$st/manifest"; sha256sum <"$st/modes"; } | sha256sum)
			printf 'format=2\nsha256=%s\n' "${sum%% *}" >"$temp"
			cat "$work/fields" >>"$temp"
			chmod 600 "$temp"
			if [ "$writer" = 1.0.30 ]; then
				unchanged 3 reapply
				unchanged 1 restore --dry-run
				rm "$temp"
			elif [ "$phase" = restoring ]; then
				unchanged 3 reapply
				unchanged 0 restore --dry-run
			else
				cp "$temp" "$work/complete"
				sed -i '$d' "$temp"
				unchanged 3 reapply
				check grep -qx 'archive guard temporary' "$work/out"
				FYGC_CORE_ONLY=1 unchanged 0 status
				check grep -qx 'checkpoint pending' "$work/out"
				cp "$work/complete" "$temp"
				run 0 reapply
				check test ! -e "$temp"
				check cmp -s "$work/removed" "$st/state"
			fi
		done
	done
	engine=$current
	cp "$work/restoring" "$st/state.tmp.123"
	chmod 600 "$st/state.tmp.123"
	unchanged 0 restore --dry-run
	run 0 restore
	check test ! -e "$st"

	label="$pm clean retained removal"
	fixture clean-source none
	install_files
	chmod 775 "$root/rom/etc"
	run 0 remove
	printf 'FYGC1 notify - - - -\n' >"$root/etc/gl-fygc-updates"
	chmod 600 "$root/etc/gl-fygc-updates"
	mkdir -m 700 "$root/etc/gl-fygc-cache"
	for name in release release.sig payload.ipk payload.apk; do
		printf '%s\n' "$name" >"$root/etc/gl-fygc-cache/$name"
		chmod 600 "$root/etc/gl-fygc-cache/$name"
	done
	archive "$work/clean.tar"
	fixture clean-target none
	unpack "$work/clean.tar"
	for name in release release.sig payload.ipk payload.apk; do
		check grep -qxF "$name" "$root/etc/gl-fygc-cache/$name"
		check test "$(stat -c %a "$root/etc/gl-fygc-cache/$name")" = 600
	done
	check grep -qxF 'FYGC1 notify - - - -' "$root/etc/gl-fygc-updates"
	check test "$(stat -c %a "$root/etc/gl-fygc-updates")" = 600
	chmod 775 "$root/etc" "$root/rom/etc"
	gzip -c "$work/clean.tar" >"$root/sysupgrade.tgz"
	repair_only
	rm "$root/sysupgrade.tgz"
	run 0 reapply
	check test ! -s "$work/out"
	check test "$(stat -c %a "$root/$state")" = 700
	unchanged 0 reapply
	run 0 restore
	check test ! -e "$root/$state"

	# A 0.3.0 journal can include an interrupted, sealed restore. Use real
	# fixture payloads, and reject a changed temporary before resuming.
	label="$pm 0.3.0 interrupted restore"
	fixture prior-restore stock
	stock_defaults
	sed 's/^VERSION="[0-9.]*"$/VERSION="0.3.0"/' "$engine" >"$work/previous"
	current=$engine
	engine=$work/previous
	run 0 remove
	check grep -qxF engine=0.3.0 "$root/$state/state"
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" $shell -c '
		mv() {
			case "$1" in */state.tmp.*) kill -TERM "$$" ;; esac
			command mv "$@"
		}
		. "$0"
	' "$engine" restore >"$work/out" 2>"$work/err" || rc=$?
	engine=$current
	check test "$rc" = 143
	set -- "$root/$state"/state.tmp.*
	check grep -qxF phase=restoring "$1"
	cp "$1" "$work/prior.tmp"
	printf x >>"$1"
	unchanged 1 restore --dry-run
	cp "$work/prior.tmp" "$1"
	unchanged 0 restore --dry-run
	run 0 restore
	check test ! -e "$root/$state"

	# No state was published. Only the original temporary's precise prefix may be discarded.
	for initial in 775 755 750; do
		label="$pm interrupted first removal ROM mode $initial"
		fixture "initial-$initial" none
		chmod "$initial" "$root/rom/etc"
		rc=0
		# shellcheck disable=SC2086,SC2016
		FYGC_ROOT="$root" $shell -c '
			mv() {
				case "$1" in */state.tmp.*) kill -TERM "$$" ;; esac
				command mv "$@"
			}
			. "$0"
		' "$engine" remove >"$work/out" 2>"$work/err" || rc=$?
		check test "$rc" = 143
		check test ! -e "$root/$state/state"
		set -- "$root/$state"/state.tmp.*
		check grep -qxF phase=removing "$1"
		if [ "$initial" = 750 ]; then
			check test "$(grep -c '^parent=' "$1")" = 0
			chmod 755 "$root/rom/etc"
		elif [ "$initial" = 775 ]; then chmod 750 "$root/rom/etc"
		else chmod 775 "$root/rom/etc"; fi
		cp "$1" "$work/scratch"
		printf x >>"$1"
		unchanged 3 remove
		cp "$work/scratch" "$1"
		unchanged 0 remove --dry-run
		run 0 remove
		check test ! -e "$1"
		if [ "$initial" = 775 ]; then check test "$(grep -c '^parent=' "$root/$state/state")" = 0
		else check grep -qxF parent=0755 "$root/$state/state"; fi
		run 0 restore
	done
	for replacement in same changed; do
		label="$pm $replacement"
		fixture "owner-$replacement" stock
		stock_defaults
		printf "\toption token 'owner-copy-test'\n" >>"$root/etc/config/gl-cloud"
		chmod 640 "$root/etc/config/gl-cloud"
		install_files
		run 0 remove
		original=$root
		tarfile=$work/$pm-$replacement.tar
		archive "$tarfile"
		fixture "new-$replacement" stock
		stock_defaults
		if [ "$replacement" = changed ]; then
			for dir in "$root" "$root/rom"; do
				printf '10.0.1\n' >"$dir/etc/glversion"
				printf 'new executable\n' >"$dir/usr/bin/gl-cloud"
				printf 'new content\n' >"$dir/usr/bin/new-cloud-file"
			done
			printf '/usr/bin/new-cloud-file\n' >>"$lists/gl-sdk4-cloud.list"
		fi
		unpack "$tarfile"
		check test "$(stat -c %a "$root/$state")" = 755
		check test "$(readlink "$root/etc/rc.d/S11gl-fygc-helper")" = ../init.d/gl-fygc-helper
		check cmp -s "$root/$keep" "$original/$keep"
		check cmp -s "$root/usr/bin/gl-fygc-helper" "$engine"
		check cmp -s "$root/usr/bin/fygc-verify" "$repo/src/scripts/fygc-verify"
		check cmp -s "$root/etc/init.d/gl-fygc-helper" "$repo/src/init.d/gl-fygc-helper"
		cp "$db" "$work/installed"
		if [ "$replacement" = same ]; then
			echo '{"gl-cloud":{"instances":{"instance1":{"running":true,"command":["eco","owner-copy-test"]}}}}' >"$root/tmp/procd-gl-cloud"
		fi
		# As at S11, stdout is the pipe used for command substitution.
		CAPTURE_PIPE=1 run 0 reapply
		check grep -qxF reapplied "$work/out"
		if [ "$replacement" = same ]; then
			printf 'gl-cloud stop\n' >"$work/expected-calls"
			check cmp -s "$work/expected-calls" "$root/tmp/fygc-calls"
			check grep -q '^pipe:' "$root/tmp/boot-pipe"
			check test -e "$root/tmp/checked-pipe"
			check test ! -e "$root/tmp/stop-pipe"
			# Positive control. Only fd 7 carries the pipe to the same stop stub.
			control=$work/control-$pm
			mkdir -p "$control/etc/init.d" "$control/tmp"
			cp "$root/rom/etc/init.d/gl-cloud" "$control/etc/init.d/gl-cloud"
			# shellcheck disable=SC2016
			probe=$(sh -c '
				pipe=$(readlink /proc/$$/fd/1) || exit 90
				echo "$pipe" >"$1/tmp/boot-pipe"
				exec "$1/etc/init.d/gl-cloud" stop 7>&1 >/dev/null
			' probe "$control")
			check test -z "$probe"
			check grep -q '^pipe:' "$control/tmp/boot-pipe"
			check test -e "$control/tmp/stop-pipe"
		else
			check test ! -e "$root/tmp/fygc-calls"
		fi
		check test "$(stat -c %a "$root/$state/saved/etc/config")" = 700
		check cmp -s "$db" "$work/installed"
		run 0 verify
		unchanged 0 reapply
		check test ! -s "$work/out"
		if [ "$replacement" = changed ]; then
			check test ! -e "$root/usr/bin/new-cloud-file"
			cp "$root/rom/usr/bin/new-cloud-file" "$root/usr/bin/new-cloud-file"
			run 0 reapply
			check grep -qxF reapplied "$work/out"
			check test ! -e "$root/usr/bin/new-cloud-file"
		fi
		check cmp -s "$root/usr/bin/ddns-gl" "$root/rom/usr/bin/ddns-gl"
		run 0 restore
		check cmp -s "$root/etc/config/gl-cloud" "$original/$state/saved/etc/config/gl-cloud"
		check test "$(stat -c %a "$root/etc/config/gl-cloud")" = 640
		check cmp -s "$root/usr/bin/gl-cloud" "$root/rom/usr/bin/gl-cloud"
		if [ "$replacement" = changed ]; then
			check cmp -s "$root/usr/bin/new-cloud-file" "$root/rom/usr/bin/new-cloud-file"
		fi
		check test ! -e "$root/$state"
		unchanged 0 reapply
	done

	label="$pm never removed"
	fixture never stock
	unchanged 0 reapply
	unchanged 2 reapply --yes
	exec 9<"$root/etc"
	flock -n 9
	unchanged 0 reapply
	exec 9<&-

	# A legacy archive with no evidence of the previous safe mode must
	# fall back to the bounded retry, even on otherwise matching firmware.
	label="$pm no recorded parent mode"
	fixture unrecorded stock
	stock_defaults
	install_files
	# A stricter original mode must never be recorded as 0755.
	chmod 750 "$root/etc"
	run 0 remove
	check test "$(grep -cF "$notice" "$work/out")" = 0
	check test "$(grep -c '^parent=' "$root/$state/state")" = 0
	archive "$work/no-parent.tar"
	fixture legacy-parent stock
	stock_defaults
	unpack "$work/no-parent.tar"
	gzip -c "$work/no-parent.tar" >"$root/sysupgrade.tgz"
	chmod 775 "$root/etc" "$root/rom/etc"
	unchanged 6 reapply
	check grep -qx "archive guard prior-mode" "$work/out"

	for scenario in removing restoring missing-state bad-state missing-man missing-modes missing-copy \
		bad-man partial-line lost-entry lost-mode edited-mode truncated-backup edited-backup altered-scope \
		missing-digest corrupt-digest changed-engine changed-firmware orphan-mode orphan-copy stale-temp saved-link hardlink open-mode unsafe-dir \
		unsafe-etc transient-etc other-group-write bad-list bad-db bad-control bound mesh broken-mesh linked-mesh dependent \
		runtime-error runtime-pending runtime-interface lock image; do
		label="$pm $scenario"
		variant=stock
		case "$scenario" in mesh|dependent) variant=$scenario ;; esac
		fixture "$scenario" "$variant"
		if [ "$scenario" != bound ]; then stock_defaults; fi
		unpack "$work/$pm-same.tar"
		st=$root/$state
		want=3
		# Use private modes for these refusal tests so directory repair cannot mask payload writes.
		find "$st" -type d -exec chmod 700 {} +
		case "$scenario" in
		removing|restoring) sed -i "s/^phase=.*/phase=$scenario/" "$st/state" ;;
		missing-state) rm "$st/state" ;;
		bad-state) printf 'options=core\n' >>"$st/state" ;;
		missing-man) rm "$st/manifest" ;;
		missing-modes) rm "$st/modes" ;;
		missing-copy) rm "$st/saved/etc/config/gl-cloud" ;;
		bad-man) printf 'Q\t/etc/config/gl-cloud\n' >>"$st/manifest" ;;
		partial-line) printf 'F\t/new' >>"$st/manifest" ;;
		lost-entry) sed -i '\|^F[[:space:]]/usr/lib/gl-cloud/a.lua$|d' "$st/manifest" ;;
		lost-mode) sed -i '\|/etc/config/rtty$|d' "$st/modes" ;;
		edited-mode) sed -i 's/^0640/0600/' "$st/modes" ;;
		truncated-backup) : >"$st/saved/etc/config/gl-cloud" ;;
		edited-backup) sed -i 's/owner-copy-test/other-copy-test/' "$st/saved/etc/config/gl-cloud" ;;
		altered-scope) sed -i 's/^options=core$/options=core+ddns/' "$st/state" ;;
		missing-digest) sed -i '/^sha256=/d' "$st/state" ;;
		corrupt-digest) sed -i 's/^sha256=.*/sha256=bad/' "$st/state" ;;
		changed-engine) sed -i 's/^engine=.*/engine=0.2.1/' "$st/state" ;;
		changed-firmware) sed -i 's/^firmware=.*/firmware=9.9.8/' "$st/state" ;;
		orphan-mode) printf '0600\t/orphan\n' >>"$st/modes" ;;
		orphan-copy) cp "$st/state" "$st/saved/orphan" ;;
		stale-temp) : >"$st/pending" ;;
		saved-link) mv "$st/saved/etc" "$root/elsewhere"; ln -s "$root/elsewhere" "$st/saved/etc" ;;
		hardlink) ln "$st/saved/etc/config/gl-cloud" "$root/outside" ;;
		open-mode) chmod 644 "$st/saved/etc/config/gl-cloud" ;;
		unsafe-etc) chmod 777 "$root/etc" ;;
		transient-etc) chmod 775 "$root/etc"; want=6 ;;
		other-group-write) chmod 770 "$root/etc" ;;
		unsafe-dir) chmod 777 "$st/saved/etc/config" ;;
		bad-list) printf 'bad path\n' >>"$lists/gl-sdk4-cloud.list" ;;
		bad-db) rm "$db" ;;
		bad-control) printf 'malformed\n' >"$root/etc/config/switch-button" ;;
		broken-mesh|linked-mesh)
			m=$root/etc/config/gl-mesh
			if [ "$scenario" = broken-mesh ]; then printf 'malformed\n' >"$m"
			else mv "$m" "$root/outside-mesh"; ln -s ../../outside-mesh "$m"; fi
			unchanged 0 status
			check grep -qx 'mesh unknown' "$work/out"
			run 0 reapply
			unchanged 0 verify
			continue ;;
		mesh)
			cp "$root/etc/config/gl-mesh" "$work/mesh-before"
			run 0 reapply
			unchanged 0 verify
			unchanged 0 reapply
			check cmp "$work/mesh-before" "$root/etc/config/gl-mesh"
			continue ;;
		bound) want=5 ;;
		dependent) want=4 ;;
		runtime-error) echo ERROR >"$root/tmp/procd-gl-alarm"; want=8 ;;
		runtime-pending)
			echo '{"gl-alarm":{"instances":{"one":{"running":false}}}}' >"$root/tmp/procd-gl-alarm"
			want=8 ;;
		runtime-interface) mkdir -p "$root/sys/class/net/wg1"; want=4 ;;
		lock) exec 9<"$root/etc"; flock -n 9; want=9 ;;
		image) rm "$root/.fygc-synthetic-fixture" ;;
		esac
		unchanged "$want" reapply
		if [ "$scenario" = bound ]; then
			unchanged 0 status
			check grep -qx 'bound yes' "$work/out"
			check grep -qx 'fygc removed' "$work/out"
			check grep -qx 'state stock' "$work/out"
		fi
		check test ! -e "$root/tmp/fygc-calls"
		case "$scenario" in
		lost-entry|lost-mode|edited-mode|truncated-backup|edited-backup|altered-scope|missing-digest|corrupt-digest|changed-engine|changed-firmware)
			unchanged 3 restore ;;
		esac
		if [ "$scenario" = lock ]; then exec 9<&-; fi
	done
	label="$pm restoring phase cannot become boot intent"
	fixture phase-flip stock
	stock_defaults
	run 0 remove
	st=$root/$state
	mv "$root/rom/usr/lib/gl-cloud/a.lua" "$work/withheld"
	run 1 restore
	check grep -qxF phase=restoring "$st/state"
	check test -f "$root/usr/bin/gl-cloud"
	mv "$work/withheld" "$root/rom/usr/lib/gl-cloud/a.lua"
	cp -p "$st/state" "$work/restoring"
	sed -i 's/^phase=restoring$/phase=removed/' "$st/state"
	unchanged 3 reapply
	unchanged 3 restore
	check test -f "$root/usr/bin/gl-cloud"
	cp -p "$work/restoring" "$st/state"
	unchanged 3 reapply
	run 0 restore
	check test ! -e "$st"
	check cmp -s "$root/usr/lib/gl-cloud/a.lua" "$root/rom/usr/lib/gl-cloud/a.lua"

	label="$pm legacy manual restore"
	fixture legacy stock
	run 0 remove --yes
	sed -i '/^format=/d; /^sha256=/d' "$root/$state/state"
	unchanged 3 reapply
	run 0 restore
	check test ! -e "$root/$state"

	label="$pm interrupted completion"
	fixture completion stock
	chmod 775 "$root/rom/etc"
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" $shell -c '
		mv() {
			case "$1" in */state.tmp.*)
				if grep -qxF phase=removed "$1"; then kill -TERM "$$"; fi ;;
			esac
			command mv "$@"
		}
		. "$0"
	' "$engine" remove --yes >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = 143
	check grep -qxF phase=removing "$root/$state/state"
	set -- "$root/$state"/state.tmp.*
	check grep -qxF phase=removed "$1"
	unchanged 3 reapply
	run 0 remove --yes
	unchanged 0 reapply
	run 0 restore

	label="$pm empty saved omitted"
	fixture empty none
	install_files
	run 0 remove
	archive "$work/empty.tar"
	fixture emptynew none
	unpack "$work/empty.tar"
	check test ! -e "$root/$state/saved"
	run 0 reapply
	check test -d "$root/$state/saved"
	check test "$(stat -c %a "$root/$state/saved")" = 700
	unchanged 0 reapply

	label="$pm obsolete and conflicting entries"
	fixture obsolete stock
	stock_defaults
	unpack "$work/$pm-same.tar"
	obsolete=/usr/lib/gl-cloud/a.lua
	sed -i '\|^/usr/lib/gl-cloud/a.lua$|d' "$lists/gl-sdk4-cloud.list"
	rm "$root$obsolete" "$root/rom$obsolete"
	printf "\toption other 'other-copy'\n" >>"$root/etc/config/gl-cloud"
	run 0 reapply
	check test -f "$root/$state/saved/etc/config/gl-cloud.fygc-1"
	dup=$root/$state/saved/etc/config/gl-cloud.fygc-1
	cp -p "$dup" "$work/dup"
	printf x >>"$dup"
	unchanged 3 reapply
	unchanged 3 restore
	cp -p "$work/dup" "$dup"
	# CLI recovery may be partial. The dashboard must refuse before the first write.
	export FYGC_CORE_ONLY=1
	unchanged 0 status
	check grep -qxF 'recovery review' "$work/out"
	unchanged 13 restore
	unchanged 0 verify
	unset FYGC_CORE_ONLY
	run 1 restore
	check grep -qxF "put $obsolete missing-in-image" "$work/out"
	check grep -qxF 'config /etc/config/gl-cloud additional-copy' "$work/out"
	check test -f "$root/$state/saved/etc/config/gl-cloud.fygc-1"
	check cmp -s "$root/$state/saved/etc/config/gl-cloud" "$root/etc/config/gl-cloud"
done
# Bind a recording stub over the fixed engine location inside a disposable /usr/bin. Exercise the
# retained boot symlink through a synthetic dispatcher. The stub records the command and whether
# it received a root override. It never opens a system configuration or runs the real engine.
label='boot hook'
cat >"$work/dispatcher" <<'DRIVER'
# ash can resolve the built-in logger ahead of PATH. Record the actual arguments.
logger() { /usr/bin/logger "$@"; }
sleep() {
	if [ ! -s "$RECORD/order" ]; then /usr/bin/busybox sleep 1; fi
	[ -s "$RECORD/order" ] || return 1
	printf '%s\n' "$1" >>"$RECORD/sleeps"
	[ "$OUTCOME" != interrupted ]
}
. "$1"
shift
"$@"
printf 'returned\n' >>"$RECORD/order"
wait
DRIVER
cat >"$work/stub-engine" <<'STUB'
#!/bin/sh
[ -z "${FYGC_ROOT:-}" ] || exit 9
printf '%s\n' "$*" >>"$RECORD/calls"
printf 'diagnostic-canary\n' >&2
if [ "$1" = resume-updates ]; then
	case "$OUTCOME" in
	delayed) [ -s "$RECORD/sleeps" ] || exit 1 ;;
	unavailable) exit 1 ;;
	refused) exit 4 ;;
	esac
	exit 0
fi
case "$OUTCOME" in
busy) [ -s "$RECORD/sleeps" ] || exit 9; printf 'reapplied\n' ;;
busy-timeout) exit 9 ;;
confirmation) exit 5 ;;
applied) printf 'reapplied\n' ;;
clean) : ;;
failed) printf 'output-canary\n'; exit 3 ;;
refused) exit 4 ;;
runtime|runtime-refusal|runtime-timeout)
	[ -s "$RECORD/sleeps" ] || exit 8
	case "$OUTCOME" in
	runtime) printf 'reapplied\n' ;;
	runtime-refusal) exit 4 ;;
	runtime-timeout) exit 8 ;;
	esac ;;
repaired)
	if [ ! -e "$RECORD/repaired" ]; then : >"$RECORD/repaired"; exit 7; fi
	printf 'reapplied\n' ;;
twice|repair-transient|repeat)
	if [ ! -e "$RECORD/first" ]; then : >"$RECORD/first"; exit 7; fi
	if [ "$OUTCOME" = repair-transient ]; then
		[ -s "$RECORD/sleeps" ] || exit 6
	elif [ ! -e "$RECORD/second" ]; then : >"$RECORD/second"; exit 7
	elif [ "$OUTCOME" = repeat ] && [ ! -s "$RECORD/sleeps" ]; then exit 7; fi
	printf 'reapplied\n' ;;
archive-temporary) echo 'archive guard temporary'; exit 3 ;;
archive-private) echo 'archive guard private-data'; exit 3 ;;
archive-chmod|archive-retry|archive-invalid)
	if [ ! -s "$RECORD/sleeps" ]; then
		if [ "$OUTCOME" = archive-chmod ]; then echo "archive guard chmod"; elif [ "$OUTCOME" = archive-retry ]; then echo 'archive guard member'; else echo 'archive guard private-data'; fi
		exit 6
	fi
	echo reapplied; exit 0 ;;
transient|invalid|interrupted|timeout)
	if [ ! -s "$RECORD/sleeps" ]; then exit 6; fi
	case "$OUTCOME" in
	transient) printf 'reapplied\n' ;;
	invalid) exit 3 ;;
	*) exit 6 ;;
	esac ;;
esac
STUB
cat >"$work/stub-logger" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"$RECORD/log"
STUB
chmod 755 "$work/stub-engine" "$work/stub-logger"
# shellcheck disable=SC2086
hook() {
	bwrap --die-with-parent --unshare-pid --ro-bind / / --proc /proc --dev /dev \
		--ro-bind "$work/etc" /etc --tmpfs /usr/bin --ro-bind /bin/sh /usr/bin/sh --ro-bind /bin/dash /usr/bin/dash \
		--ro-bind /bin/busybox /usr/bin/busybox --ro-bind "$work/stub-logger" /usr/bin/logger \
		--ro-bind "$work/stub-engine" /usr/bin/gl-fygc-helper --bind "$work" "$work" \
		--setenv RECORD "$work" --setenv OUTCOME "$1" --setenv FYGC_ROOT /untrusted \
		$shell "$work/dispatcher" "$root/etc/rc.d/S11gl-fygc-helper" "$2" \
		>"$work/hook.out" 2>"$work/hook.err"
	check test ! -s "$work/hook.out"
	check test ! -s "$work/hook.err"
}
# A retained dashboard include must not trigger nginx validation at S11.
# The engine call assertions below cover both default and opt-in startup.
mkdir -p "$work/etc/nginx/gl-conf.d"
: >"$work/etc/nginx/gl-conf.d/fygc.conf"
for verb in start stop shutdown; do hook applied "$verb"; done
check test ! -e "$work/calls"
check test ! -e "$work/log"
hook clean boot
check test ! -e "$work/log"
hook applied boot
hook failed boot
printf '%s\n' reapply reapply reapply >"$work/expected"
check cmp -s "$work/expected" "$work/calls"
printf '%s\n' '-t gl-fygc-helper Removal reapplied' '-t gl-fygc-helper Removal check failed' >"$work/expected"
check cmp -s "$work/expected" "$work/log"
check test ! -e "$work/sleeps"
: >"$work/calls"
: >"$work/log"
hook repaired boot
check test "$(wc -l <"$work/calls")" -eq 2
check test "$(cat "$work/log")" = '-t gl-fygc-helper Removal reapplied'
check test ! -e "$work/sleeps"
for scenario in archive-temporary archive-private archive-chmod archive-retry archive-invalid busy busy-timeout confirmation refused runtime runtime-refusal runtime-timeout twice repair-transient repeat transient invalid interrupted timeout; do
	rm -f "$work/first" "$work/second"
	label="hook $scenario"
	: >"$work/calls"
	: >"$work/log"
	: >"$work/sleeps"
	: >"$work/order"
	hook "$scenario" boot
	attempts=2; pauses=1; message='Removal check failed'
	case "$scenario" in
	archive-temporary) attempts=1; pauses=0; message='Boot archive guard temporary' ;;
	archive-private|refused) attempts=1; pauses=0 ;;
	busy-timeout) attempts=46; pauses=45; message='Removal lock still busy' ;;
	confirmation) attempts=1; pauses=0; message='Removal paused for cloud binding. Review gl-fygc-helper remove --yes --dry-run' ;;
	archive-chmod) message='Boot archive guard chmod
-t gl-fygc-helper Removal reapplied' ;;
	archive-retry) message='Boot archive guard member
-t gl-fygc-helper Removal reapplied' ;;
	archive-invalid|busy|runtime) message='Removal reapplied' ;;
	runtime-refusal) message='Removal check failed' ;;
	runtime-timeout) attempts=46; pauses=45; message='Removal service query failed' ;;
	twice) attempts=3; pauses=0; message='Removal reapplied' ;;
	repair-transient) attempts=3; message='Removal reapplied' ;;
	repeat) attempts=4; message='Removal reapplied' ;;
	transient) message='Removal reapplied' ;;
	interrupted) attempts=1; message='Check retained permissions and eligibility for gl-fygc-helper prepare --recover-0755' ;;
	timeout) attempts=46; pauses=45; message='Check retained permissions and eligibility for gl-fygc-helper prepare --recover-0755' ;;
	esac
	check test "$(wc -l <"$work/calls")" -eq "$attempts"
	check test "$(grep -cx 2 "$work/sleeps")" -eq "$pauses"
	check test "$(cat "$work/log")" = "-t gl-fygc-helper $message"
done
# A cached signature schedules only a delayed local repair, even in manual mode.
mkdir "$work/etc/gl-fygc-cache"
: >"$work/etc/gl-fygc-cache/release.sig"
for name in order sleeps calls log; do : >"$work/$name"; done
hook clean boot
printf '%s\n' reapply register-local >"$work/expected"
check cmp -s "$work/expected" "$work/calls"
check grep -qx 120 "$work/sleeps"
rm "$work/etc/gl-fygc-cache/release.sig"
# The retained preference re-registers the worker only on boot.
mkdir -p "$work/etc"
printf 'FYGC1 notify - - - -\n' >"$work/etc/gl-fygc-updates"
: >"$work/calls"
hook clean boot
printf '%s\n' reapply resume-updates >"$work/expected"
check cmp -s "$work/expected" "$work/calls"
for scenario in runtime delayed unavailable refused; do
	label="opt-in boot $scenario"
	for name in order sleeps calls log; do : >"$work/$name"; done
	hook "$scenario" boot
	case "$scenario" in
	runtime) printf '%s\n' reapply reapply resume-updates >"$work/expected" ;;
	delayed) printf '%s\n' reapply resume-updates resume-updates >"$work/expected" ;;
	unavailable)
		printf '%s\n' reapply resume-updates resume-updates resume-updates resume-updates resume-updates resume-updates >"$work/expected"
		check grep -qxF -- '-t gl-fygc-helper Could not resume update checks' "$work/log" ;;
	refused) printf '%s\n' reapply resume-updates >"$work/expected" ;;
	esac
	check cmp -s "$work/expected" "$work/calls"
done
printf '%s: %s checks passed\n' "$shell" "$n"
