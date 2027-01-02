#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# mkfixture.sh: build a synthetic router root tree for the gl-fygc-helper tests.
#
# usage: mkfixture.sh <empty dir> <opkg|apk> <variant>
# variants: stock removed partial linkonly none dependent noversion nopm nodb
#
# Every file holds dummy text written here; nothing is copied from a firmware image.

set -eu
umask 022

if [ "$#" -ne 3 ]; then
	printf 'usage: mkfixture.sh <dir> <opkg|apk> <variant>\n' >&2
	exit 2
fi
D=$1
PM=$2
VARIANT=$3

case "$PM" in
opkg | apk) ;;
*)
	printf 'mkfixture: unknown package manager: %s\n' "$PM" >&2
	exit 2
	;;
esac
case "$VARIANT" in
stock|removed|partial|linkonly|none|dependent|noversion|nopm|nodb|booted|v2ray-mptun|v2ray-other|stray|bound|mesh|goodpas-on|s2s-on|ddns-on|hwswitch|changed-bin|changed-etc|extra|escape|badpath|dirpath|norom|nomarker|lowspace|half-removed|half-restored|upgraded) ;;
*)
	printf 'mkfixture: unknown variant: %s\n' "$VARIANT" >&2
	exit 2
	;;
esac
[ -d "$D" ] || {
	printf 'mkfixture: not a directory: %s\n' "$D" >&2
	exit 2
}

# Only an empty test directory can acquire the synthetic marker.
for entry in "$D"/* "$D"/.[!.]* "$D"/..?*; do
	if [ -e "$entry" ] || [ -L "$entry" ]; then printf 'mkfixture: nonempty directory\n' >&2; exit 2; fi
done

NL='
'
CORE_FILES=""
CORE_LINKS=""

mkdir -p "$D/etc/init.d" "$D/etc/rc.d" "$D/etc/config" "$D/tmp" "$D/rom"
: >"$D/.fygc-synthetic-fixture"
if [ "$PM" = opkg ]; then
	LISTDIR="$D/usr/lib/opkg/info"
	DB="$D/usr/lib/opkg/status"
else
	LISTDIR="$D/lib/apk/packages"
	DB="$D/lib/apk/db/installed"
	mkdir -p "$D/lib/apk/db"
fi
mkdir -p "$LISTDIR"
: >"$DB"
printf '9.9.9\n' >"$D/etc/glversion"

# addpkg <name> <core|other> <dependency name or -> <path>...
# Creates the files, the list file and the database stanza. The one dependency gets a version
# constraint; the apk stanza also carries an item with a conflict marker and a shared-object item.
addpkg() {
	name=$1
	kind=$2
	dep=$3
	shift 3
	: >"$LISTDIR/$name.list"
	for p in "$@"; do
		mkdir -p "$D${p%/*}"
		printf 'dummy content of %s\n' "$p" >"$D$p"
		printf '%s\n' "$p" >>"$LISTDIR/$name.list"
		[ "$kind" = core ] && CORE_FILES="$CORE_FILES$p$NL"
	done
	if [ "$PM" = opkg ]; then
		{
			printf 'Package: %s\n' "$name"
			printf 'Version: 1.0-1\n'
			if [ "$dep" = - ]; then
				printf 'Depends: libc\n'
			else
				printf 'Depends: libc, %s (>= 1.0), libgcc\n' "$dep"
			fi
			printf 'Status: install user installed\n\n'
		} >>"$DB"
	else
		{
			printf 'P:%s\n' "$name"
			printf 'V:1.0-r1\n'
			if [ "$dep" = - ]; then
				printf 'D:libc\n'
			else
				printf 'D:libc %s>=1.0 !conflicting so:libx.so.1\n' "$dep"
			fi
			printf 'p:%s-any\n\n' "$name"
		} >>"$DB"
	fi
}

# link <service> <NN> <core|other>
link() {
	ln -s "../init.d/$1" "$D/etc/rc.d/S$2$1"
	[ "$3" != core ] || CORE_LINKS="$CORE_LINKS$D/etc/rc.d/S$2$1$NL"
}

config() {
	printf "config %s '%s'\n\toption %s '%s'\n" "$2" "$3" "$4" "$5" >"$D/etc/config/$1"
}
config gl-mesh base mesh enabled 0
config switch-button main controls func none
if [ "$VARIANT" != none ]; then
	addpkg gl-sdk4-cloud core - /usr/bin/gl-cloud /etc/init.d/gl-cloud /etc/config/gl-cloud \
		/etc/init.d/gl-alarm /usr/bin/alarm_event_report /usr/lib/gl-cloud/a.lua /usr/lib/gl-cloud/b.lua \
		/etc/uci-defaults/50_cloud
	config gl-cloud cloud cloud enable 1
	printf "\toption bindtime '1700000000'\n\toption token 'SECRET-CANARY-7731'\n" >>"$D/etc/config/gl-cloud"
	addpkg gl-sdk4-ui-cloud core gl-sdk4-cloud /usr/share/ui/cloud.js
	addpkg gl-sdk4-rtty core rtty-openssl /usr/lib/rtty/ui.lua /etc/config/rtty /etc/uci-defaults/50_rtty
	config rtty settings general ssh_en 1
	printf "\toption web_en '1'\n" >>"$D/etc/config/rtty"
	addpkg rtty-openssl core - /usr/sbin/rtty /etc/init.d/rtty
	addpkg lua-eco-mqtt core - /usr/lib/lua/eco/mqtt.lua
	addpkg gl-sdk4-s2s core - /etc/init.d/gl_s2s /usr/lib/s2s/s2s.lua /etc/config/gl_s2s
	config gl_s2s settings global enable 0
	addpkg aw-s2s core - /usr/bin/aw-s2s
	case "$VARIANT" in
	v2ray-mptun) addpkg v2ray-core core - /usr/bin/mptun /etc/init.d/mptun /etc/config/mptun ;;
	stray) ;;
	*) addpkg mptun-core core - /usr/bin/mptun /etc/init.d/mptun /etc/config/mptun ;;
	esac
	config mptun settings global enable 0
	link gl-cloud 99 core
	link gl-alarm 90 core
	link rtty 99 core
	link mptun 89 core
	link gl_s2s 95 core
	addpkg gl-sdk4-ddns ddns - /usr/bin/ddns-gl /etc/init.d/gl_ddns /etc/config/gl_ddns
	config gl_ddns settings glddns enabled 0
	addpkg gl-sdk4-ui-dynamicdns ddns - /usr/share/ui/ddns.js
	link gl_ddns 95 other
	ln -s ../init.d/gl_ddns "$D/etc/rc.d/K10gl_ddns"
	for svc in mptun gl_s2s rtty gl-cloud gl-alarm gl_ddns; do
		[ -f "$D/etc/init.d/$svc" ] || continue
		cat >"$D/etc/init.d/$svc" <<'INIT'
#!/bin/sh
root=${0%/etc/init.d/*}
if [ "$1" = stop ] && [ -s "$root/tmp/boot-pipe" ]; then
	IFS= read -r pipe <"$root/tmp/boot-pipe" || exit 90
	for fd in /proc/$$/fd/*; do
		if [ "$(readlink "$fd")" = "$pipe" ]; then : >"$root/tmp/stop-pipe"; fi
	done
	: >"$root/tmp/checked-pipe"
fi
printf '%s %s\n' "${0##*/}" "$1" >>"$root/tmp/fygc-calls"
if [ "$1" = stop ]; then rm -f "$root/tmp/procd-${0##*/}"; fi
if [ "${0##*/}" = gl-cloud ] && [ "$1" = stop ]; then
	rm -f "$root/etc/mptun/mpnet.json" "$root/etc/mptun/mpnet_conf"
fi
INIT
		chmod 755 "$D/etc/init.d/$svc"
	done
	chmod 750 "$D/etc/uci-defaults/50_rtty"
fi

addpkg bar-lib other - /usr/lib/libbar.so
if [ "$VARIANT" = stray ]; then
	addpkg foo-base other bar-lib /usr/bin/foo /etc/init.d/openvpn_init_tap_s2s /usr/bin/mptun
else
	addpkg foo-base other bar-lib /usr/bin/foo /etc/init.d/openvpn_init_tap_s2s
fi
link openvpn_init_tap_s2s 12 other
for near in S95gl_s2s_old S9rtty S100rtty S99gl-cloud.bak; do
	ln -s ../init.d/rtty "$D/etc/rc.d/$near"
done
case "$VARIANT" in
dependent) addpkg foo-extra other gl-sdk4-cloud /usr/bin/foo-extra ;;
v2ray-other) addpkg v2ray-core other - /usr/bin/v2ray ;;
esac

for dir in etc usr lib; do
	[ ! -d "$D/$dir" ] || cp -Rp "$D/$dir" "$D/rom/"
done
# Runtime credentials and the initialized rtty section are not ROM defaults.
if [ -f "$D/rom/etc/config/gl-cloud" ]; then
	sed -i '/token/d;/bindtime/d' "$D/rom/etc/config/gl-cloud"
	: >"$D/rom/etc/config/rtty"
fi
case "$VARIANT" in
booted) rm -f "$D"/etc/uci-defaults/* "$D/etc/rc.d/S99rtty" ;;
mesh) config gl-cloud cloud cloud enable 1; config gl-mesh base mesh enabled 1 ;;
goodpas-on) config mptun settings global enable 1 ;;
s2s-on) config gl_s2s settings global enable 1 ;;
ddns-on) config gl_ddns settings glddns enabled 1 ;;
hwswitch) config switch-button main controls func GoodPAS ;;
changed-bin) printf 'changed binary\n' >>"$D/usr/sbin/rtty" ;;
changed-etc) printf '# changed\n' >>"$D/etc/init.d/rtty"; chmod 751 "$D/etc/init.d/rtty"
	printf '# changed\n' >>"$D/etc/uci-defaults/50_rtty" ;;
extra) mkdir -p "$D/etc/mptun"
	printf 'EXTRA-CANARY-8149\n' >"$D/etc/mptun/mp_token"
	printf 'extra\n' >"$D/etc/mptun/mpnet.json"
	printf 'extra2\n' >"$D/etc/mptun/mpnet_conf" ;;
escape) mkdir -p "$D.outside"; printf 'untouched\n' >"$D.outside/canary"
	ln -s "$D.outside" "$D/etc/outside"; printf '/etc/outside/canary\n' >>"$LISTDIR/gl-sdk4-cloud.list" ;;
badpath) printf 'usr/bin/x\n/usr/../etc/x\n/usr/bin/a b\n' >>"$LISTDIR/gl-sdk4-cloud.list" ;;
dirpath) printf '/usr/bin\n' >>"$LISTDIR/gl-sdk4-cloud.list" ;;
norom) rm -rf "$D/rom"; mkdir "$D/rom" ;;
nomarker) rm -f "$D/.fygc-synthetic-fixture" ;;
half-removed)
	state=$D/etc/gl-fygc-helper
	mkdir -m 700 "$state" "$state/saved"
	printf 'phase=removing\nengine=0.2.0\nfirmware=9.9.9\noptions=core\n' >"$state/state"
	# Build exactly half the full stock journal (rounded down), without running the engine.
	total=$(printf '%s%s' "$CORE_FILES" "$CORE_LINKS" | awk 'NF{n++} END{print n}')
	n=0
	while IFS= read -r p; do
		case "$p" in ''|/etc/config/*) continue ;; /etc/uci-defaults/*) k=U ;; *) k=F ;; esac
		printf '%s\t%s\n' "$k" "$p" >>"$state/manifest"; rm -f "$D$p"
		n=$((n+1)); [ "$n" -lt "$((total/2))" ] || break
	done <<END
$CORE_FILES
END
	[ "$n" -eq "$((total/2))" ] ;;
removed | linkonly)
	printf '%s' "$CORE_FILES" | while IFS= read -r p; do
		[ -n "$p" ] && rm -f "$D$p"
	done
	printf '%s' "$CORE_LINKS" | while IFS= read -r l; do
		[ -n "$l" ] || continue
		[ "$VARIANT" = linkonly ] && [ "${l##*/}" = S99gl-cloud ] && continue
		rm -f "$l"
	done
	;;
partial)
	rm -f "$D/usr/bin/gl-cloud"
	;;
noversion)
	rm -f "$D/etc/glversion"
	;;
nopm)
	rm -rf "$D/usr/lib/opkg" "$D/lib/apk"
	;;
nodb)
	rm -f "$DB"
	;;
esac
exit 0
