#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# As for unit3.sh, use a private PID namespace and a tmpfs on tests/tmp.
set -eu
case "$*" in dash|'busybox sh') shell=$* ;; *) exit 2 ;; esac
case "$(readlink /proc/1/exe)" in */bwrap) ;; *) exit 2 ;; esac
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "$repo/tests/tmp/migration.XXXXXX")
# Use actual released writers rather than relabelling today's engine.
writers="1.0.0 1.0.1 1.0.2 1.0.3 1.0.4 1.0.5 1.0.6 1.0.7 1.0.8 1.0.9"
for release in $writers; do
	git -C "$repo" show "v$release:src/scripts/gl-fygc-helper" >"$work/$release"
	grep -Fxq "VERSION=\"$release\"" "$work/$release"
done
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
			pkg=gl-sdk4-cloud
			[ "$path" != eco/mqtt.lua ] || pkg='lua-eco-mqtt'
			mkdir -p "$dir$lua/$1/${path%/*}"
			echo "synthetic $1 $path" >"$dir$lua/$1/$path"
			echo "$lua/$1/$path" >>"$dir$list/$pkg.list"
		done
	done
}
# Change the owner list after the replacement is copied. Restore must retain the journal.
recheck_owner() {
	label=$1-recheck
	root=$work/$label
	cp -a "$good" "$root"
	unset FYGC_CORE_ONLY
	rc=0
	# shellcheck disable=SC2086,SC2016
	FYGC_ROOT="$root" MODULE="$2" OWNER="$3" $shell -c '
		mv() {
			command mv "$@" || return 1
			if [ "$2" = "$FYGC_ROOT$MODULE" ]; then
				echo /usr/bin/synthetic >>"$FYGC_ROOT$OWNER"
			fi
		}
		. "$0"
	' "$repo/src/scripts/gl-fygc-helper" restore >"$work/out" 2>"$work/err" || rc=$?
	check test "$rc" = 4
	check test ! -L "$root/etc/rc.d/S99gl-cloud"
	check grep -qxF phase=restoring "$root/$state/state"
	check cmp -s "$root$2" "$root/rom$2"
	cp -p "$root/rom$3" "$root$3"
	run 0 restore
	check test ! -e "$root/$state"
}
for pm in opkg apk; do
	case "$pm" in opkg) list=/usr/lib/opkg/info ;; apk) list=/lib/apk/packages ;; esac
	# A retained UCI file belongs to the interface daemon on some models.
	for owner in orphan shared; do
		label=$pm-$owner
		image 5.4 cloud "$label"
		cfg=/etc/config/mptun
		for tree in "$root" "$root/rom"; do
			rm "$tree$list/mptun-core.list" "$tree$list/aw-s2s.list"
			rm "$tree/usr/bin/mptun" "$tree/etc/init.d/mptun" "$tree/etc/rc.d/S89mptun"
			if [ "$owner" = shared ]; then echo "$cfg" >"$tree$list/mpifd.list"; fi
		done
		rm "$root/rom$cfg"
		cp -p "$root$cfg" "$work/original-config"
		unchanged 5 remove
		unchanged 0 remove --dry-run
		if [ "$owner" = orphan ]; then expected=hide; else expected='preserve unlisted'; fi
		check test "$(grep -F " $cfg" "$work/out")" = "WOULD $expected $cfg"
		run 0 remove --yes
		run 0 verify
		run 0 restore
		if [ "$owner" = orphan ]; then check test ! -e "$root$cfg"
		else check cmp "$work/original-config" "$root$cfg"; fi
	done
	# Upgrade a genuine old record across changing Lua paths and package
	# names, including a retained need_sync option and a new cloud binding.
	for writer in 1.0.6 1.0.7 1.0.8 1.0.9; do
		label=$pm-$writer
		image 5.3 goodpas "$label"
		# shellcheck disable=SC2086
		FYGC_ROOT="$root" $shell "$work/$writer" remove --yes >"$work/out"
		check test -s "$root/$state/saved/etc/config/gl-cloud"
		previous=$root
		image 5.4 cloud "$label-current"
		cp -a "$previous/$state" "$root/etc/"
		cp "$root/etc/config/gl_ddns" "$work/ddns"
		printf "\toption need_sync '1'\n" >>"$root/etc/config/mptun"
		printf "\toption bindtime '1700000000'\n" >>"$root/etc/config/gl-cloud"
		run 0 reapply
		run 0 verify
		check grep -qx options=defaults "$root/$state/state"
		check test -z "$(ls -A "$root/$state/saved")"
		check test ! -s "$root/$state/manifest"
		good=$root
		recheck_owner "$label" "$lua/5.4/cloud/astrowarp.lua" "$list/gl-sdk4-cloud.list"
		root=$good
		run 0 restore
		for path in gl/cloud.so cloud/astrowarp.lua eco/mqtt.lua; do
			check cmp "$root$lua/5.4/$path" "$root/rom$lua/5.4/$path"
		done
		check test ! -e "$root$lua/5.3"
		check cmp "$work/ddns" "$root/etc/config/gl_ddns"
		check cmp "$root/rom/etc/config/mptun" "$root/etc/config/mptun"
		run 0 status
		check grep -qx 'bound no' "$work/out"
	done
	# Exercise the replacement's post-install contract under the old writer's inherited
	# directory lock across all v1.0.x releases.
	for writer in $writers; do
		label=older-writer-$pm-$writer
		image 5.4 cloud "$label"
		src=$repo/src/scripts/gl-fygc-helper
		# shellcheck disable=SC2086
		FYGC_ROOT="$root" $shell "$work/$writer" remove --yes >"$work/out"
		job=/etc/gl_crontabs/crontabs.d/aw_arp_scan
		mkdir -p "$root${job%/*}"
		chmod 755 "$root/etc/gl_crontabs" "$root${job%/*}"
		printf '*/1 * * * * /dummy/retained\n' >"$root$job"
		chmod 755 "$root$job"
		digest=$(sha256sum <"$root$job")
		sed "s/^LEGACY_AW_SHA256=.*/LEGACY_AW_SHA256=${digest%% *}/" "$src" >"$work/replacement"
		replacement_check() {
			# shellcheck disable=SC2086
			FYGC_CORE_ONLY=0 FYGC_ROOT="$root" $shell "$work/replacement" "$1" >"$work/out"
		}
		older_update() (
			exec 9<"$root/etc"
			flock -n 9 || exit 1
			replacement_check status && grep -qx "state $1" "$work/out" || exit 1
			rc=0
			replacement_check verify || rc=$?
			[ "$rc" = "$2" ] || exit 1
			[ "$rc" != 0 ] || grep -q 'pending reapply' "$work/out"
		)
		snapshot >"$work/before"
		check older_update removed 0
		snapshot >"$work/after"
		check cmp -s "$work/before" "$work/after"
		rc=0
		replacement_check verify 9<&- || rc=$?
		check test "$rc" = 1
		table=$root/tmp/gl_crontabs
		live=$table/crontabs.d/aw_arp_scan
		mkdir -m 755 "$table"
		check older_update removed 1
		mkdir -m 755 "$table/crontabs.d"
		cp -p "$root$job" "$live"
		cp "$live" "$table/root"
		chmod 644 "$table/root"
		snapshot >"$work/before"
		check older_update removed 0
		snapshot >"$work/after"
		check cmp -s "$work/before" "$work/after"
		replacement_check status 9<&-
		check grep -qx 'state partial' "$work/out"
		rc=0
		replacement_check verify 9<"$root/etc" || rc=$?
		check test "$rc" = 1
		printf 'extra line\n' >>"$table/root"
		check older_update partial 1
		cp "$root$job" "$table/root"
		printf 'changed job\n' >"$live"
		check older_update partial 1
		cp "$root$job" "$live"
		chmod 777 "$live"
		check older_update partial 1
		chmod 755 "$live"
		# shellcheck disable=SC2086
		FYGC_ROOT="$root" $shell "$work/replacement" reapply >"$work/out"
		check test ! -e "$root$job"
		check test ! -e "$root/$state/saved$job"
		check test ! -e "$live"
		check test ! -s "$table/root"
		check replacement_check verify 9<&-
	done
done
echo "PASS $shell $n migration checks"
