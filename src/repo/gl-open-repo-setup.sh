#!/bin/sh
# Adds the gl-open-repo package feed to a GL.iNet router from the keyring package a plug-in
# carries. Runs on the router, as root, only when the router's owner asks for it.
#
#   sh gl-open-repo-setup.sh status|add [DIR]
#
# DIR holds KEYRING and the two keyring files; the default is the directory this script is in.
# Standard output carries one status word; everything for a person goes to standard error.
# Exit codes: 0 done, 2 no package manager, 3 bad carried files, 4 install failed, 5 installed but
# the feed's list was not read, 64 wrong usage, 77 not root. README.md explains each.
#
# POSIX sh for BusyBox ash and dash. No `set -e`: each step that can fail is checked where it runs.
set -u
LC_ALL=C
export LC_ALL

PKG=gl-open-repo-keyring
FEED=https://gl-repo.remotetohome.io
OPKG_URL=$FEED/opkg/all
APK_URL=$FEED/apk/noarch/packages.adb

# For this script's own tests only: a prefix for the absolute paths looked at below. A plug-in must
# not set it.
R=${GL_OPEN_REPO_ROOT:-}

say() { printf '%s\n' "gl-open-repo: $*" >&2; }
die() { code=$1; shift; say "$*"; exit "$code"; }

usage() {
    printf '%s\n' "usage: sh gl-open-repo-setup.sh status|add [DIR]" >&2
    exit 64
}

# --- KEYRING reader: the same text is in gl-open-repo-setup.sh and fetch-keyring.sh -------------
# good_name NAME SUFFIX: a plain file name of the keyring package, with no directory in it.
good_name() {
    case "$1" in *[!A-Za-z0-9._+~-]*) return 1 ;; esac
    case "$1" in gl-open-repo-keyring[_-]*"$2") return 0 ;; esac
    return 1
}

good_sha256() {
    case "$1" in *[!0-9a-f]*) return 1 ;; esac
    [ "${#1}" -eq 64 ]
}

# read_keyring FILE: set version, ipk_name, ipk_sum, apk_name and apk_sum. Fails unless FILE is
# exactly the three expected lines, each ending in a newline.
read_keyring() {
    [ -f "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] || return 1
    extra=
    {
        IFS= read -r line1 && IFS= read -r line2 && IFS= read -r line3 || return 1
        if IFS= read -r extra || [ -n "$extra" ]; then return 1; fi
    } < "$1"
    case "$line1" in "version "*) version=${line1#version } ;; *) return 1 ;; esac
    case "$line2" in "ipk "*" "*) line2=${line2#ipk } ;; *) return 1 ;; esac
    case "$line3" in "apk "*" "*) line3=${line3#apk } ;; *) return 1 ;; esac
    case "$version" in [0-9]*) ;; *) return 1 ;; esac
    case "$version" in *[!0-9.-]*) return 1 ;; esac
    ipk_name=${line2%% *}; ipk_sum=${line2#* }
    apk_name=${line3%% *}; apk_sum=${line3#* }
    good_name "$ipk_name" .ipk && good_sha256 "$ipk_sum" &&
        good_name "$apk_name" .apk && good_sha256 "$apk_sum"
}

# has_sha256 FILE SUM: FILE is a regular file, not a link, with that checksum. Fails when
# sha256sum is missing too, because its output is then empty.
has_sha256() {
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    sum=$(sha256sum < "$1") || return 1
    [ "${sum%% *}" = "$2" ]
}
# --- end of the KEYRING reader ------------------------------------------------------------------

# Set pm to opkg or apk, found by its program, as the keyring's own install script does.
find_package_manager() {
    have_opkg=0
    if [ -x "$R/bin/opkg" ] || [ -x "$R/usr/bin/opkg" ]; then have_opkg=1; fi
    have_apk=0
    if [ -x "$R/usr/bin/apk" ] || [ -x "$R/bin/apk" ]; then have_apk=1; fi
    case "$have_opkg$have_apk" in
        10) pm=opkg ;;
        01) pm=apk ;;
        11)
            if [ -e "$R/etc/apk/world" ]; then pm=apk; else pm=opkg; fi
            say "This router has both opkg and apk. Using $pm." ;;
        *) die 2 "This router has neither opkg nor apk." ;;
    esac
    command -v "$pm" >/dev/null 2>&1 || die 2 "$pm is on this router but not in PATH."
}

# Each check below that rests on how a router's package manager behaves is one function, so that
# it can be corrected alone.

# Assumes: `opkg list-installed NAME` prints "NAME - VERSION" when NAME is installed, and no such
# line when it is not. The exit status is not used.
installed_opkg() {
    case "$(opkg list-installed "$PKG" </dev/null 2>/dev/null)" in
        "$PKG - "*) return 0 ;;
    esac
    return 1
}

# Assumes: `apk list --installed NAME` prints a line starting "NAME-VERSION" when NAME is
# installed, and no such line when it is not. The exit status is not used.
installed_apk() {
    case "$(apk list --installed "$PKG" </dev/null 2>/dev/null)" in
        "$PKG-"[0-9]*) return 0 ;;
    esac
    return 1
}

# Assumes: opkg keeps the list of a source NAME in the file NAME under the lists_dir of
# /etc/opkg.conf, and leaves no list there when it could not download it or rejected its signature.
# The file may be compressed, so only its presence and size are looked at. NAME is the one this
# feed's address has in customfeeds.conf: the keyring writes gl_open_repo, but leaves a line the
# owner added earlier under another name as it is.
# A list read earlier still counts when today's refresh failed.
usable_opkg() {
    [ -f "$R/etc/opkg.conf" ] && [ -f "$R/etc/opkg/customfeeds.conf" ] || return 1
    lists_dir=
    while read -r key _ value _ || [ -n "$key" ]; do
        [ "$key" != lists_dir ] || lists_dir=$value
    done < "$R/etc/opkg.conf"
    [ -n "$lists_dir" ] || return 1
    while read -r key name url _ || [ -n "$key" ]; do
        case "$key" in src/gz|src) ;; *) continue ;; esac
        [ "${url%/}" = "$OPKG_URL" ] || continue
        [ ! -s "$R$lists_dir/$name" ] || return 0
    done < "$R/etc/opkg/customfeeds.conf"
    return 1
}

# Assumes: `apk policy NAME` prints, under each version, the address of every source whose index
# apk could read and trusts, as written in the router's source list.
# An index read earlier still counts when today's refresh failed.
usable_apk() {
    case "$(apk policy "$PKG" </dev/null 2>/dev/null)" in
        *"$APK_URL"*) return 0 ;;
    esac
    return 1
}

# run COMMAND...: standard output goes to standard error, so that only the status word is left on
# standard output. No input is offered, so nothing can wait for an answer.
run() { "$@" </dev/null >&2; }

# Install the one file by a path relative to its own directory, so that no character in DIR
# reaches the package manager.
install_opkg() { ( cd "$dir" && run opkg install "./$ipk_name" ); }
# The router has no key for the feed yet, so this one file needs --allow-untrusted. Its checksum
# was compared just before. The option is used nowhere else.
install_apk() { ( cd "$dir" && run apk add --allow-untrusted "./$apk_name" ); }

do_status() {
    find_package_manager
    if "installed_$pm"; then echo present; else echo absent; fi
}

do_add() {
    [ "$(id -u)" = 0 ] || die 77 "Adding the feed needs root."
    find_package_manager
    if "installed_$pm"; then
        say "The keyring is already installed. Nothing was changed."
        echo present
        exit 0
    fi

    read_keyring "$dir/KEYRING" ||
        die 3 "The KEYRING file in $dir is missing or malformed. Nothing was installed."
    case "$pm" in
        opkg) file=$ipk_name; want=$ipk_sum ;;
        apk) file=$apk_name; want=$apk_sum ;;
    esac
    has_sha256 "$dir/$file" "$want" ||
        die 3 "$file in $dir is missing, is not a regular file, or has the wrong checksum." \
            "Nothing was installed."

    say "Installing $PKG $version with $pm."
    "install_$pm" || die 4 "$pm could not install the keyring. Its messages are above."
    "installed_$pm" || die 4 "$pm reported success, but the keyring is not listed as installed."

    say "Refreshing the package lists."
    run "$pm" update ||
        say "The refresh reported a problem. It may be about another source."
    if [ "$pm" = apk ]; then
        # A package installed from a file stays tied to that file until it is added by name.
        run apk add "$PKG" ||
            say "The keyring could not be added by name. Run later: apk add $PKG"
    fi

    if ! "usable_$pm"; then
        say "The keyring is installed, but this feed's package list could not be read."
        say "Check the router's internet connection, then refresh the package lists again later."
        echo added-not-refreshed
        exit 5
    fi
    run "$pm" upgrade "$PKG" ||
        say "The feed was added, but checking for a newer keyring failed."
    say "The feed is ready to use."
    echo added
}

case $# in
    1) case "$0" in */*) dir=${0%/*}/ ;; *) dir=. ;; esac ;;
    2) dir=$2 ;;
    *) usage ;;
esac
# A leading / or ./ keeps a name such as "-" from being read as an option.
case "$dir" in '') usage ;; /*) ;; *) dir=./$dir ;; esac

case "$1" in
    status) do_status ;;
    add) do_add ;;
    *) usage ;;
esac
