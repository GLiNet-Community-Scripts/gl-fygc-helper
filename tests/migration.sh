#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# As for unit3.sh, use a private PID namespace and a tmpfs on tests/tmp.
set -eu
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/migration.XXXXXX")
PATH=$repo/tests/stubs:$PATH
export PATH
state=etc/gl-fygc-helper
lua=/usr/local/lib/lua
n=0
check() {
	if "$@"; then n=$((n+1))
	else echo "FAIL $pm $label: $*" >&2; tail -n 5 "$work/out" "$work/err" >&2; exit 1; fi
}
run() {
	want=$1; shift
	rc=0
	# shellcheck disable=SC2086
	FYGC_ROOT="$root" $shell "$repo/src/scripts/gl-fygc-helper" "$@" >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = "$want"
}
snapshot() (
	cd "$root"
	find . -printf '%p %m %U %G %y %l %i %T@\n' | sort
	find . -type f -exec sha256sum {} + | sort
)
unchanged() {
	snapshot >"$work/before"
	run "$@"
	snapshot >"$work/after"
	check cmp -s "$work/before" "$work/after"
}
image() {
	root=$work/$pm-${3:-$1}
	mkdir "$root"
	"$repo/tests/mkfixture.sh" "$root" "$pm" ddns-on
	for dir in "$root" "$root/rom"; do
		sed -i '/bindtime/d; /option token/d' "$dir/etc/config/gl-cloud"
		for path in gl/cloud.so "$2/astrowarp.lua" eco/mqtt.lua; do
			[ "${3:-}" != partial-old ] || [ "$path" != eco/mqtt.lua ] || continue
			pkg=gl-sdk4-cloud
			[ "$path" != eco/mqtt.lua ] || pkg='lua-eco-mqtt'
			mkdir -p "$dir$lua/$1/${path%/*}"
			echo "synthetic $1 $path" >"$dir$lua/$1/$path"
			echo "$lua/$1/$path" >>"$dir$list/$pkg.list"
		done
	done
}
for pm in opkg apk; do
	label=setup
	list=/usr/lib/opkg/info
	[ "$pm" != apk ] || list=/lib/apk/packages
	image 5.3 gl
	run 0 remove --yes
	old=$root
	image 5.4 cloud
	# Keep the same version string to ensure detection depends on the files.
	cp -a "$old/$state" "$root/etc/"
	# Stop after reapply publishes its in-progress state, before changing payloads.
	# Only a sealed boot transaction may resume. A changed or absent seal must fail closed.
	label=interrupted-reapply
	fresh=$root
	root=$work/$pm-interrupted
	cp -a "$fresh" "$root"
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" $shell -c '
		mv() {
			command mv "$@" || return 1
			case "$2" in */gl-fygc-helper/state)
				if grep -qxF phase=removing "$2"; then kill -TERM "$$"; fi ;;
			esac
		}
		. "$0"
	' "$repo/src/scripts/gl-fygc-helper" reapply >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = 143
	check grep -qxF phase=removing "$root/$state/state"
	check test -f "$root$lua/5.4/gl/cloud.so"
	cp "$root/$state/state" "$work/seal"
	sed -i '/^format=/d; /^sha256=/d' "$root/$state/state"
	unchanged 3 reapply
	cp "$work/seal" "$root/$state/state"
	echo changed >>"$root/$state/saved/etc/config/gl-cloud"
	unchanged 3 reapply
	cp "$old/$state/saved/etc/config/gl-cloud" "$root/$state/saved/etc/config/gl-cloud"
	run 0 reapply
	check grep -qxF phase=removed "$root/$state/state"
	unchanged 0 reapply
	run 0 restore
	check cmp -s "$old/$state/saved/etc/config/gl-cloud" "$root/etc/config/gl-cloud"
	check cmp -s "$fresh/etc/config/gl_ddns" "$root/etc/config/gl_ddns"
	# Stop after each distinct publication boundary. A later boot may
	# complete a sealed transaction, never an interrupted manual removal.
	for point in payload completed; do
		label=$point
		root=$work/$pm-$point
		cp -a "$fresh" "$root"
		rc=0
		# shellcheck disable=SC2086,SC2016
		FYGC_ROOT="$root" POINT="$point" $shell -c '
			rm() {
				command rm "$@" || return 1
				case "$POINT:$*" in payload:*5.4/gl/cloud.so) kill -TERM "$$" ;; esac
			}
			mv() {
				command mv "$@" || return 1
				case "$2" in */gl-fygc-helper/state) state_renamed=1 ;; esac
				return 0
			}
			sync() {
				if [ "${state_renamed:-0}" = 1 ]; then
					state_renamed=0
					command sync
					return $?
				fi
				# Only interrupt the final payload flush. A pre-rename
				# flush with an open journal edit is a different cut point.
				if [ "$POINT" = completed ] && [ ! -e "$FYGC_ROOT/usr/local/lib/lua/5.4/gl/cloud.so" ]; then
					set -- "$FYGC_ROOT/etc/gl-fygc-helper"/*.tmp.*
					[ -e "$1" ] || kill -TERM "$$"
				fi
				command sync
			}
			. "$0"
		' "$repo/src/scripts/gl-fygc-helper" reapply >"$work/out" 2>"$work/err" || rc=$?
		check test "$rc" = 143
		check test ! -e "$root$lua/5.4/gl/cloud.so"
		check grep -qxF phase=removing "$root/$state/state"
		run 0 reapply
		check grep -qxF phase=removed "$root/$state/state"
		unchanged 0 reapply
		unchanged 0 verify
	done
	label=cleanup
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" $shell -c '
		rm() {
			command rm "$@" || return 1
			case "$*" in */.gl-fygc-restored/journal/manifest) exit 71 ;; esac
		}
		. "$0"
	' "$repo/src/scripts/gl-fygc-helper" restore >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = 3
	check test ! -e "$root/$state"
	unchanged 0 status
	check grep -qxF 'state stock' "$work/out"
	trash=$root/etc/.gl-fygc-restored
	check test -f "$trash/receipt"
	cp "$trash/receipt" "$work/good-receipt"
	echo damage >>"$trash/receipt"
	unchanged 3 reapply
	cp "$work/good-receipt" "$trash/receipt"
	echo unknown >"$trash/journal/unknown"
	unchanged 3 reapply
	rm "$trash/journal/unknown"
	ln -s "$root/etc/config/gl_ddns" "$trash/journal/manifest"
	unchanged 3 reapply
	rm "$trash/journal/manifest"
	run 0 reapply
	check test ! -e "$trash"
	mkdir -m700 "$trash"
	echo unrelated >"$trash/receipt"
	chmod 600 "$trash/receipt"
	unchanged 3 reapply
	rm "$trash/receipt"
	rmdir "$trash"
	check cmp -s "$fresh/etc/config/gl_ddns" "$root/etc/config/gl_ddns"
	check cmp -s "$old/$state/saved/etc/config/gl-cloud" "$root/etc/config/gl-cloud"
	# Simulate an unexpected uid on one config, leaving real files untouched.
	label=ownership
	snapshot >"$work/before"
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" $shell -c '
		ls() {
			case "$2" in "$FYGC_ROOT/etc/config/gl-cloud")
				command ls "$@" | awk "{\$3=999999;print}";;
			*) command ls "$@" ;;
			esac
		}
		. "$0"
	' "$repo/src/scripts/gl-fygc-helper" remove --yes >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = 4
	check grep -qxF 'check owner refuse /etc/config/gl-cloud' "$work/out"
	snapshot >"$work/after"
	check cmp -s "$work/before" "$work/after"
	# Interrupt a real sealed checkpoint before rename, or the first UCI
	# commit after it changes the mode. Use different firmware strings too.
	for label in sealed switch; do
		root=$work/$pm-$label
		cp -a "$fresh" "$root"
		printf '10.0.1\n' >"$root/etc/glversion"
		printf '10.0.1\n' >"$root/rom/etc/glversion"
		rc=0
		# shellcheck disable=SC2086,SC2016
		FYGC_ROOT="$root" STOP="$label" $shell -c '
			mv() {
				case "$STOP:$2" in sealed:*/gl-fygc-helper/state)
					if grep -qxF phase=removing "$1" && grep -q ^sha256= "$1"; then kill -TERM "$$"; fi ;;
				esac
				command mv "$@"
			}
			uci() {
				command uci "$@" || return 1
				if [ "$STOP" = switch ] && [ "$4" = commit ]; then
					chmod 600 "$FYGC_ROOT/etc/config/gl-cloud" || exit 1
					kill -TERM "$$"
				fi
				return 0
			}
			. "$0"
		' "$repo/src/scripts/gl-fygc-helper" reapply >"$work/out" 2>"$work/err" || rc=$?
		check test "$rc" = 143
		check test -L "$root/etc/rc.d/S99gl-cloud"
		if [ "$label" = sealed ]; then
			set -- "$root/$state"/state.tmp.*
			unchanged 0 restore --dry-run
			unchanged 0 remove --yes --dry-run
			stopped=$root
			root=$work/$pm-manual-retry
			cp -a "$stopped" "$root"
			run 0 remove --yes
			unchanged 0 verify
			run 0 restore
			check cmp -s "$old/$state/saved/etc/config/gl-cloud" "$root/etc/config/gl-cloud"
			root=$stopped
		else
			set -- "$root/$state"/switch.*
		fi
		check test -s "$1"
		cp "$1" "$work/expected"
		echo damaged >>"$1"
		unchanged 3 reapply
		cp "$work/expected" "$1"
		ln "$1" "$root/linked"
		unchanged 3 reapply
		rm "$root/linked"
		cp -p "$1" "$root/$state/state.tmp.9999999"
		unchanged 3 reapply
		rm "$root/$state/state.tmp.9999999"
		run 0 reapply
		check test ! -e "$1"
		check test ! -L "$root/etc/rc.d/S99gl-cloud"
		unchanged 0 verify
		unchanged 0 reapply
		check cmp -s "$fresh/etc/config/gl_ddns" "$root/etc/config/gl_ddns"
		run 0 restore
		check test "$(stat -c %a "$root/etc/config/gl-cloud")" = "$(stat -c %a "$fresh/etc/config/gl-cloud")"
	done

	# Conflict resolution is an explicit CLI decision. Retain all copies
	# and modes separately, even after a previous partial restore.
	for label in duplicate retry-duplicate; do
		root=$work/$pm-$label
		cp -a "$fresh" "$root"
		echo " option other 'synthetic'" >>"$root/etc/config/gl-cloud"
		run 0 reapply
		dup=saved/etc/config/gl-cloud.fygc-1
		cp "$root/$state/$dup" "$work/extra"
		cp "$root/$state/modes" "$work/modes"
		export FYGC_CORE_ONLY=1
		unchanged 13 restore
		unchanged 2 restore --keep-duplicates
		unset FYGC_CORE_ONLY
		if [ "$label" = retry-duplicate ]; then run 1 restore; fi
		archive=$root/etc/gl-fygc-conflicts
		mkdir "$archive"
		unchanged 3 restore --keep-duplicates
		rmdir "$archive"
		ln -s nowhere "$archive"
		unchanged 3 restore --keep-duplicates
		rm "$archive"
		unchanged 0 restore --keep-duplicates --dry-run
		check grep -q 'keep entire recovery journal' "$work/out"
		run 0 restore --keep-duplicates
		check test ! -e "$root/$state"
		check test "$(stat -c %a "$archive")" = 700
		check test "$(stat -c %a "$archive/$dup")" = 600
		check cmp -s "$archive/$dup" "$work/extra"
		check cmp -s "$archive/modes" "$work/modes"
		check cmp -s "$archive/saved/etc/config/gl-cloud" "$root/etc/config/gl-cloud"
		check cmp -s "$fresh/etc/config/gl_ddns" "$root/etc/config/gl_ddns"
		unchanged 0 reapply
		unchanged 0 status
		check grep -qxF 'state stock' "$work/out"
	done
	root=$fresh
	label=migration
	run 0 reapply
	export FYGC_CORE_ONLY=1
	unchanged 0 verify
	unchanged 0 status
	check grep -qxF 'state removed' "$work/out"
	check test "$(grep -c '^recovery review' "$work/out")" = 0
	unchanged 0 restore --dry-run
	check test "$(grep -c '^WOULD retired /usr/local/lib/lua/5.3/' "$work/out")" = 3
	check test "$(grep -c '^WOULD put /usr/local/lib/lua/5.4/.* ok$' "$work/out")" = 3
	check test "$(grep -c 'missing-in-image' "$work/out")" = 0
	good=$root
	for label in old-dir old-link lost-source changed-owner stale-list no-list foreign-file foreign-mode ambiguous unrelated damaged unsealed duplicate-owner; do
		root=$work/$pm-$label
		cp -a "$good" "$root"
		case "$label" in
		old-dir) mkdir -p "$root/rom$lua/5.3" ;;
		old-link) mkdir -p "$root$lua"; ln -s missing "$root$lua/5.3" ;;
		lost-source) rm "$root/rom$lua/5.4/eco/mqtt.lua" ;;
		changed-owner) sed -i '/cloud.so/d' "$root$list/gl-sdk4-cloud.list" ;;
		stale-list) echo "$lua/5.3/gl/cloud.so" >>"$root/rom$list/gl-sdk4-cloud.list" ;;
		no-list) rm "$root/rom$list/lua-eco-mqtt.list" ;;
		foreign-file) echo other >"$root$lua/5.4/gl/cloud.so" ;;
		foreign-mode)
			cp "$root/rom$lua/5.4/gl/cloud.so" "$root$lua/5.4/gl/cloud.so"
			chmod 0700 "$root$lua/5.4/gl/cloud.so" ;;
		ambiguous) mkdir -p "$root/usr/lib/opkg/info" "$root/lib/apk/packages" ;;
		unrelated) rm "$root/rom/usr/sbin/rtty" ;;
		damaged) sed -i '/5.4\/gl\/cloud.so/d' "$root/$state/manifest" ;;
		unsealed) sed -i '/^format=/d; /^sha256=/d' "$root/$state/state" ;;
		duplicate-owner) echo "$lua/5.4/gl/cloud.so" >>"$root$list/gl-sdk4-cloud.list" ;;
		esac
		case "$label" in
		damaged|old-link) unchanged 3 restore ;;
		*) unchanged 13 restore ;;
		esac
	done
	# A genuine sealed record for only two old modules cannot prove this transition.
	label=partial
	unset FYGC_CORE_ONLY
	image 5.3 gl partial-old
	run 0 remove --yes
	partial=$root
	image 5.4 cloud partial-new
	cp -a "$partial/$state" "$root/etc/"
	run 0 reapply
	export FYGC_CORE_ONLY=1
	unchanged 13 restore
	# A failed partial CLI recovery retains its seal. Recheck all sources on retry.
	label=retry
	root=$work/$pm-retry
	cp -a "$good" "$root"
	mv "$root/rom/usr/sbin/rtty" "$work/rtty"
	unset FYGC_CORE_ONLY
	run 1 restore
	check grep -qxF 'phase=restoring' "$root/$state/state"
	check test -f "$root$lua/5.4/gl/cloud.so"
	mv "$work/rtty" "$root/rom/usr/sbin/rtty"
	run 0 restore
	check test ! -e "$root/$state"
	check test ! -e "$root$lua/5.3"
	export FYGC_CORE_ONLY=1
	label=restore
	root=$good
	unset FYGC_CORE_ONLY
	unchanged 3 restore --keep-duplicates
	export FYGC_CORE_ONLY=1
	cp "$root/etc/config/gl_ddns" "$work/ddns"
	run 0 restore
	check test ! -e "$root/$state"
	check test ! -e "$root$lua/5.3"
	for path in gl/cloud.so cloud/astrowarp.lua eco/mqtt.lua; do
		check cmp -s "$root$lua/5.4/$path" "$root/rom$lua/5.4/$path"
	done
	check cmp -s "$work/ddns" "$root/etc/config/gl_ddns"
	check cmp -s "$old/$state/saved/etc/config/gl-cloud" "$root/etc/config/gl-cloud"
	check test -L "$root/etc/rc.d/S99gl-cloud"
	unchanged 0 status
	check grep -qxF 'state stock' "$work/out"
	unset FYGC_CORE_ONLY
done

# Model the opkg to APK transition with and without a generated configuration.
label=goodpas
pm=opkg
list=/usr/lib/opkg/info
image 5.4 cloud switch-old
switch=/etc/gl-switch.d/GoodPAS.sh
for dir in "$root" "$root/rom"; do
	mkdir -p "$dir/etc/gl-switch.d"
	echo old >"$dir$switch"
	echo "$switch" >>"$dir$list/aw-s2s.list"
done
run 0 remove
old=$root
pm=apk
list=/lib/apk/packages
image 5.4 cloud switch-new
for dir in "$root" "$root/rom"; do
	mkdir -p "$dir/etc/gl-switch.d"
	sed -i '/^\/etc\/.*mptun$/d' "$dir$list/mptun-core.list"
	printf '%s\n' /etc/init.d/mptun /etc/config/mptun >>"$dir$list/aw-s2s.list"
	echo '# new defaults' >>"$dir/etc/config/mptun"
done
cp -a "$old/$state" "$root/etc/"
fresh=$root
root=$work/switch-only
cp -a "$fresh" "$root"
run 0 reapply
export FYGC_CORE_ONLY=1
unchanged 0 status
check test "$(grep -c '^recovery review' "$work/out")" = 0
good=$root
for label in unsealed-switch old-manager stale-list; do
	root=$work/switch-$label
	cp -a "$good" "$root"
	case "$label" in
	unsealed-switch) sed -i '/^format=/d; /^sha256=/d' "$root/$state/state" ;;
	old-manager) mkdir -p "$root/usr/lib/opkg/info" ;;
	stale-list) for dir in "$root" "$root/rom"; do echo "$switch" >>"$dir$list/aw-s2s.list"; done ;;
	esac
	unchanged 13 restore
done
root=$good
run 0 restore
check test ! -e "$root$switch"
check test ! -e "$root/$state"
check cmp -s "$root/etc/init.d/mptun" "$root/rom/etc/init.d/mptun"
unset FYGC_CORE_ONLY
root=$fresh
label=goodpas-duplicate
echo "# generated on first boot" >>"$root/etc/config/mptun"
run 0 reapply
good=$root
export FYGC_CORE_ONLY=1
unchanged 13 restore
unchanged 0 status
check grep -qx 'recovery review' "$work/out"
unset FYGC_CORE_ONLY
unchanged 0 restore --keep-duplicates --dry-run
check grep -qxF "WOULD retired $switch" "$work/out"
check grep -q 'additional-copy' "$work/out"
check test "$(grep -c missing-in-image "$work/out")" = 0
for label in stale-owner missing-owner live-owner foreign-link; do
	root=$work/$label
	cp -a "$good" "$root"
	case "$label" in
	stale-owner) echo "$switch" >>"$root/rom$list/aw-s2s.list" ;;
	missing-owner) rm "$root/rom$list/aw-s2s.list" ;;
	live-owner) sed -i '/init.d/d' "$root$list/aw-s2s.list" ;;
	foreign-link) ln -s missing "$root$switch"; unchanged 3 restore --keep-duplicates; continue ;;
	esac
	unchanged 0 restore --keep-duplicates --dry-run
	check grep -qxF "WOULD put $switch missing-in-image" "$work/out"
	unchanged 13 restore --keep-duplicates
done
root=$good
label=preserve-both
cp "$root/$state/saved/etc/config/mptun.fygc-1" "$work/new-defaults"
run 0 restore --keep-duplicates
check test ! -e "$root$switch"
check cmp -s "$root/etc/config/mptun" "$old/$state/saved/etc/config/mptun"
check cmp -s "$root/etc/gl-fygc-conflicts/saved/etc/config/mptun.fygc-1" "$work/new-defaults"
printf '%s: %s migration checks passed\n' "$shell" "$n"
