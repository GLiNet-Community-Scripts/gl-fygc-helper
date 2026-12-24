#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise signed APK scripts in a fresh networkless root per case. Pass native APK and USIGN."""
import re
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

apk, usign = (Path(p).resolve(strict=True) for p in sys.argv[1:])
run = subprocess.check_call
with tempfile.TemporaryDirectory() as temp:
    work = Path(temp)
    run([usign, "-G", "-s", work/"key", "-p", work/"pub"])
    run(["openssl", "genrsa", "-out", work/"rsa", "2048"], stderr=subprocess.DEVNULL)
    args = ["--apk", apk, "--update-key", work/"pub", "--apk-sign-key", work/"rsa", "--installer"]
    for name in ("old", "changed", "new"):
        build = work / name
        for src in ("src", "packaging"):
            shutil.copytree(src, build/src, symlinks=True)
        if name != "new":
            if name == "changed":
                with (build/"src/nginx/fygc.conf").open("a") as f:
                    f.write("# previous release\n")
            engine = build/"src/scripts/gl-fygc-helper"
            engine.write_text(re.sub(r'^VERSION=".*"$', 'VERSION="0.0.1"', engine.read_text(), flags=re.M))
        run([sys.executable, build/"packaging/manifest.py", *args, "--out", work/(name+"-release")])
        run([usign, "-S", "-s", work/"key", "-m", work/(name+"-release")/"release"])

    feed = work / "new-release"
    run(["openssl", "pkey", "-in", work/"rsa", "-pubout", "-out", feed/"test.pem"])
    (work / "keys").mkdir()
    shutil.copy(feed/"test.pem", work/"keys")
    run([apk, "--keys-dir", work/"keys", "mkndx", "--sign", work/"rsa", "-o", feed/"Packages.adb", *feed.glob("*.apk")])

    def exercise(action, fault):
        args = ["bwrap", "--unshare-all", "--uid", "0", "--gid", "0", "--die-with-parent",
                "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp",
                "--ro-bind", "/usr", "/host", "--ro-bind", "/lib/x86_64-linux-gnu", "/lib/x86_64-linux-gnu",
                "--ro-bind", "/lib64", "/lib64", "--dir", "/usr/bin", "--dir", "/usr/sbin",
                "--symlink", "usr/bin", "/bin", "--ro-bind", apk, "/usr/bin/native-apk",
                "--ro-bind", usign, "/usr/bin/usign", "--ro-bind", work/("changed-release" if fault in ("lost", "changed") else "old-release"), "/old",
                "--ro-bind", work/"new-release", "/new", "--clearenv", "--setenv", "PATH", "/usr/bin:/usr/sbin",
                "/host/bin/dash", "-eu", "-c", r'''
umask 022
for tool in sh cat chmod cmp cp cut date df dirname flock grep head id ln ls mkdir mktemp mv \
    readlink rm rmdir sed sha256sum sleep sort sync tail tr wc; do
    /host/bin/ln -s /host/bin/"$tool" /usr/bin/"$tool"
done
ln -s /host/bin/mawk /usr/bin/awk
mkdir -p /etc/nginx/gl-conf.d /usr/share/gl-ngx /www /lib/apk/packages /rom
echo /usr/bin/gl-cloud >/lib/apk/packages/gl-sdk4-cloud.list
echo fixture >/usr/bin/gl-cloud
echo fixture >/etc/glversion
echo fixture >/www/gl_home.html
echo fixture >/usr/share/gl-ngx/oui-access.lua
cat >/usr/sbin/curl <<'EOF'
#!/bin/sh
[ ! -e /tmp/offline ] || exit 1
while [ "$1" != --output ]; do shift; done
echo "$3" >>/tmp/requests
if [ -f /tmp/use-old ]; then cp "/old/${3##*/}" "$2"; else cp "/new/${3##*/}" "$2"; fi
EOF
cat >/usr/sbin/nginx <<'EOF'
#!/bin/sh
if [ -e /tmp/managed ] && flock -n /etc /host/bin/true; then echo unlocked >>/tmp/events; fi
echo "$*" >>/tmp/events
case "$*" in
-t|'-t -q') if [ -f /etc/nginx/gl-conf.d/fygc.conf.fygc-disabled ] &&
        [ ! -e /etc/nginx/gl-conf.d/fygc.conf ]; then echo fallback >>/tmp/events; fi
    [ ! -f /tmp/written ] || [ ! -f /tmp/stock-invalid ] || exit 1
    [ ! -f /tmp/invalid ] || [ ! -f /tmp/written ] || [ ! -e /etc/nginx/gl-conf.d/fygc.conf ] ||
    grep -qxF 'VERSION="0.0.1"' /usr/bin/gl-fygc-helper ;;
'-s reload') [ ! -f /tmp/fail-reload ] && [ ! -f /tmp/stopped ] ;;
*) exit 99 ;;
esac
EOF
printf '%s\n' '#!/bin/sh' '[ "$1" != nginx ] || [ ! -f /tmp/unknown ] || exit 2' '[ "$1" = nginx ] && [ ! -f /tmp/stopped ]' >/usr/sbin/pidof
cat >/usr/bin/apk <<'EOF'
#!/bin/sh
case "$*" in
*--simulate*" add gl-fygc-helper")
    if [ -f /tmp/pin-plan ]; then
        echo '(1/1) Replacing gl-fygc-helper (1-r1)'
        echo 'OK: 184 KiB in 2 packages'
        exit 0
    fi ;;
*--simulate*" add "*)
    if [ -f /tmp/race ]; then chmod 775 /etc/nginx/gl-conf.d; fi ;;
*--simulate*|*--initdb*) ;;
*" add "*)
    : >/tmp/written
    if [ -f /tmp/deep ] && [ "${DEPTH:-0}" -lt 6 ]; then
        DEPTH=$((${DEPTH:-0}+1)) /usr/bin/apk "$@"
        exit $?
    fi
    # Simulate an APK implementation retaining the file checksum despite
    # the trailing name. Let real APK create and subsequently clear the pin.
    case "$*" in
    *" add --upgrade "*payload.apk" gl-fygc-helper")
        if [ -f /tmp/pinned ] || [ -f /tmp/pin-plan ]; then
            /usr/bin/native-apk --force-non-repository --no-network --keys-dir "$PWD/keys" add "$PWD/payload.apk" || exit $?
            grep -q '^gl-fygc-helper><Q' /etc/apk/world || exit 88
            exit 0
        fi ;;
    esac
    /usr/bin/native-apk --force-non-repository "$@" || exit $?
    if [ -f /tmp/stock-invalid ] || [ -f /tmp/bad-receipt ]; then
        echo invalid >engine.sha256
    fi
    if [ -f /tmp/changed-conf ]; then
        echo '# unknown' >>/etc/nginx/gl-conf.d/fygc.conf
        echo invalid >engine.sha256
    fi
    if [ -f /tmp/tamper ]; then
        printf '%s\n' '#!/bin/sh' 'echo ran >/tmp/tampered' >/usr/bin/gl-fygc-helper
    fi
    if [ -f /tmp/postfail ]; then rm /www/gl_home.html; exit 1; fi
    exit 0 ;;
esac
exec /usr/bin/native-apk --force-non-repository "$@"
EOF
chmod 755 /usr/bin/apk /usr/sbin/curl /usr/sbin/nginx /usr/sbin/pidof
apk --no-network --initdb add --virtual gl-sdk4-cloud=1
if [ "$1" = update ]; then
    cp -a /lib/apk/db /tmp/db
    cp /etc/apk/world /tmp/world
    apk --no-network --allow-untrusted add /old/*.apk
    if [ "$2" = lost ]; then
        mv /lib/apk/db /tmp/registered
        mv /tmp/db /lib/apk/db
        mv /tmp/world /etc/apk/world
    fi
elif [ "$1" = register ]; then
    cp -a /lib/apk/db /tmp/db
    cp /etc/apk/world /tmp/world
    sh /new/install-gl-fygc-helper.sh
    mv /lib/apk/db /tmp/registered
    mv /tmp/db /lib/apk/db
    mv /tmp/world /etc/apk/world
    : >/tmp/offline
elif [ "$1" = feed ]; then
    # The signed local file must win even when a repository offers a newer build.
    mkdir -p /etc/apk/keys
    cp /new/test.pem /etc/apk/keys/
    mkdir -p /etc/apk/repositories.d
    echo /new/Packages.adb >/etc/apk/repositories.d/test.list
    : >/tmp/use-old
    sh /old/install-gl-fygc-helper.sh
    rm /tmp/use-old
    : >/tmp/requests
    grep -qx gl-fygc-helper /etc/apk/world
    apk list --installed gl-fygc-helper | grep '^gl-fygc-helper-0.0.1-r1 '
    # Reproduce the GL Plug-ins command independently of the upgrade.
    apk add --force-overwrite gl-fygc-helper
    grep -qx 'version 0.0.1' /etc/gl-fygc-cache/release
    apk list --installed gl-fygc-helper | grep '^gl-fygc-helper-0.0.1-r1 '
elif [ "$1" = manual ]; then
    # An abandoned receipt alone must never suppress a manual reload or validation.
    mkdir -m 700 /tmp/fygc-update.abcdef
    : >/tmp/fygc-update.abcdef/engine.sha256
fi
if [ "$1" != manual ] && [ "$1" != feed ]; then : >/tmp/managed; fi
if [ "$2" = unsafe ]; then chmod 775 /etc/nginx; fi
cp /lib/apk/db/installed /tmp/before
rm -f /tmp/written
: >/tmp/events
: >"/tmp/$2"
case "$2" in
deep|bad-receipt|invalid-tamper|changed-conf) : >/tmp/invalid ;;
esac
if [ "$2" = invalid-tamper ]; then : >/tmp/tamper; fi
rc=0
case "$1" in
feed)
    apk upgrade gl-fygc-helper
    version=$(awk 'NR==2 {print $2}' /new/release)
    apk list --installed gl-fygc-helper | grep "^gl-fygc-helper-$version-r1 "
    for i in 1 2 3 4 5 6 7 8; do
        if cmp -s /new/release.sig /etc/gl-fygc-cache/release.sig; then break; fi
        sleep 1
    done
    cat /tmp/requests
    cmp /new/release.sig /etc/gl-fygc-cache/release.sig
    cmp /new/*.apk /etc/gl-fygc-cache/payload.apk
    cmp /new/*.ipk /etc/gl-fygc-cache/payload.ipk
    [ "$(wc -l </tmp/requests)" = 4 ]
    [ "$(grep -Fc "/releases/download/v$version/" /tmp/requests)" = 4 ]
    [ ! -e /etc/gl-fygc-updates ] ;;
install) sh /new/install-gl-fygc-helper.sh || rc=$? ;;
manual) apk --no-network --allow-untrusted add /new/*.apk || rc=$? ;;
update) gl-fygc-helper update --confirm-stock || rc=$? ;;
register) gl-fygc-helper register-local || rc=$? ;;
esac
printf 'status %s\n' "$rc"
[ ! -e /tmp/tampered ]
cat /tmp/events
if [ "$2" = pin-plan ]; then grep -q '^gl-fygc-helper><Q' /etc/apk/world; fi
if [ "$2" = pinned ]; then grep -qx gl-fygc-helper /etc/apk/world; fi
if [ -f /etc/gl-fygc-cache/release.sig ]; then echo cached; fi
if [ -f /etc/nginx/gl-conf.d/fygc.conf.fygc-disabled ]; then echo disabled; fi
if [ -f /etc/nginx/gl-conf.d/fygc.conf ]; then echo active; fi
if grep -q ' repair ' /etc/gl-fygc-updates 2>/dev/null; then echo repair; fi
if [ "$2" = lost ]; then
    [ "$rc" = 4 ] && [ ! -e /tmp/written ] && [ ! -e /etc/gl-fygc-updates ] &&
        cmp -s /tmp/before /lib/apk/db/installed && grep -q 'previous release' /etc/nginx/gl-conf.d/fygc.conf &&
        [ ! -e /etc/nginx/gl-conf.d/fygc.conf.apk-new ] || exit 2
elif [ "$2" = unsafe ] || [ "$2" = race ]; then
    [ ! -e /tmp/written ] && [ ! -e /etc/gl-fygc-updates ] && cmp -s /tmp/before /lib/apk/db/installed || exit 2
    dir=/etc/nginx
    if [ "$2" = race ]; then dir=$dir/gl-conf.d; fi
    ls -ldn "$dir" | grep '^drwxrwxr-x '
    echo unchanged
elif [ "$2" != deep ] && { [ "$1" != manual ] || [ "$2" != fail-reload ]; }; then
    apk --no-network --simulate del gl-fygc-helper
fi
''', "case", action, fault]
        result = subprocess.run(args, text=True, capture_output=True, timeout=45)
        print(action, fault, result.stdout, result.stderr, flush=True)
        assert result.returncode == 0
        output = result.stdout.splitlines()
        if fault == "pin-plan":
            expected = "status 1" if action == "install" else "status 16"
            assert expected in output and "APK registration pinned" in result.stderr
            if action == "install":
                assert "Do not rerun the installer" in result.stderr
                assert "APK pin recovery" in result.stderr
            assert "-s reload" not in output
            if action != "install":
                assert "repair" in output
            return
        if fault == "lost":
            assert "register-local" in result.stderr and "-s reload" not in output
            return
        if fault in ("unsafe", "race"):
            expected = "status 1" if action == "install" else "status 4"
            assert expected in output and "unchanged" in output and "-s reload" not in output
            return
        if fault != "deep" and (action != "manual" or fault != "fail-reload"):
            assert any(s.startswith("(1/1) Purging gl-fygc-helper (") for s in output)
            assert "ERROR" not in result.stdout + result.stderr
        assert "unlocked" not in output
        if fault in ("deep", "bad-receipt", "invalid-tamper", "stock-invalid"):
            assert "installed engine mismatch" in result.stderr
            assert "fallback" in output and "-s reload" not in output
        if fault == "changed-conf":
            assert "installed engine mismatch" in result.stderr and "fallback" not in output
            assert "active" in output and "disabled" not in output and "-s reload" not in output
        elif fault == "stock-invalid":
            assert "active" in output and "disabled" not in output
        elif fault in ("invalid", "postfail", "deep", "bad-receipt", "invalid-tamper"):
            assert "disabled" in output and "active" not in output and "-s reload" not in output
            assert output.count("-t") + output.count("-t -q") >= 2
        else:
            count = 0 if fault in ("tamper", "stopped", "unknown") or action == "register" else 1
            assert "active" in output and output.count("-s reload") == count
        if fault == "stopped" and action != "manual":
            assert "cached" in output and "repair" not in output
        if fault in ("ok", "stopped", "changed", "pinned") or (action == "manual" and fault == "invalid"):
            assert "status 0" in output
        elif action in ("update", "register"):
            assert "status 16" in output and "repair" in output
        else:
            assert "status 1" in output

    for action in ("install", "update", "register"):
        exercise(action, "pinned")
        exercise(action, "pin-plan")
    exercise("feed", "ok")
    exercise("update", "changed")
    exercise("update", "lost")
    for fault in ("deep", "bad-receipt", "invalid-tamper", "stock-invalid", "changed-conf"):
        exercise("update", fault)
    exercise("manual", "stopped")
    for action in ("install", "update"):
        for fault in ("stopped", "unknown"):
            exercise(action, fault)
    for action in ("install", "update", "register"):
        for fault in ("unsafe", "race"):
            exercise(action, fault)
    for action in ("install", "update", "manual"):
        for fault in ("invalid", "ok", "fail-reload"):
            exercise(action, fault)
    for action in ("install", "update", "register"):
        for fault in ("postfail", "tamper"):
            exercise(action, fault)
    for fault in ("invalid", "ok"):
        exercise("register", fault)
