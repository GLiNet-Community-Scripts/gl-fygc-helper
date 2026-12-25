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
	check test "$rc" = 3
	check grep -qxF "gl-fygc-helper: $1 layout changed during restore" "$work/err"
	check grep -qxF phase=restoring "$root/$state/state"
	check cmp -s "$root$2" "$root/rom$2"
	cp -p "$root/rom$3" "$root$3"
	run 0 restore
	check test ! -e "$root/$state"
}
pm=opkg
list=/usr/lib/opkg/info
# A vendor first-boot migration adds one global option to a retained
# configuration. Model the actual UCI whitespace using only synthetic values.
mptun=/etc/config/mptun
compat=/etc/uci-defaults/51-aw_upgrade_compat.sh
label=sync-source
image 5.4 cloud sync-source
printf "\nconfig mptun 'global'\n\toption enable '0'\n\toption setting 'owner'\n\nconfig peer 'other'\n\toption name 'test'\n\n" >"$root$mptun"
run 0 remove --yes
sync_source=$root
original=$sync_source/$state/saved$mptun
image 5.4 cloud sync-target
for dir in "$root" "$root/rom"; do
	sed -i '\|^/etc/config/mptun$|d' "$dir$list/mptun-core.list"
	printf '%s\n' "$mptun" "$compat" >>"$dir$list/aw-s2s.list"
done
printf "    uci -q set mptun.global.need_sync='1'\n" >"$root/rom$compat"
cp -a "$sync_source/$state" "$root/etc/"
{
	head -n 4 "$original"
	printf "\toption need_sync '1'\n"
	tail -n +5 "$original"
} >"$root$mptun"
sync_target=$root
interrupt_reapply() {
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
	check grep -q "^sha256=" "$root/$state/state"
}
for label in sync-only manual interrupted-manual interrupted-boot; do
	root=$work/$label
	cp -a "$sync_target" "$root"
	case "$label" in interrupted-*) interrupt_reapply ;; esac
	case "$label" in
	*manual) unchanged 0 remove --yes --dry-run; run 0 remove --yes ;;
	*) run 0 reapply ;;
	esac
	check test ! -e "$root/$state/saved$mptun.fygc-1"
	check cmp -s "$original" "$root/$state/saved$mptun"
	unchanged 0 reapply
	export FYGC_CORE_ONLY=1
	unchanged 0 restore --dry-run
	run 0 restore
	check cmp -s "$original" "$root$mptun"
	check test ! -e "$root/$state"
	unset FYGC_CORE_ONLY
done

# Every other change must survive as an independent copy. A previously set
# flag is a real preference even if the first-boot script would replace it.
for label in changed-value changed-tail changed-mode wrong-flag wrong-section repeated malformed \
	missing-script wrong-script missing-owner neither-owner manual-changed duplicate-owner existing-flag malformed-source; do
	root=$work/sync-$label
	cp -a "$sync_target" "$root"
	expected=$original
	case "$label" in
	changed-value|manual-changed) sed -i 's/owner/changed/' "$root$mptun" ;;
	changed-tail) sed -i 's/test/updated/' "$root$mptun" ;;
	changed-mode) chmod 600 "$root$mptun" ;;
	wrong-flag) sed -i "s/need_sync '1'/need_sync '0'/" "$root$mptun" ;;
	wrong-section)
		{
			head -n 7 "$original"
			printf "\toption need_sync '1'\n"
			tail -n +8 "$original"
		} >"$root$mptun" ;;
	repeated) sed -i '/need_sync/p' "$root$mptun" ;;
	malformed) sed -i "s/need_sync '1'/need_sync 1/" "$root$mptun" ;;
	missing-script) rm "$root/rom$compat" ;;
	wrong-script) sed -i "s/need_sync='1'/need_sync='0'/" "$root/rom$compat" ;;
	missing-owner) sed -i '\|^/etc/config/mptun$|d' "$root/rom$list/aw-s2s.list" ;;
	neither-owner) for dir in "$root" "$root/rom"; do sed -i '/51-aw_upgrade_compat/d' "$dir$list/aw-s2s.list"; done ;;
	duplicate-owner) for dir in "$root" "$root/rom"; do echo "$compat" >>"$dir$list/aw-s2s.list"; done ;;
	existing-flag|malformed-source)
		# Add exactly the otherwise accepted line, but to an ineligible original.
		other=$root
		image 5.4 cloud "source-$label"
		if [ "$label" = existing-flag ]; then
			sed "s/setting 'owner'/need_sync '0'/" "$original" >"$root$mptun"
			sed -i "s/setting 'owner'/need_sync '0'/" "$other$mptun"
		else
			sed "s/setting 'owner'/setting owner/" "$original" >"$root$mptun"
			sed -i "s/setting 'owner'/setting owner/" "$other$mptun"
		fi
		run 0 remove --yes
		expected=$root/$state/saved$mptun
		mv "$other/$state" "$work/unused-$label"
		cp -a "$root/$state" "$other/etc/"
		root=$other ;;
	esac
	cp "$root$mptun" "$work/expected-sync"
	if [ "$label" = manual-changed ]; then run 0 remove --yes; else run 0 reapply; fi
	check cmp -s "$expected" "$root/$state/saved$mptun"
	check cmp -s "$work/expected-sync" "$root/$state/saved$mptun.fygc-1"
	export FYGC_CORE_ONLY=1
	unchanged 13 restore
	check grep -qxF 'check recovery review' "$work/out"
	unset FYGC_CORE_ONLY
	if [ "$label" = changed-tail ]; then
		run 0 restore --keep-duplicates
		check cmp -s "$expected" "$root$mptun"
		check cmp -s "$work/expected-sync" "$root/etc/gl-fygc-conflicts/saved$mptun.fygc-1"
	fi
done

label=mqtt-transition
module=$lua/5.3/eco/mqtt.lua
binary=$lua/5.3/eco/core/mqtt.so
owner=$list/lua-eco-mqtt.list
for layout in binary lua; do
	image 5.3 gl "mqtt-$layout"
	for dir in "$root" "$root/rom"; do
		printf '%s\n' "$module" >"$dir$owner"
		if [ "$layout" = binary ]; then
			mkdir -p "$dir${binary%/*}"
			echo synthetic >"$dir$binary"
			echo "$binary" >>"$dir$owner"
		fi
	done
	if [ "$layout" = binary ]; then
		run 0 remove --yes
		source_root=$root
	fi
done
cp -a "$source_root/$state" "$root/etc/"
run 0 reapply
export FYGC_CORE_ONLY=1
unchanged 0 restore --dry-run
check grep -qxF "WOULD retired $binary" "$work/out"
good=$root
for label in stale-live stale-rom missing-lua changed-lua no-seal other-manager foreign-binary unrelated-source; do
	root=$work/mqtt-$label
	cp -a "$good" "$root"
	case "$label" in
	stale-live) echo "$binary" >>"$root$owner" ;;
	stale-rom) echo "$binary" >>"$root/rom$owner" ;;
	missing-lua) rm "$root/rom$module" ;;
	changed-lua) echo foreign >"$root$module" ;;
	no-seal) sed -i '/^format=/d; /^sha256=/d' "$root/$state/state" ;;
	other-manager) mkdir -p "$root/lib/apk/packages" ;;
	foreign-binary) mkdir -p "$root${binary%/*}"; echo foreign >"$root$binary" ;;
	unrelated-source) rm "$root/rom/usr/sbin/rtty" ;;
	esac
	case "$label" in
	other-manager) unchanged 3 status; check grep -qF 'package manager not determined' "$work/err" ;;
	changed-lua) unchanged 0 status; check grep -qxF 'state partial' "$work/out" ;;
	*) unchanged 0 status; check grep -qxF 'recovery review' "$work/out" ;;
	esac
	unchanged 13 restore
	check grep -qxF 'check recovery review' "$work/out"
done
recheck_owner MQTT "$module" "$owner"
root=$good
export FYGC_CORE_ONLY=1
label=mqtt-restore
run 0 restore
check cmp -s "$root$module" "$root/rom$module"
check test ! -e "$root$binary"
check test ! -e "$root/$state"
unset FYGC_CORE_ONLY

# Keep Settings across the opkg AstroWarp move within Lua 5.3.
label=astrowarp-4.6.8-to-4.7.4
old_module=$lua/5.3/gl/astrowarp.lua
new_module=$lua/5.3/cloud/astrowarp.lua
cloud_list=$list/gl-sdk4-cloud.list
image 5.3 gl astrowarp-old
for dir in "$root" "$root/rom"; do echo 4.6.8 >"$dir/etc/glversion"; done
run 0 remove --yes
old=$root
check grep -qxF "$(printf 'F\t%s' "$old_module")" "$old/$state/manifest"
image 5.3 cloud astrowarp-new
for dir in "$root" "$root/rom"; do echo 4.7.4 >"$dir/etc/glversion"; done
cp -a "$old/$state" "$root/etc/"
run 0 reapply
check grep -qxF "$(printf 'F\t%s' "$new_module")" "$root/$state/manifest"
good=$root
export FYGC_CORE_ONLY=1
unchanged 0 status
check grep -qxF 'state removed' "$work/out"
check test "$(grep -c '^recovery review$' "$work/out")" = 0
unchanged 0 restore --dry-run
check grep -qxF "WOULD retired $old_module" "$work/out"
check grep -qxF "WOULD put $new_module ok" "$work/out"
check test "$(grep -c 'missing-in-image' "$work/out")" = 0
for label in missing-source changed-copy changed-mode stale-owner duplicate-owner list-mismatch wrong-owner unsealed apk-present apk-live old-present unrelated-source; do
	root=$work/astrowarp-$label
	cp -a "$good" "$root"
	case "$label" in
	missing-source) rm "$root/rom$new_module" ;;
	changed-copy) mkdir -p "$root${new_module%/*}"; echo foreign >"$root$new_module" ;;
	changed-mode)
		mkdir -p "$root${new_module%/*}"
		cp "$root/rom$new_module" "$root$new_module"
		chmod 0700 "$root$new_module" ;;
	stale-owner) for dir in "$root" "$root/rom"; do echo "$old_module" >>"$dir$cloud_list"; done ;;
	duplicate-owner) for dir in "$root" "$root/rom"; do echo "$new_module" >>"$dir$cloud_list"; done ;;
	list-mismatch) echo /usr/bin/synthetic >>"$root$cloud_list" ;;
	wrong-owner)
		for dir in "$root" "$root/rom"; do
			sed -i '\|^/usr/local/lib/lua/5\.3/cloud/astrowarp\.lua$|d' "$dir$cloud_list"
			echo "$new_module" >>"$dir$list/lua-eco-mqtt.list"
		done ;;
	unsealed) sed -i '/^format=/d; /^sha256=/d' "$root/$state/state" ;;
	apk-present) mkdir -p "$root/rom/lib/apk/packages" ;;
	apk-live) mkdir -p "$root/lib/apk/packages" ;;
	old-present) echo foreign >"$root$old_module" ;;
	unrelated-source) rm "$root/rom/usr/sbin/rtty" ;;
	esac
	unchanged 13 restore
	check grep -qxF 'check recovery review' "$work/out"
done

recheck_owner AstroWarp "$new_module" "$cloud_list"
root=$good
label=astrowarp-restore
export FYGC_CORE_ONLY=1
run 0 restore
check cmp -s "$root$new_module" "$root/rom$new_module"
check test ! -e "$root$old_module"
check test ! -e "$root/$state"
unchanged 0 status
check grep -qxF 'state stock' "$work/out"
unset FYGC_CORE_ONLY

# Carry the same sealed journal across successive upgrades. The old 5.3 paths
# can include either or both AstroWarp names and an optional native MQTT file.
for label in fresh47 chained mqtt-direct mqtt-chain missing-client missing-cloud; do
	case "$label" in
	fresh47) image 5.3 cloud fresh47; run 0 remove --yes; retired=3 ;;
	chained) root=$old; retired=4 ;;
	mqtt-direct|mqtt-chain) root=$source_root; retired=4 ;;
	missing-client|missing-cloud)
		# Three files, but the two AstroWarp records must not stand in for a required file.
		image 5.3 cloud "$label"
		case "$label" in missing-client) omit=$module ;; *) omit=$lua/5.3/gl/cloud.so ;; esac
		for dir in "$root" "$root/rom"; do
			rm "$dir$omit"
			sed -i "\\|^$omit\$|d" "$dir$owner" "$dir$cloud_list"
			echo synthetic >"$dir$old_module"
			echo "$old_module" >>"$dir$cloud_list"
		done
		run 0 remove --yes ;;
	esac
	prev=$root
	if [ "$label" = mqtt-chain ]; then
		image 5.3 gl chain46
		for dir in "$root" "$root/rom"; do echo "$module" >"$dir$owner"; done
		cp -a "$prev/$state" "$root/etc/"
		run 0 reapply
		prev=$root
	fi
	case "$label" in
	chained|mqtt-chain)
		image 5.3 cloud "$label-47"
		for dir in "$root" "$root/rom"; do echo "$module" >"$dir$owner"; done
		cp -a "$prev/$state" "$root/etc/"
		run 0 reapply
		prev=$root
		if [ "$label" = mqtt-chain ]; then
			retired=5
			root=$work/combined-restore
			cp -a "$prev" "$root"
			export FYGC_CORE_ONLY=1
			unchanged 0 restore --dry-run
			check grep -qxF "WOULD retired $binary" "$work/out"
			check grep -qxF "WOULD retired $old_module" "$work/out"
			run 0 restore
			check test ! -e "$root/$state"
			unset FYGC_CORE_ONLY
		fi ;;
	esac
	image 5.4 cloud "$label-54"
	cp -a "$prev/$state" "$root/etc/"
	run 0 reapply
	export FYGC_CORE_ONLY=1
	case "$label" in
	missing-*) unchanged 13 restore; check grep -qxF 'check recovery review' "$work/out"
		unset FYGC_CORE_ONLY; continue ;;
	esac
	unchanged 0 status
	check test "$(grep -c '^recovery review' "$work/out")" = 0
	unchanged 0 restore --dry-run
	check test "$(grep -c '^WOULD retired /usr/local/lib/lua/5.3/' "$work/out")" = "$retired"
	check test "$(grep -c 'missing-in-image' "$work/out")" = 0
	if [ "$label" = mqtt-chain ]; then
		good=$root
		for stale in "$owner" "$cloud_list"; do
			root=$work/chain-${stale##*/}
			cp -a "$good" "$root"
			cp "$prev$stale" "$root/rom$stale"
			unchanged 13 restore
			check grep -qxF 'check recovery review' "$work/out"
		done
		root=$good
	fi
	run 0 restore
	check test ! -e "$root/$state"
	check test ! -e "$root$lua/5.3"
	for path in gl/cloud.so cloud/astrowarp.lua eco/mqtt.lua; do
		check cmp -s "$root$lua/5.4/$path" "$root/rom$lua/5.4/$path"
	done
	unset FYGC_CORE_ONLY
done

# MT3000 4.7.4 to 4.8.1. image supplies astrowarp.lua. These are the
# remaining observed names owned by gl-sdk4-cloud in both Lua generations.
cloud53='base bluetooth brands clients ethernet1 ethernet2 firewall goodcloud
iot lan light modem ota ovpn_client ovpn_server port_forward repeater router
security system tethering thread thread_utils utils vpn_policy wg_client wg_server wifi'
cloud54="$cloud53 mcu safe"
cloud_files() {
	for dir in "$root" "$root/rom"; do
		for name in $2; do
			path=$lua/$1/cloud/$name.lua
			echo "synthetic $path" >"$dir$path"
			echo "$path" >>"$dir$cloud_list"
		done
	done
}
# The opkg dashboard package changed names between 4.8.1 and 4.11.5.
ui_paths() {
	for locale in de it es ja en zh-cn zh-tw; do
		printf '/www/i18n/gl-sdk4-ui-%s.%s.json\n' "$1" "$locale"
	done
	printf '/www/views/gl-sdk4-ui-%s.common.js.gz\n/usr/share/oui/menu.d/%s.json\n' "$1" "$1"
}
ui_files() {
	for dir in "$root" "$root/rom"; do
		printf 'Package: gl-sdk4-ui-%s\nVersion: 1.0-1\nStatus: install user installed\n\n' "$1" >>"$dir/usr/lib/opkg/status"
		for path in $(ui_paths "$1"); do
			[ "$path" != "${2:-}" ] || continue
			mkdir -p "$dir${path%/*}"
			echo "synthetic $path" >"$dir$path"
			echo "$path" >>"$dir$list/gl-sdk4-ui-$1.list"
		done
	done
}
old_ui=$list/gl-sdk4-ui-astrowarp.list
new_ui=$list/gl-sdk4-ui-goodpas.list
menu=/usr/share/oui/menu.d/goodpas.json
label=cloud-tree
image 5.3 cloud cloud47
cloud_files 5.3 "$cloud53"
ui_files astrowarp
run 0 remove --yes
previous=$root
image 5.4 cloud cloud48
cloud_files 5.4 "$cloud54"
ui_files astrowarp
cp -a "$previous/$state" "$root/etc/"
run 0 reapply
good=$root
export FYGC_CORE_ONLY=1
unchanged 0 restore --dry-run
check test "$(grep -c '^WOULD retired /usr/local/lib/lua/5.3/cloud/' "$work/out")" = 29
for name in astrowarp $cloud53; do
	check grep -qxF "WOULD retired $lua/5.3/cloud/$name.lua" "$work/out"
done
for label in cloud-owner cloud-replacement; do
	root=$work/$label
	cp -a "$good" "$root"
	case "$label" in
	cloud-owner)
		for dir in "$root" "$root/rom"; do
			sed -i '\|^/usr/local/lib/lua/5\.4/cloud/base\.lua$|d' "$dir$cloud_list"
		done ;;
	cloud-replacement) rm "$root/rom$lua/5.4/cloud/base.lua" ;;
	esac
	unchanged 13 restore
	check grep -qxF 'check recovery review' "$work/out"
done
label=cloud-tree-restore
previous48=$good
root=$work/$label
cp -a "$previous48" "$root"
run 0 restore
check test ! -e "$root/$state"
check test ! -e "$root$lua/5.3"
for name in astrowarp $cloud54; do
	check cmp -s "$root$lua/5.4/cloud/$name.lua" "$root/rom$lua/5.4/cloud/$name.lua"
done
unset FYGC_CORE_ONLY

# Even matching names in the old and new owner lists cannot authorize a
# path outside the observed set.
label=cloud-unknown
image 5.3 cloud unknown47
cloud_files 5.3 'base_extra'
run 0 remove --yes
previous=$root
image 5.4 cloud unknown48
cloud_files 5.4 'base_extra'
cp -a "$previous/$state" "$root/etc/"
run 0 reapply
export FYGC_CORE_ONLY=1
unchanged 13 restore
check grep -qxF 'check recovery review' "$work/out"
unset FYGC_CORE_ONLY

# Carry the same 4.7.4 to 4.8.1 journal to 4.11.5, where safe.lua disappeared.
# Preserve the other observed modules and include the additions to gl-sdk4-cloud.
cloud411="$cloud53 mcu cable cellular ddns dpi ethernet_usb ipv6 kmwan mesh vlan_subnet"
safe=$lua/5.4/cloud/safe.lua
label=cloud-safe-transition
image 5.4 cloud cloud411
cloud_files 5.4 "$cloud411"
ui_files goodpas
cp -a "$previous48/$state" "$root/etc/"
run 0 reapply
good=$root
export FYGC_CORE_ONLY=1
unchanged 0 restore --dry-run
check grep -qxF "WOULD retired $safe" "$work/out"
check test "$(grep -c '^WOULD retired /usr/local/lib/lua/5.4/' "$work/out")" = 1
for path in $(ui_paths astrowarp); do
	check grep -qxF "$(printf 'F\t%s' "$path")" "$root/$state/manifest"
	check grep -qxF "WOULD retired $path" "$work/out"
done
for path in $(ui_paths goodpas); do
	check grep -qxF "$(printf 'F\t%s' "$path")" "$root/$state/manifest"
	check grep -qxF "WOULD put $path ok" "$work/out"
done
for label in old-list old-file no-owner list-mismatch duplicate wrong-locale no-source foreign-copy; do
	root=$work/ui-$label
	cp -a "$good" "$root"
	case "$label" in
	old-list) cp "$previous48$old_ui" "$root/rom$old_ui" ;;
	old-file) echo foreign >"$root/usr/share/oui/menu.d/astrowarp.json" ;;
	no-owner) rm "$root/rom$new_ui" ;;
	list-mismatch) echo /usr/bin/synthetic >>"$root$new_ui" ;;
	duplicate) for dir in "$root" "$root/rom"; do echo "$menu" >>"$dir$new_ui"; done ;;
	wrong-locale)
		for dir in "$root" "$root/rom"; do
			sed -i 's/\.zh-tw\.json$/.zh-hk.json/' "$dir$new_ui"
		done ;;
	no-source) rm "$root/rom/www/views/gl-sdk4-ui-goodpas.common.js.gz" ;;
	foreign-copy) echo foreign >"$root$menu" ;;
	esac
	unchanged 13 restore
	check grep -qxF 'check recovery review' "$work/out"
done
# With a current ROM source the normal restore path still applies.
label='safe-retained'
root=$work/cloud-safe-$label
cp -a "$good" "$root"
echo synthetic >"$root/rom$safe"
for dir in "$root" "$root/rom"; do echo "$safe" >>"$dir$cloud_list"; done
unchanged 0 restore --dry-run
check grep -qxF "WOULD put $safe ok" "$work/out"
for label in unsealed safe-live stale-list unequal-list no-ddns no-mesh changed-copy; do
	root=$work/cloud-safe-$label
	cp -a "$good" "$root"
	case "$label" in
	unsealed) sed -i '/^format=/d; /^sha256=/d' "$root/$state/state" ;;
	safe-live) echo foreign >"$root$safe" ;;
	stale-list) for dir in "$root" "$root/rom"; do echo "$safe" >>"$dir$cloud_list"; done ;;
	unequal-list) echo /usr/bin/synthetic >>"$root$cloud_list" ;;
	no-ddns|no-mesh)
		for dir in "$root" "$root/rom"; do
			sed -i "\\|^/usr/local/lib/lua/5\\.4/cloud/${label#no-}\\.lua\$|d" "$dir$cloud_list"
		done ;;
	changed-copy) echo foreign >"$root$lua/5.4/cloud/mesh.lua" ;;
	esac
	unchanged 13 restore
	check grep -qxF 'check recovery review' "$work/out"
done
recheck_owner 'AstroWarp UI' "$menu" "$new_ui"
recheck_owner 'cloud safe.lua' "$lua/5.4/cloud/mesh.lua" "$cloud_list"
label=cloud-safe-restore
root=$good
export FYGC_CORE_ONLY=1
run 0 restore
check test ! -e "$root/$state"
check test ! -e "$root$safe"
check test ! -e "$root$lua/5.3"
for name in astrowarp $cloud411; do
	check cmp -s "$root$lua/5.4/cloud/$name.lua" "$root/rom$lua/5.4/cloud/$name.lua"
done
for path in $(ui_paths astrowarp); do check test ! -e "$root$path"; done
for path in $(ui_paths goodpas); do check cmp -s "$root$path" "$root/rom$path"; done
unset FYGC_CORE_ONLY

# Neither a subset of the old journal nor a partial replacement set
# establishes the complete rename, even when the owner lists agree.
for label in short-old short-new; do
	image 5.4 cloud "$label-old"
	if [ "$label" = short-old ]; then ui_files astrowarp /usr/share/oui/menu.d/astrowarp.json
	else ui_files astrowarp; fi
	run 0 remove --yes
	previous=$root
	image 5.4 cloud "$label-new"
	if [ "$label" = short-new ]; then ui_files goodpas "$menu"
	else ui_files goodpas; fi
	cp -a "$previous/$state" "$root/etc/"
	run 0 reapply
	export FYGC_CORE_ONLY=1
	unchanged 13 restore
	check grep -qxF 'check recovery review' "$work/out"
	unset FYGC_CORE_ONLY
done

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
	interrupt_reapply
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
