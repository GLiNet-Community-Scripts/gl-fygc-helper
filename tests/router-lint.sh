#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Exercise the engine's applets against throwaway files. UCI's private configuration and
# delta directories both live in this scratch tree. Only signal 0 is sent, to this shell.
# The trial runner calls these shell functions by name.
# shellcheck disable=SC2317
set -u
umask 077
dir=$(mktemp -d "${TMPDIR:-/tmp}/fygc-lint.XXXXXX") || exit 1
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
bad=0
trial() {
	name=$1; shift
	if "$@" >/dev/null 2>&1; then printf 'ok %s\n' "$name"
	else printf 'FAIL %s trial returned %s\n' "$name" "$?"; bad=1; fi
}
printf 'sample\n' >"$dir/file" || exit 1
trial mkdir mkdir -p "$dir/etc/config"
trial cp cp -p "$dir/file" "$dir/copy"
compare() {
	cmp -s "$dir/file" "$dir/copy" || return 1
	printf 'sam' >"$dir/prefix" || return 1
	diff=$(cmp -l "$dir/prefix" "$dir/file" 2>/dev/null); rc=$?
	[ "$rc" = 1 ] && [ -z "$diff" ] || return 1
	printf 'bad' >"$dir/prefix" || return 1
	diff=$(cmp -l "$dir/prefix" "$dir/file" 2>/dev/null); rc=$?
	[ "$rc" = 1 ] && [ -n "$diff" ]
}
trial cmp compare
writer_lock() (
	exec 9<"$dir" || exit 1
	flock -n 9 || exit 1
	( exec 8<"$dir"; flock -n 8 ) && exit 1
	exec 9<&-
	( exec 8<"$dir"; flock -n 8 )
)
trial flock writer_lock
guard_probe() (
	cd "$dir" || exit 1
	# shellcheck disable=SC3013
	(cd -P control && [ . -ef /proc/$$/fd/9 ] && chmod g-w .) || exit 1
	attrs=$(ls -ldn control) || exit 1
	[ "${attrs%% *}" = drwxr-xr-x ] || exit 1
	tar -czf probe.tgz file && tar -tzf probe.tgz | grep -qxF file || exit 1
	tar -xzOf probe.tgz file | cmp -s file -
)
mkdir "$dir/control" && chmod 775 "$dir/control" || exit 1
# The engine opens the lock descriptor in the main shell, before forking.
exec 9<"$dir/control"
trial guard guard_probe
receipt_probe() {
	# The package hook must recognize the parent's lock without inheriting either descriptor.
	if grep -q 'FLOCK.*WRITE' /proc/$$/fdinfo/9; then return 1; fi
	flock -n 9 || return 1
	exec 8>"$dir/receipt"
	(exec sh -ec '
		grep -q "FLOCK.*WRITE" "/proc/$PPID/fdinfo/9"
		test "/proc/$PPID/fd/9" -ef "$1/control"
		test "$(readlink "/proc/$PPID/fd/8")" = "$1/receipt"
		echo ok >"/proc/$PPID/fd/8"
	' sh "$dir" 8>&- 9<&-) || return 1
	exec 8>&-
	[ "$(cat "$dir/receipt")" = ok ]
}
trial package-receipt receipt_probe
exec 9<&-
trial mv mv "$dir/copy" "$dir/moved"
cache_move() (
	mkdir -p "$dir/source/cache" "$dir/target" || exit 1
	cd -P "$dir/source/cache" && echo original >marker || exit 1
	mv -n "$dir/source/cache" "$dir/target/" || exit 1
	# shellcheck disable=SC3013
	[ . -ef "$dir/target/cache" ] && [ ! -e "$dir/source/cache" ] || exit 1
	mkdir "$dir/source/cache" && echo incoming >"$dir/source/cache/marker" || exit 1
	# Some implementations silently skip a collision. Check both directories.
	mv -n "$dir/source/cache" "$dir/target/" || :
	# shellcheck disable=SC3013
	[ . -ef "$dir/target/cache" ] && [ ! -e "$dir/target/cache/cache" ] &&
		grep -qx original marker && grep -qx incoming "$dir/source/cache/marker"
)
trial cache-move cache_move
trial chmod chmod 600 "$dir/moved"
trial ln ln -s file "$dir/link"
read_link() { [ "$(readlink "$dir/link")" = file ]; }
trial readlink read_link
trial ls ls -ldn "$dir/moved"
trial df df -k /
length() { [ "$(wc -c <"$dir/file")" -eq 7 ]; }
trial wc length
translate() { [ "$(printf 'a\000b\nc' | tr '\000\n' '\n\001')" = "$(printf 'a\nb\001c')" ]; }
trial tr translate
# Both comparison inputs are read-only.
# shellcheck disable=SC2094
retained_metadata() {
	tr -d '\000' <"$dir/file" | cmp -s "$dir/file" - || return 1
	awk '{print}' "$dir/file" | cmp -s "$dir/file" - || return 1
	uid=$(id -u) || return 1
	attrs=$(ls -ldn "$dir") || return 1
	printf '%s\n' "$attrs" | awk -v uid="$uid" '$1=="drwx------" && $3==uid {ok=1} END{exit !ok}'
}
trial retained-metadata retained_metadata
digest_sample() {
	digest=$(printf abc | sha256sum) || return 1
	[ "${digest%% *}" = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' ]
}
trial sha256sum digest_sample
trial logger logger -t gl-fygc-helper 'Applet check'
trial grep grep -qxF sample "$dir/file"
# Dollar-zero belongs to awk.
# shellcheck disable=SC2016
trial awk awk -F x '$0=="sample" {found=1} END{exit !found}' "$dir/file"
# The ownership pass uses awk to read package lists named on stdin.
inventory_probe() {
	printf '%s\n' "$dir/file" | awk '
		{while ((rc=(getline line < $0))>0) if(line=="sample") n++
		 if(rc<0) exit 1
		 close($0)}
		END {if(n!=1) exit 1}'
}
trial inventory inventory_probe
trial kill kill -0 "$$"
trial sleep sleep 0
trial rm rm -f "$dir/link"
trial sync sync
uci_probe() {
	printf "config settings 'main'\n\toption enabled '1'\n" >"$dir/etc/config/lint" || return 1
	# Avoid touching the system's shared UCI delta directory. The engine uses the default in live mode.
	uci -q -c "$dir/etc/config" -P "$dir/delta" get lint.main.enabled >/dev/null &&
		uci -q -c "$dir/etc/config" -P "$dir/delta" set lint.main.enabled=0 &&
		uci -q -c "$dir/etc/config" -P "$dir/delta" commit lint &&
		[ "$(uci -q -c "$dir/etc/config" -P "$dir/delta" get lint.main.enabled)" = 0 ]
}
mkdir -p "$dir/delta" || exit 1
trial uci uci_probe
uci_switch_show() {
	for section in controls '@main[0]'; do
		config=$dir/etc/config/switch-button
		if [ "$section" = controls ]; then printf "config main 'controls'\n" >"$config"
		else printf 'config main\n' >"$config"; fi || return 1
		for state in empty assigned; do
			if [ "$state" = assigned ]; then
				printf "\toption func 'sample'\n" >>"$config" || return 1
			fi
			uci -q -c "$dir/etc/config" -P "$dir/delta" show 'switch-button.@main[0]' \
				>"$dir/shown" || return 1
			id=$section
			if [ "$section" = '@main[0]' ]; then
				IFS= read -r header <"$dir/shown" || return 1
				case "$header" in
				switch-button.cfg*=main)
					hex=${header#switch-button.cfg}; hex=${hex%=main}
					case "$hex" in ''|*[!0123456789abcdef]*) return 1 ;; esac
					id=cfg$hex ;;
				esac
			fi
			printf 'switch-button.%s=main\n' "$id" >"$dir/expected" || return 1
			if [ "$state" = assigned ]; then
				printf "switch-button.%s.func='sample'\n" "$id" >>"$dir/expected" || return 1
			fi
			cmp -s "$dir/expected" "$dir/shown" || return 1
		done
	done
}
trial uci-switch-show uci_switch_show
procd_empty() {
	reply=$(ubus -S -t 3 call service list '{"name":"fygc-lint-unused"}') || return 1
	[ "$reply" = '{}' ] || [ "$reply" = '{ }' ]
}
procd_instances() {
	reply='{"gl-alarm":{"instances":{"one":{"running":true},"two":{"running":false}}}}'
	instances=$(printf '%s\n' "$reply" | jsonfilter -e '@["gl-alarm"].instances') || return 1
	rows=$(printf '%s\n' "$instances" | jsonfilter -e '@[*]' -e '@[*].running') || return 1
	printf '%s\n' "$rows" | awk '
		NR <= 2 && /^\{.*\}$/ {objects++}
		NR == 3 && $0 == "true" {active++}
		NR == 4 && $0 == "false" {pending++}
		END {exit (NR != 4 || objects != 2 || active != 1 || pending != 1)}'
}
trial procd-empty procd_empty
trial procd-instances procd_instances
procd_triggers() {
	reply='{"rtty":{"triggers":[["config.change"]]}}'
	if printf '%s\n' "$reply" | jsonfilter -e '@["rtty"].instances'; then return 1; fi
	obj=$(printf '%s\n' "$reply" | jsonfilter -e '@["rtty"]') || return 1
	triggers=$(printf '%s\n' "$obj" | jsonfilter -e '@.triggers') || return 1
	case "$triggers" in '['*']') ;; *) return 1 ;; esac
	[ "$obj" = "{ \"triggers\": $triggers }" ]
}
trial procd-triggers procd_triggers
exit "$bad"
