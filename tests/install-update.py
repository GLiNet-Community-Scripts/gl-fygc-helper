#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Isolated update integration. Run in a networkless bwrap PID namespace.
Run once normally, once with FYGC_TEST_RESERVE=1 for promotion, and once
with FYGC_TEST_LEGACY=1.0.6 (or 1) and 1.0.7, 1.0.8 or 1.0.9 for tagged upgrade sources.
FYGC_TEST_SINGLE=1 checks a working-only build. Combine with FYGC_TEST_RESERVE=1
to check rejection of the same signer when its public files were omitted.
FYGC_TEST_MIXED=apk or usign switches just that signer to the reserve.
FYGC_TEST_MIXED=foreign checks OS-trusted APK rejection without an FYGC pin.
FYGC_TEST_CACHE_ONLY=1 selects the direct cache repair checks.
"""
import fcntl
import hashlib
import io
from http.server import BaseHTTPRequestHandler
from socketserver import UnixStreamServer
from threading import Thread
from itertools import product
import os
from pathlib import Path
import shutil
import subprocess
import sys
from key_fixture import reserve_args
import tarfile
from tempfile import TemporaryDirectory

from hook_fixture import engine_log, managed_hook, postinst, redirect

assert os.readlink("/proc/1/exe").endswith("/bwrap")
apk, usign, opkg = [Path(x).resolve(strict=True) for x in sys.argv[1:]]
root = Path.cwd()
shell = ["busybox", "sh"]


def run(*args, **kw):
    return subprocess.run(args, check=True, **kw)


def wrapper(name, text):
    script = tools / name
    script.write_text("#!/bin/sh\nset -eu\n" + text)
    script.chmod(0o755)


def snapshot(path):
    return {str(p): (p.stat().st_mode, hashlib.sha256(p.read_bytes()).digest())
            for p in path.rglob("*") if p.is_file()}


with TemporaryDirectory(dir=root / "tests/tmp") as temp:
    work = Path(temp)
    tools, keys, out = work / "tools", work / "keys", work / "out"
    tools.mkdir()
    keys.mkdir()
    (tools / "usign").symlink_to(usign)
    run(usign, "-G", "-s", work / "key", "-p", work / "key.pub")
    run("openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", work / "apk.pem", stderr=subprocess.DEVNULL)
    run("openssl", "pkey", "-in", work / "apk.pem", "-pubout", "-out", keys / "test.pub",
        stderr=subprocess.DEVNULL)
    reserves = reserve_args(work, usign)
    args = [*reserves, "--apk", apk, "--update-key", work / "key.pub", "--apk-sign-key", work / "apk.pem"]
    # Exercise the real native upgrade and offline recovery using either generation.
    # A recovery build promotes the old reserve and carries a fresh reserve.
    recovery = os.environ.get("FYGC_TEST_RESERVE") == "1"
    future = work / "future"
    future.mkdir()
    mixed = os.environ.get("FYGC_TEST_MIXED", "")
    assert mixed in ("", "apk", "usign", "foreign") and not (mixed and recovery)
    foreign = work / "foreign"
    if mixed == "foreign":
        foreign.mkdir()
        reserve_args(foreign, usign)
    use_reserve = recovery or mixed == "usign"
    signing = [*args, "--apk-public-key", keys / "test.pub"]
    if recovery or mixed:
        private = work / ("apk.pem" if mixed == "usign" else "reserve.pem")
        if mixed == "foreign":
            private = foreign / "reserve.pem"
        signing = [*reserve_args(future, usign), "--apk", apk,
                   "--update-key", reserves[1] if use_reserve else work / "key.pub",
                   "--apk-sign-key", private]
    run(sys.executable, "packaging/manifest.py", *signing, "--firmware-warning", "--out", out, "--published", "1000000000")
    run(usign, "-S", "-s", work / ("reserve.sec" if use_reserve else "key"), "-m", out / "release")
    version = (out / "release").read_text().splitlines()[1].split()[1]
    old = work / "old"
    tag_version = os.environ.get("FYGC_TEST_LEGACY", "")
    if tag_version == "1":
        tag_version = "1.0.6"
    assert tag_version in ("", "1.0.6", "1.0.7", "1.0.8", "1.0.9")
    legacy = tag_version == "1.0.6"
    cache_only = os.environ.get("FYGC_TEST_CACHE_ONLY") == "1"
    single = os.environ.get("FYGC_TEST_SINGLE") == "1"
    assert sum((bool(tag_version), cache_only, single or bool(mixed))) <= 1
    assert not (single and mixed) or mixed == "apk"
    if single:
        args = args[len(reserves):]
    if tag_version:
        assert not recovery
        archive = subprocess.check_output(["git", "archive", "v" + tag_version, "src", "packaging"])
        with tarfile.open(fileobj=io.BytesIO(archive)) as tag:
            tag.extractall(old, filter="data")
        if legacy:
            args = args[len(reserves):]
    else:
        shutil.copytree("src", old / "src", symlinks=True)
        shutil.copytree("packaging", old / "packaging")
        source = old / "src/scripts/gl-fygc-helper"
        source.write_text(redirect(source.read_text(), f'VERSION="{version}"', 'VERSION="0.3.0"'))
    run(sys.executable, old / "packaging/build.py", *args)
    cache_source = work / "cache_source"
    run(sys.executable, old / "packaging/manifest.py", *args, "--out", cache_source, "--published", "1000000000")
    run(usign, "-S", "-s", work / "key", "-m", cache_source / "release")
    # A previously valid cache whose signer has since been retired.
    run(usign, "-G", "-s", work / "retired", "-p", work / "retired.pub")
    run(usign, "-S", "-s", work / "retired", "-m", cache_source / "release", "-x", work / "retired.sig")
    old_manifest = work / "retired-release"
    old_manifest.write_bytes(redirect((cache_source / "release").read_bytes(),
                                      ("version " + (tag_version or "0.3.0")).encode(), b"version 0.2.0"))
    run(usign, "-S", "-s", work / "retired", "-m", old_manifest)
    run(usign, "-S", "-s", work / "key", "-m", old_manifest, "-x", work / "trusted-old.sig")
    postinst(out, next(out.glob("*.ipk")), "FYGC_ROOT")
    postinst(cache_source, next(cache_source.glob("*.ipk")), "FYGC_ROOT", legacy=tag_version in ("1.0.6", "1.0.7"))
    for kind in ("apk", "ipk"):
        next(cache_source.glob("*." + kind)).rename(cache_source / ("payload." + kind))
    cache_source.chmod(0o700)
    wrapper("engine-logger", 'echo "$*" >>"$WORK/engine-log"')
    for script in (out / "postinst", cache_source / "postinst"):
        script.write_text(managed_hook(script.read_text()))
    wrapper("padded-wc", """printf '%10d\\n' "$(/usr/bin/wc -c)" """)
    wrapper("pidof", '[ "$1" = nginx ] && [ "$CASE" != starting ]')
    wrapper("df", 'if [ "$CASE" = full ]; then echo "root 2000 1999 1 99% /"; else exec /bin/df "$@"; fi')
    wrapper("nginx", '[ "${CASE:-}" != nginx-fail ] && { [ "$*" = -t ] || { [ "$*" = "-s reload" ] && [ "$CASE" != starting ]; }; }')
    wrapper("date", 'if [ "$1" = +%s ]; then echo "${CLOCK:-1800000000}"; else exec /bin/date "$@"; fi')
    wrapper("ubus", r'''
case "$*" in
*fygc-updates*)
    [ "$CASE" != no-procd ] || exit 1
    case "$6" in
    set) [ "$CASE" != silent-procd ] || exit 0; printf '%s' "$7" > "$FYGC_ROOT/tmp/worker" ;;
    list) if [ -f "$FYGC_ROOT/tmp/worker" ]; then
        echo '{"fygc-updates":{"instances":{"daily":{"running":true}}}}'
    else echo '{}'; fi ;;
    delete) [ "$CASE" = silent-delete ] || rm "$FYGC_ROOT/tmp/worker" ;;
    *) exit 2 ;;
    esac ;;
*) exec "$STUB_UBUS" "$@" ;;
esac
''')
    wrapper("curl", r'''
while [ "$1" != --output ]; do
    if [ "$1" = --max-filesize ]; then limit=$2; fi
    shift
done
asset=${3##*/}
if [ "$2" = "payload.$OTHER" ] && [ -z "${CURRENT:-}" ] && [ "$LEGACY" = 0 ]; then
    [ -z "${CHANNEL:-}" ] || exit 43
    CHANNEL=download/v$NEW_VERSION
fi
[ "$3" = "https://github.com/RemoteToHome-io/gl-fygc-helper/releases/${CHANNEL:-latest/download}/$asset" ]
printf '%s\n' "$PWD" >>"$WORK/log"
if [ "$CASE" = transient ] && [ "$2" = "payload.$OTHER" ] && [ "$(wc -l <"$WORK/log")" = 4 ]; then
    echo truncated >"$2"
    exit 22
fi
if [ "$CASE" = no-companion ] && [ "$2" = "payload.$OTHER" ]; then exit 22; fi
if [ "${CURRENT:-}" = 1 ]; then
    case "$asset" in
        gl-fygc-helper_0.3.0-1_all.ipk) asset=payload.ipk ;;
        gl-fygc-helper-0.3.0-r1.apk) asset=payload.apk ;;
        release|release.sig) ;;
        *) exit 22 ;;
    esac
    if [ "$CASE" = stream ] && [ "$asset" = "payload.$OTHER" ]; then
        rc=0
        /usr/bin/curl -q -fsSL --unix-socket /tmp/stream.sock --proto '=http' --proto-redir '=http' \
            --max-redirs 4 --max-time 5 --max-filesize "$limit" --output "$2" http://localhost/start || rc=$?
        printf '%s %s %s\n' "$limit" "$rc" "$(wc -c <"$2")" >"$WORK/stream-result"
        exit "$rc"
    fi
    if [ "$CASE" = boundary ]; then
        # Use native curl and the actual file limit, with only a local transport.
        rc=0
        /usr/bin/curl -q -fsS --proto '=file' --max-filesize "$limit" --output "$2" "file://$WORK/cache_source/$asset" || rc=$?
        printf '%s %s %s\n' "$asset" "$limit" "$rc" >>"$WORK/transfers"
        exit "$rc"
    fi
    cat "$WORK/cache_source/$asset" >"$2"
else
    cat "$WORK/out/$asset" >"$2"
fi
if [ "$CASE" = corrupt ] && [ "$2" = "payload.$FMT" ]; then printf x >>"$2"; fi
if [ "$CASE" = race ]; then touch /tmp/sysupgrade.img; fi
if [ "$2" = "payload.$OTHER" ]; then
    case "$CASE" in
    unregistered) mv "$TEST_DB" "$TEST_DB.saved" ;;
    uninstalled) mv "$FYGC_ROOT/www/fygc.js" "$FYGC_ROOT/www/fygc.js.saved" ;;
    esac
fi
if [ "$CASE" = appeared ] && [ "$2" = "payload.$OTHER" ]; then
    mkdir -m 700 "$FYGC_ROOT/etc/gl-fygc-cache"
    echo preserve >"$FYGC_ROOT/etc/gl-fygc-cache/release"
    chmod 600 "$FYGC_ROOT/etc/gl-fygc-cache/release"
fi
''')
    wrapper("opkg", r'''
"$OPKG" -f "$WORK/opkg.conf" --offline-root "$OFF" "$@"
case "$*" in *--simulate*|*--noaction*|*" verify "*) ;; *payload.*)
if cmp -s release "$WORK/cache_source/release"; then "$WORK/cache_source/postinst"
else "$WORK/out/postinst"; fi
case "$CASE" in
partial) printf stale > "$OFF/www/fygc.js" ;;
mode) chmod 0644 "$OFF/etc/init.d/gl-fygc-helper" ;;
postfail) rm "$FYGC_ROOT/www/gl_home.html"; exit 1 ;;
esac ;; esac
''')
    wrapper("apk", r'''
case "$*" in *" list "*) exec "$APK" --root "$OFF" "$@" ;; *" info "*) exec "$APK" --root "$OFF" "$@" ;; *" del "*) exec "$APK" --root "$OFF" --no-scripts "$@" ;; esac
case "$*" in
*--initdb*) set -- --keys-dir "$WORK/keys" "$@" ;;
*) case "$*" in *" --keys-dir /tmp/fygc-update."*) ;; *) exit 90 ;; esac ;;
esac
if [ "${CASE:-}" = wrong-key ]; then
    for arg in "$@"; do
        case "$arg" in /tmp/fygc-update.??????/keys) rm "$arg/fygc.pub" "$arg/reserve.pub" ;; esac
    done
fi
case "$*" in *" verify "*)
    if [ "${CASE:-}" = trust-control ]; then
        # Keep the engine's actual key directory and flags. Change only the last argument.
        (
            for arg do
                shift
                if [ "$arg" = "$PWD/payload.apk" ]; then arg="$WORK/cache_source/payload.apk"; fi
                set -- "$@" "$arg"
            done
            [ "$arg" = "$WORK/cache_source/payload.apk" ] || exit 91
            "$APK" --root "$OFF" "$@" >"$WORK/control.out" 2>"$WORK/control.err"
            echo "control 0" >>"$WORK/native-verify"
        )
        rc=0
        "$APK" --root "$OFF" "$@" >"$WORK/candidate.out" 2>"$WORK/candidate.err" || rc=$?
        echo "candidate $rc" >>"$WORK/native-verify"
        exit "$rc"
    fi
    exec "$APK" --root "$OFF" "$@" ;;
esac
"$APK" --root "$OFF" --no-scripts --usermode --force-non-repository "$@"
case "$*" in *--simulate*|*--noaction*|*" verify "*) ;; *payload.*)
if cmp -s release "$WORK/cache_source/release"; then "$WORK/cache_source/postinst"
else "$WORK/out/postinst"; fi
case "$CASE" in
partial) printf stale > "$OFF/www/fygc.js" ;;
mode) chmod 0644 "$OFF/etc/init.d/gl-fygc-helper" ;;
postfail) rm "$FYGC_ROOT/www/gl_home.html"; exit 1 ;;
esac ;; esac
''')
    (work / "opkg.conf").write_text("dest root /\narch all 1\n")
    for pm, fmt in (("opkg", "ipk"), ("apk", "apk")):
        other = "apk" if fmt == "ipk" else "ipk"
        for phase, registered in product(("stock", "removed"), (False, True)):
            custom_init = cache_only and phase == "removed" and not registered
            if (tag_version or cache_only or single or mixed) and not registered and not custom_init:
                continue
            base = work / (pm + phase + str(registered))
            off = work / ("native-" + base.name)
            base.mkdir()
            run("tests/mkfixture.sh", base, pm, "ddns-on")
            env = dict(PATH=f"{tools}:{root}/tests/stubs:{os.defpath}", FYGC_ROOT=str(base), OTHER=other,
                       FYGC_CORE_ONLY="1", NEW_VERSION=version, LEGACY=str(int(legacy)), STUB_UBUS=str(root / "tests/stubs/ubus"), WORK=temp, OFF=str(off), APK=str(apk), OPKG=str(opkg), FMT=fmt)
            with tarfile.open(next((old / "build").glob("*.ipk"))) as package:
                stream = io.BytesIO(package.extractfile("./data.tar.gz").read())
            with tarfile.open(fileobj=stream) as data:
                data.extractall(base, filter="data")
                paths = [entry.name[2:] for entry in data if not entry.isdir()]
            def native_installed():
                args = ([apk, "--root", off, "--no-network", "list", "--installed"] if pm == "apk"
                        else [opkg, "-f", work / "opkg.conf", "--offline-root", off, "list-installed"])
                rows = subprocess.check_output(args, text=True).splitlines()
                return any(row.startswith(("gl-fygc-helper-", "gl-fygc-helper ")) for row in rows)

            expected_old = tag_version or "0.3.0"

            def seed():
                off.mkdir()
                (off / "tmp").mkdir()
                for path in paths:
                    (off / path).parent.mkdir(parents=True, exist_ok=True)
                package = next((old / "build").glob("*." + fmt))
                if pm == "apk":
                    run(tools / pm, "--no-network", "add", "--initdb", *([package] if registered else []), env=env)
                else:
                    (off / "usr/lib/opkg/info").mkdir(parents=True)
                    if registered:
                        run(tools / pm, "install", package, env=env)
                if not registered:
                    # Keep Settings restored the old payload without the native registration.
                    with tarfile.open(fileobj=io.BytesIO(stream.getvalue())) as data:
                        data.extractall(off, filter="data")
                assert native_installed() == registered, (pm, phase, registered)
                assert f'VERSION="{expected_old}"' in (off / "usr/bin/gl-fygc-helper").read_text()

            seed()
            for name in ("www/gl_home.html", "usr/share/gl-ngx/oui-access.lua"):
                (base / name).write_text("fixture")
            (base / "etc/nginx").chmod(0o755)
            (base / "etc/nginx/gl-conf.d").chmod(0o755)
            engine = base / "usr/bin/gl-fygc-helper"
            if custom_init:
                with (base / "etc/init.d/rtty").open("a") as f:
                    f.write("# local startup script\n")
            if phase == "removed":
                run(*shell, engine, "remove", "--yes", env=env, stdout=subprocess.DEVNULL)
            # Redirect only device boundaries. Start with a Keep Settings orphan.
            script = redirect(engine.read_text(), '[ "$MODE" = live ] ||', '[ "$MODE" = fixture ] ||', 2)
            script = redirect(script, '[ "$MODE" = live ] && [ -n "$PACKAGE_DIGEST" ]',
                                    '[ "$MODE" = fixture ] && [ -n "$PACKAGE_DIGEST" ]', 2)
            script = redirect(script, "export PATH=/usr/sbin:/usr/bin:/sbin:/bin", "export PATH", 4)
            script = redirect(script, "/etc/apk/world", '"$OFF/etc/apk/world"', 3)
            script = redirect(script, "verifier=/usr/bin/", 'verifier=$ROOT/usr/bin/')
            script = redirect(script, "[ -d /usr/lib/opkg/info", "[ -d $ROOT/usr/lib/opkg/info")
            script = redirect(script, "[ ! -d /usr/lib/opkg/info", "[ ! -d $ROOT/usr/lib/opkg/info")
            script = redirect(script, "[ -d /lib/apk/packages", "[ -d $ROOT/lib/apk/packages")
            script = redirect(script, "[ ! -d /lib/apk/packages", "[ ! -d $ROOT/lib/apk/packages")
            script = redirect(script, 'FYGC_CORE_ONLY=0 "$plugin_engine"', 'FYGC_CORE_ONLY=0 "$OFF$plugin_engine"', 2)
            script = redirect(script, 'package_file_ok "$ROOT$plugin_engine" "$plugin_engine" &&',
                                    'package_file_ok "$OFF$plugin_engine" "$plugin_engine" &&')
            script = redirect(script, 'sha256sum <"$ROOT$plugin_engine"', 'sha256sum <"$OFF$plugin_engine"', 2)
            script = redirect(script, '"$plugin_engine" guard-ui', '"$ROOT$plugin_engine" guard-ui', 2)
            script = redirect(script, '"$plugin_engine" verify-package',
                                    'FYGC_ROOT="$OFF" "$OFF$plugin_engine" verify-package')
            script = redirect(script, "exists /sysupgrade.tgz", 'exists "$ROOT/sysupgrade.tgz"', 2)
            script = engine_log(script, tagged=tag_version in ("1.0.6", "1.0.7"))
            # BusyBox can prefer its built-in date over PATH.
            script = redirect(script, "date +%s", '"$WORK/tools/date" +%s', 3)
            script = redirect(script, "pidof ", '"$WORK/tools/pidof" ', 4)
            script = redirect(script, "df -", '"$WORK/tools/df" -', 3)
            # Real upgrades replace /usr/bin/fygc-verify before downloading the companion.
            call = 'if ! "$verifier" "$next" "$other" companion' if legacy else 'if ! fetch_companion'
            script = redirect(script, call, 'verifier=$OFF/usr/bin/fygc-verify; ' + call)
            if phase == "removed":
                count = {"1.0.6": 20, "1.0.7": 24, "1.0.8": 24, "1.0.9": 27, "": 20}[tag_version]
                script = redirect(script, "wc -c <", '"$WORK/tools/padded-wc" -c <', count)
            engine.write_text(script)
            if registered:
                db = base / ("usr/lib/opkg/status" if pm == "opkg" else "lib/apk/db/installed")
                env["TEST_DB"] = str(db)
                with db.open("a") as f:
                    f.write("\nPackage: gl-fygc-helper\nStatus: install user installed\n" if pm == "opkg" else "\nP:gl-fygc-helper\n")
                if pm == "opkg":
                    (base / "usr/lib/opkg/info/gl-fygc-helper.list").write_text("".join("/" + p + "\n" for p in paths))
            before = snapshot(base / "etc")
            log = work / "log"
            # Exercise real downloads through the verifier stub transport and
            # real native offline installs. Never register a host procd service.
            pref = base / "etc/gl-fygc-updates"
            worker = base / "tmp/worker"

            def invoke(*cmd, rc=0, scenario="ok", requests=0, clock="1800000000", executable=engine, error=None):
                log.write_text("")
                result = subprocess.run([*shell, executable, *cmd], text=True, capture_output=True,
                                        env=dict(env, CASE=scenario, CLOCK=clock), timeout=55,
                                        cwd=cache_source if cmd[0] == "cache-release" else root)
                assert result.returncode == rc, (cmd, result.returncode, result.stdout, result.stderr)
                if error:
                    assert error in result.stderr, result
                rows = log.read_text().splitlines()
                assert len(rows) == requests and all(not Path(d).exists() for d in rows), (cmd, rows)
                return result.stdout

            cache = base / "etc/gl-fygc-cache"

            def check_status(expected, executable=engine):
                output = invoke("status", executable=executable).splitlines()
                registration = "present" if registered else "absent"
                assert output[-3:] == [f"cache {expected}", f"registration {registration}", f"state {phase}"], output

            def check_cache(directory):
                assert cache.stat().st_mode & 0o777 == 0o700
                assert {p.name for p in cache.iterdir()} == {"release", "release.sig", "payload.ipk", "payload.apk"}
                for path in cache.iterdir():
                    source = directory / path.name
                    if not source.exists():
                        source = next(directory.glob("*" + path.suffix))
                    assert source.read_bytes() == path.read_bytes()
                    assert path.stat().st_mode & 0o777 == 0o600

            if custom_init:
                invoke("cache-release")
                check_cache(cache_source)
                (base / "rom/etc/init.d/rtty").unlink()
                assert "review custom startup" in invoke("status")
                pending_state = base / "etc/gl-fygc-helper/state.tmp.735"
                pending_state.write_bytes(b"p")
                pending_state.chmod(0o600)
                retained = snapshot(base / "etc")
                invoke("register-local", rc=4)
                assert not native_installed() and retained == snapshot(base / "etc")
                pending_state.unlink()
                invoke("restore", rc=13)
                assert "check purge refuse recovery" in invoke("purge", "--dry-run", rc=4)
                required = base / "rom/usr/sbin/rtty"
                held = required.with_suffix(".held")
                required.rename(held)
                invoke("register-local", rc=4)
                held.rename(required)
                assert not native_installed()
                saved = snapshot(base / "etc")
                assert invoke("register-local") == "installed 0.3.0\n"
                assert native_installed() and saved == snapshot(base / "etc")
                assert "recovery review" in invoke("status")
                # Mirror registration in the separate engine fixture so a
                # missing APK registration cannot mask a review failure.
                db = base / ("lib/apk/db/installed" if pm == "apk" else "usr/lib/opkg/status")
                with db.open("a") as f:
                    f.write("\nP:gl-fygc-helper\n" if pm == "apk" else "\nPackage: gl-fygc-helper\nStatus: install user installed\n")
                assert "registration present" in invoke("status")
                assert "check purge refuse recovery" in invoke("purge", "--dry-run", rc=4)
                assert "legacy update safe" in invoke("status")
                invoke("update", "--confirm-removed", scenario="corrupt", requests=3, rc=14)
                assert saved == snapshot(base / "etc")
                print(pm, "custom startup registration preserved journal and review", flush=True)
                continue
            if mixed == "foreign" or (single and mixed == "apk"):
                if pm != "apk":
                    continue
                # Prove an OS-trusted native signature and a working-signed manifest reach
                # the installed engine's isolated APK verifier on both update paths.
                trust = off / "etc/apk/keys"
                trust.mkdir(parents=True, exist_ok=True)
                shutil.copy((foreign if mixed == "foreign" else work) / "reserve.pub.pem", trust / "other.pub")
                run(apk, "--root", off, "--no-network", "verify", next(out.glob("*.apk")))
                run(usign, "-V", "-p", work / "key.pub", "-m", out / "release")
                native_before = snapshot(off)
                for cmd in (("update", "--confirm-" + phase), ("scheduled",)):
                    if cmd[0] == "scheduled":
                        invoke("preferences", "automatic")
                    trace = work / "native-verify"
                    trace.write_text("")
                    invoke(*cmd, requests=3, rc=14, scenario="trust-control", error="APK signature refused")
                    responses = trace.read_text().splitlines()
                    for role in ("control", "candidate"):
                        print(role, (work / (role + ".out")).read_text(), (work / (role + ".err")).read_text())
                    print(responses, flush=True)
                    assert len(responses) == 2 and responses[0] == "control 0", responses
                    role, code = responses[1].split()
                    assert role == "candidate" and 0 < int(code) < 126, responses
                    assert "UNTRUSTED signature" in ((work / "candidate.out").read_text()
                                                      + (work / "candidate.err").read_text())
                    assert snapshot(off) == native_before and not cache.exists()
                    print(pm, phase, cmd[0], mixed, "OS-trusted unpinned APK refused", flush=True)
                continue
            if single and recovery:
                native_before = snapshot(off)
                invoke("update", "--confirm-" + phase, requests=2, rc=14)
                assert snapshot(off) == native_before and not cache.exists()
                print(pm, phase, "unconfigured reserve refused", flush=True)
                continue
            if tag_version or single or mixed:
                if mixed:
                    invoke("cache-release")
                    check_status("ready")
                    prior = snapshot(cache)
                failure = mixed and phase == "removed"
                retry = failure and mixed == "usign"
                result = invoke("update", "--confirm-" + phase, requests=5 if retry else 4,
                                scenario="transient" if retry else "no-companion" if failure else "ok")
                assert result == f"installed {version}\n"
                assert native_installed()
                assert f'VERSION="{version}"' in (off / "usr/bin/gl-fygc-helper").read_text()
                if failure and not retry:
                    assert snapshot(cache) == prior
                else:
                    check_cache(out)
                print(pm, phase, expected_old, mixed or ("tagged" if tag_version else "single-key"), "upgrade passed", flush=True)
                continue
            invoke("cache-release", scenario="full", rc=14)
            assert not cache.exists()
            check_status("missing")
            if not registered:
                assert invoke("refresh-cache", rc=4) == "cache reason registration\n"
                assert not cache.exists()
            if registered:
                env["CURRENT"] = "1"
                command = ("update", "--confirm-" + phase)
                native_before = snapshot(off)
                marker = base / "tmp/sysupgrade.tar"
                marker.touch(exist_ok=False)
                assert invoke("refresh-cache", rc=9) == "cache reason firmware\n"
                marker.unlink()
                # First direct install requests only the installed tag, even in Manual.
                if phase == "stock":
                    cloud = base / "usr/bin/gl-cloud"
                    cloud.rename(base / "missing-cloud")
                    assert invoke("refresh-cache", rc=4) == "cache reason partial\n"
                    (base / "missing-cloud").rename(cloud)
                dashboard = base / "etc/nginx/gl-conf.d"
                dashboard.chmod(0o775)
                assert invoke("refresh-cache", rc=4) == "cache reason dashboard\n"
                dashboard.chmod(0o755)
                env["CHANNEL"] = "download/v0.3.0"
                if phase == "removed":
                    # A missing restore source does not block registered helper updates.
                    # Keep the sealed journal intact through cache and version checks.
                    source = base / "rom/etc/init.d/rtty"
                    journal = base / "etc/gl-fygc-helper"
                    journal.chmod(0o755)
                    assert invoke("refresh-cache", rc=3) == "cache reason permissions\n"
                    journal.chmod(0o700)
                    # Block repairs even on a clean removal with an empty cache.
                    pending_state = journal / "state.tmp.735"
                    pending_state.write_bytes(b"p")
                    pending_state.chmod(0o600)
                    retained = snapshot(base / "etc")
                    assert invoke("refresh-cache", rc=4) == "cache reason recovery\n"
                    invoke("cache-release", rc=4)
                    invoke("preferences", "automatic", rc=4)
                    assert not cache.exists() and retained == snapshot(base / "etc")
                    pending_state.unlink()
                    # A sealed duplicate-only review keeps both copies intact.
                    clean_record = work / (base.name + "-before-duplicate")
                    shutil.copytree(journal, clean_record)
                    config = base / "etc/config/mptun"
                    config.write_bytes((base / "rom/etc/config/mptun").read_bytes() + b"# generated\n")
                    invoke("reapply")
                    assert (journal / "saved/etc/config/mptun.fygc-1").is_file()
                    assert "recovery review" in invoke("status")
                    preserved = snapshot(journal)
                    invoke("refresh-cache", requests=4)
                    check_cache(cache_source)
                    assert snapshot(journal) == preserved
                    assert "recovery review" in invoke("status")
                    shutil.rmtree(cache)
                    shutil.rmtree(journal)
                    shutil.move(clean_record, journal)
                    source.rename(base / "missing-init")
                    preserved = snapshot(journal)
                    assert "recovery review" in invoke("status")
                    del env["CHANNEL"]
                    invoke(*command, scenario="corrupt", rc=14, requests=3)
                    assert not cache.exists() and snapshot(journal) == preserved
                    env["CHANNEL"] = "download/v0.3.0"
                    record = journal / "state"
                    sealed = record.read_bytes()
                    record.write_bytes(b"".join(row for row in sealed.splitlines(keepends=True)
                                                if not row.startswith((b"format=", b"sha256="))))
                    assert invoke("refresh-cache", rc=4) == "cache reason recovery\n"
                    record.write_bytes(sealed)
                    invoke("refresh-cache", scenario="no-companion", requests=4, rc=14)
                    assert not cache.exists()
                    invoke("refresh-cache", requests=4)
                    check_cache(cache_source)
                    check_status("ready")
                    assert "recovery review" in invoke("status")
                    del env["CHANNEL"]
                    assert invoke(*command, requests=2) == "current 0.3.0\n"
                    # Scheduled checks and changing consent use the same guarded
                    # update path. Neither may consume the historical journal.
                    invoke("preferences", "automatic")
                    invoke("scheduled", requests=2)
                    invoke("preferences", "manual")
                    assert "recovery review" in invoke("status")
                    env["CHANNEL"] = "download/v0.3.0"
                    assert snapshot(journal) == preserved and snapshot(off) == native_before
                    shutil.rmtree(cache)
                    (base / "missing-init").rename(source)
                for failure, count in (("corrupt", 3), ("no-companion", 4), ("full", 4)):
                    reason = {"corrupt": "native", "no-companion": "companion", "full": "space"}[failure]
                    assert invoke("refresh-cache", scenario=failure, requests=count, rc=14) == f"cache reason {reason}\n"
                    assert not cache.exists()
                for failure, path in (("unregistered", db), ("uninstalled", base / "www/fygc.js")):
                    assert invoke("refresh-cache", scenario=failure, requests=4, rc=14) == "cache reason installation\n"
                    assert not cache.exists() and not path.exists()
                    path.with_name(path.name + ".saved").rename(path)
                ticket = base / "usr/bin/gl-fygc-helper.purging"
                ticket.touch()
                assert invoke("refresh-cache", rc=4) == "cache reason uninstalling\n"
                ticket.unlink()
                # Inject failure after the final file has been opened for writing.
                faulty = work / "failed-copy"
                faulty.write_text(redirect(engine.read_text(), 'cat "$source_dir/$name"',
                    'if [ "$name" = release.sig ]; then false; else cat "$source_dir/$name"; fi'))
                assert invoke("refresh-cache", executable=faulty, requests=4, rc=14) == "cache reason publication\n"
                pending = cache.with_name("gl-fygc-cache.pending")
                assert not cache.exists() and not pending.exists()
                check_status("missing")
                # The installer and same-version managed repair use the same staged writer.
                invoke("cache-release", executable=faulty, rc=14)
                assert not cache.exists() and not pending.exists()
                invoke("cache-release")
                check_cache(cache_source)
                preserved = snapshot(cache)
                invoke("cache-release", executable=faulty, rc=14)
                assert snapshot(cache) == preserved and not pending.exists()
                shutil.rmtree(cache)
                # A power loss leaves a private partial copy. Unknown files block cleanup.
                pending.mkdir(mode=0o700)
                (pending / cache.name).mkdir(mode=0o700)
                (pending / cache.name / "release").touch(mode=0o600)
                (pending / ".foreign").touch()
                assert invoke("refresh-cache", rc=14) == "cache reason pending\n"
                assert (pending / cache.name / "release").exists() and (pending / ".foreign").exists()
                (pending / ".foreign").unlink()
                invoke("refresh-cache", requests=4)
                assert not pending.exists()
                check_cache(cache_source)
                shutil.rmtree(cache)
                # Competing creation between the final existence check and rename.
                move = 'mv -n "$tmp" "${CACHE%/*}/"'
                faulty.write_text(redirect(engine.read_text(), move,
                    'mkdir "$CACHE" && echo preserve >"$CACHE/owner" && ' + move))
                assert invoke("refresh-cache", executable=faulty, requests=4, rc=14) == "cache reason publication\n"
                assert [p.name for p in cache.iterdir()] == ["owner"]
                assert (cache / "owner").read_text() == "preserve\n"
                assert not pending.exists()
                (cache / "owner").unlink()
                cache.rmdir()
                # Registration can be temporarily unreadable during another package operation.
                faulty.write_text(redirect(engine.read_text(), move,
                    'mv "$TEST_DB" "$TEST_DB.saved" && ' + move))
                assert invoke("refresh-cache", executable=faulty, requests=4, rc=14) == "cache reason unconfirmed\n"
                assert not db.exists() and engine.exists() and not pending.exists()
                db.with_name(db.name + ".saved").rename(db)
                check_cache(cache_source)
                shutil.rmtree(cache)
                # Native postremove saw no cache. The last registration check
                # passed, but the package disappears immediately before rename.
                faulty.write_text(redirect(engine.read_text(), move,
                    'mv "$TEST_DB" "$TEST_DB.saved" && mv "$ROOT$plugin_engine" "$ROOT/gone" && ' + move))
                assert invoke("refresh-cache", executable=faulty, requests=4, rc=14) == "cache reason publication\n"
                assert not db.exists() and not cache.exists() and not pending.exists()
                db.with_name(db.name + ".saved").rename(db)
                (base / "gone").rename(engine)
                invoke("refresh-cache", scenario="appeared", requests=4, rc=14)
                assert (cache / "release").read_text() == "preserve\n"
                assert invoke("refresh-cache") == "cache reason invalid-cache\n"  # incomplete directory
                (cache / "release").unlink()
                invoke("refresh-cache")  # empty directory is not a missing path
                cache.rmdir()
                cache.symlink_to(base / "absent")
                invoke("refresh-cache")
                assert cache.is_symlink()
                cache.unlink()
                for mode in ("manual", "notify", "automatic"):
                    invoke("preferences", mode)
                    prefs = pref.read_bytes() if pref.exists() else None
                    invoke("refresh-cache", requests=4)
                    check_cache(cache_source)
                    check_status("ready")
                    invoke("refresh-cache")  # already ready
                    assert snapshot(off) == native_before
                    assert (pref.read_bytes() if pref.exists() else None) == prefs
                    shutil.rmtree(cache)
                del env["CHANNEL"]
                invoke("preferences", "automatic")
                invoke("scheduled", requests=2)
                invoke("preferences", "manual")
                assert not cache.exists()
                for failure, count in (("corrupt", 3), ("no-companion", 4), ("full", 4)):
                    invoke(*command, scenario=failure, rc=14, requests=count)
                    assert not cache.exists()
                faulty.write_text(redirect(engine.read_text(), 'cat "$source_dir/$name"',
                    'if [ "$name" = release.sig ]; then false; else cat "$source_dir/$name"; fi'))
                invoke(*command, executable=faulty, requests=4, rc=14)
                assert not cache.exists() and not pending.exists()
                assert invoke(*command, requests=4) == "current 0.3.0\n"
                check_cache(cache_source)
                check_status("ready")
                assert invoke(*command, requests=2) == "current 0.3.0\n"
                # A valid signed pair for a different version must be replaced.
                def stale_pair():
                    for file in cache.iterdir():
                        source = out / file.name if file.name.startswith("release") else next(out.glob("*" + file.suffix))
                        file.write_bytes(source.read_bytes())

                stale_pair()
                check_status("stale")
                stale = snapshot(cache)
                if phase == "removed":
                    source.rename(base / "missing-init")
                    assert invoke("refresh-cache", rc=4) == "cache reason recovery\n"
                    assert snapshot(cache) == stale
                    (base / "missing-init").rename(source)
                env["CHANNEL"] = "download/v0.3.0"
                del env["CURRENT"]
                # A newer signed release returned for the tag must never trigger an install.
                invoke("refresh-cache", requests=2, rc=14)
                env["CURRENT"] = "1"
                invoke("refresh-cache", scenario="unregistered", requests=4, rc=14)
                assert snapshot(cache) == stale and not db.exists()
                db.with_name(db.name + ".saved").rename(db)
                for failure, count in (("corrupt", 3), ("no-companion", 4), ("full", 4)):
                    invoke("refresh-cache", scenario=failure, requests=count, rc=14)
                    assert snapshot(cache) == stale
                invoke("refresh-cache", scenario="race", requests=3, rc=9)
                Path("/tmp/sysupgrade.img").unlink()
                assert snapshot(cache) == stale
                if phase == "removed":
                    # A signed synthetic pair goes through both downloads, exact verification
                    # and cache writes. Never hand the synthetic bytes to a package manager.
                    originals = {p: p.read_bytes() for p in cache_source.iterdir()
                                 if p.name in ("release", "release.sig", "payload.apk", "payload.ipk")}
                    message = cache_source / "release"
                    for size in (1048577, 1048576):
                        data = bytes(size)
                        rows = originals[message].decode().splitlines()
                        for pos, kind in enumerate(("ipk", "apk"), 3):
                            (cache_source / ("payload." + kind)).write_bytes(data)
                            rows[pos] = f"{kind} {size} {hashlib.sha256(data).hexdigest()}"
                        message.write_text("\n".join(rows) + "\n")
                        (cache_source / "release.sig").unlink()
                        run(usign, "-S", "-s", work / "key", "-m", message)
                        run(usign, "-V", "-p", work / "key.pub", "-m", message)
                        if size > 1048576:
                            invoke("refresh-cache", scenario="boundary", requests=2, rc=14)
                            assert snapshot(cache) == stale
                        else:
                            # Leave the valid signed manifest at the limit while the local
                            # transport serves an extra byte, first native then companion.
                            transfers = work / "transfers"
                            for kind, count in ((fmt, 3), (other, 4)):
                                path = cache_source / ("payload." + kind)
                                path.write_bytes(data + b"x")
                                transfers.write_text("")
                                invoke("refresh-cache", scenario="boundary", requests=count, rc=14)
                                rows = transfers.read_text().splitlines()
                                print(pm, kind, "oversized transfer", rows, flush=True)
                                assert len(rows) == count and rows[-1] == f"payload.{kind} 1048576 63", rows
                                assert snapshot(cache) == stale and snapshot(off) == native_before
                                path.write_bytes(data)
                            # Local HTTP over a private Unix socket exercises a redirect
                            # and a chunked response with no advertised length.
                            class Handler(BaseHTTPRequestHandler):
                                def address_string(self):
                                    return "unix"

                                def do_GET(self):
                                    seen.append(self.path)
                                    if self.path == "/start":
                                        self.send_response(302)
                                        self.send_header("Location", "/asset")
                                        self.end_headers()
                                        return
                                    self.send_response(200)
                                    self.send_header("Transfer-Encoding", "chunked")
                                    self.end_headers()
                                    try:
                                        for offset in range(0, len(body), 16384):
                                            chunk = body[offset:offset + 16384]
                                            self.wfile.write(b"%x\r\n" % len(chunk) + chunk + b"\r\n")
                                        self.wfile.write(b"0\r\n\r\n")
                                    except BrokenPipeError:
                                        if len(body) <= size:
                                            raise

                            socket = Path("/tmp/stream.sock")
                            record = work / "stream-result"
                            for body in (data + b"x", data):
                                seen = []
                                record.unlink(missing_ok=True)
                                with UnixStreamServer(str(socket), Handler) as server:
                                    thread = Thread(target=server.serve_forever, args=(0.05,))
                                    thread.start()
                                    try:
                                        invoke("refresh-cache", scenario="stream", requests=4,
                                               rc=14 if len(body) > size else 0)
                                    finally:
                                        server.shutdown()
                                        thread.join()
                                socket.unlink()
                                assert seen == ["/start", "/asset"], seen
                                cap, rc, written = map(int, record.read_text().split())
                                print(pm, "chunked", len(body), cap, rc, written, flush=True)
                                assert cap == size and 0 < written <= size
                                if len(body) > size:
                                    assert rc == 63 and snapshot(cache) == stale
                                else:
                                    assert rc == 0 and written == size
                                    check_cache(cache_source)
                                    stale_pair()
                                assert snapshot(off) == native_before
                            invoke("refresh-cache", scenario="boundary", requests=4)
                            check_cache(cache_source)
                            check_status("ready")
                        assert snapshot(off) == native_before
                    for path, content in originals.items():
                        path.write_bytes(content)
                    stale_pair()
                    print(pm, "signed 1 MiB cache and oversize control passed", flush=True)
                for mode in ("manual", "notify", "automatic"):
                    invoke("preferences", mode)
                    prefs = pref.read_bytes() if pref.exists() else None
                    invoke("refresh-cache", requests=4)
                    check_cache(cache_source)
                    invoke("refresh-cache")
                    assert (pref.read_bytes() if pref.exists() else None) == prefs
                    assert snapshot(off) == native_before
                    stale_pair()
                invoke("preferences", "manual")
                del env["CHANNEL"]
                invoke(*command, scenario="no-companion", rc=14, requests=4)
                assert snapshot(cache) == stale
                invoke(*command, requests=4)
                check_cache(cache_source)
                (cache / "release.sig").write_bytes((work / "retired.sig").read_bytes())
                check_status("invalid")
                retired = snapshot(cache)
                invoke("refresh-cache")
                assert snapshot(cache) == retired
                invoke(*command, requests=4)
                check_cache(cache_source)
                check_status("ready")
                # A direct package upgrade can leave an older pair signed by a retired key.
                env["CHANNEL"] = "download/v0.3.0"
                for mode in ("manual", "notify", "automatic"):
                    invoke("preferences", mode)
                    prefs = pref.read_bytes() if pref.exists() else None
                    (cache / "release").write_bytes(old_manifest.read_bytes())
                    (cache / "release.sig").write_bytes((work / "retired-release.sig").read_bytes())
                    check_status("invalid")
                    retired = snapshot(cache)
                    if mode == "manual":
                        for name in ("payload.ipk", "payload.apk", "release", "release.sig"):
                            path = cache / name
                            saved = path.read_bytes()
                            path.write_bytes(b"" if name == "release.sig" else saved + b"x")
                            invoke("refresh-cache")
                            path.write_bytes(saved)
                        (cache / "foreign").touch()
                        invoke("refresh-cache")
                        (cache / "foreign").unlink()
                        # Even a matching size and digest above the limit must not trigger
                        # a download. At the limit, try the fixed tag and retain the old
                        # pair when the network fails. Neither synthetic payload is installed.
                        if phase == "removed":
                            payload = cache / "payload.apk"
                            original = payload.read_bytes()
                            for size in (1048577, 1048576):
                                data = bytes(size)
                                payload.write_bytes(data)
                                lines = old_manifest.read_text().splitlines()
                                lines[4] = f"apk {size} {hashlib.sha256(data).hexdigest()}"
                                (cache / "release").write_text("\n".join(lines) + "\n")
                                if size > 1048576:
                                    invoke("refresh-cache")
                                else:
                                    invoke("refresh-cache", scenario="no-companion", requests=4, rc=14)
                                assert payload.read_bytes() == data
                            payload.write_bytes(original)
                            (cache / "release").write_bytes(old_manifest.read_bytes())
                        for failure, count in (("corrupt", 3), ("no-companion", 4), ("full", 4)):
                            invoke("refresh-cache", scenario=failure, requests=count, rc=14)
                            assert snapshot(cache) == retired
                    invoke("refresh-cache", requests=4)
                    check_cache(cache_source)
                    check_status("ready")
                    invoke("refresh-cache")
                    assert (pref.read_bytes() if pref.exists() else None) == prefs
                    assert snapshot(off) == native_before
                invoke("preferences", "manual")
                del env["CHANNEL"]
                print(pm, phase, "retired signer cache refresh passed", flush=True)
                (cache / "release.sig").unlink()
                invoke("refresh-cache")
                invoke(*command, requests=4)
                check_cache(cache_source)
                shutil.rmtree(cache)
                cache.mkdir(mode=0o700)
                (cache / "payload.apk").symlink_to(cache_source / "payload.apk")
                invoke(*command, rc=4, requests=2)
                assert (cache / "payload.apk").is_symlink()
                shutil.rmtree(cache)
                assert snapshot(off) == native_before and snapshot(base / "etc") == before
                del env["CURRENT"]
                print(pm, phase, "manual cache repair passed", flush=True)
            if cache_only:
                continue
            assert "gl-fygc-helper register-local" in invoke("--help")
            invoke("cache-release")
            check_cache(cache_source)
            check_status("ready")
            if phase == "stock" and registered:
                env["FYGC_CORE_ONLY"] = "0"
                check_status("ready")
                env["FYGC_CORE_ONLY"] = "1"
                for path in (cache / ("payload." + other), cache / "release.sig", base / "usr/bin/fygc-verify"):
                    original = path.read_bytes()
                    path.write_bytes(original[:-12] + bytes([original[-12] ^ 1]) + original[-11:])
                    check_status("invalid")
                    path.write_bytes(original)
                (cache / "release.sig").unlink()
                check_status("invalid")
                invoke("cache-release")
                check_status("ready")
            if pm == "opkg" and registered:
                original = db.read_bytes()
                broken = original.removesuffix(b"Status: install user installed\n") + b"Status: install ok half-configured\n"
                db.write_bytes(broken)
                assert "registration broken" in invoke("status").splitlines()
                invoke("register-local", rc=4)
                assert "check purge refuse database" in invoke("purge", "--dry-run", rc=4)
                assert db.read_bytes() == broken and native_installed()
                db.write_bytes(original)
            if pm == "apk" and registered:
                original = db.read_bytes()
                # Uppercase S also occurs on healthy installs. Ignore flags on adjacent packages.
                db.write_bytes(original + b"f:S\n\nP:gl-fygc-helper-extra\nf:sS\n\n")
                check_status("ready")
                assert not invoke("register-local")
                for flag in (b"sS", b"fS", b"xS"):
                    broken = original + b"f:" + flag + b"\n\nP:other\nf:S\n\n"
                    db.write_bytes(broken)
                    status = invoke("status").splitlines()
                    assert status[-2:] == ["registration broken", f"state {phase}"], status
                    invoke("register-local", rc=4)
                    assert "check purge refuse database" in invoke("purge", "--dry-run", rc=4)
                    assert db.read_bytes() == broken and native_installed()
                db.write_bytes(original)
            if registered:
                assert not invoke("register-local", scenario="nginx-fail")
            else:
                invoke("register-local", scenario="starting", rc=9)
                invoke("register-local", scenario="full", rc=14)
                local = cache / ("payload." + fmt)
                original = local.read_bytes()
                local.write_bytes(original + b"x")
                invoke("register-local", rc=14)
                local.unlink()
                local.symlink_to(cache_source / local.name)
                invoke("register-local", rc=14)
                check_status("invalid")
                local.unlink()
                invoke("cache-release")
                assert not native_installed()
                if pm == "apk":
                    # No online transaction before registration, even with a matching cache.
                    invoke("update", "--confirm-" + phase, rc=4)
                    invoke("preferences", "automatic", rc=4)
                    pref.write_text("FYGC1 automatic - - - -\n")
                    pref.chmod(0o600)
                    pending = pref.read_bytes()
                    invoke("scheduled", rc=4)
                    assert pref.read_bytes() == pending and not native_installed()
                    invoke("preferences", "manual")
                if phase == "removed":
                    if pm == "opkg":
                        invoke("preferences", "notify")
                    # Keep Settings can introduce a generated config while the
                    # old removal record still holds the original. Neither copy
                    # may be consumed by same-version package registration.
                    journal = base / "etc/gl-fygc-helper"
                    clean = work / (base.name + "-clean")
                    shutil.copytree(journal, clean)
                    config = base / "etc/config/mptun"
                    config.write_bytes((base / "rom/etc/config/mptun").read_bytes() + b"# generated\n")
                    invoke("reapply")
                    duplicate = journal / "saved/etc/config/mptun.fygc-1"
                    assert duplicate.is_file() and "recovery review" in invoke("status")
                    invoke("purge", "--dry-run", rc=4)
                    invoke("restore", rc=13)
                    invoke("update", "--confirm-removed", rc=4)
                    required = base / "rom/usr/sbin/rtty"
                    held = required.with_suffix(".held")
                    required.rename(held)
                    invoke("register-local", rc=4)
                    held.rename(required)
                    original = duplicate.read_bytes()
                    duplicate.write_bytes(original + b"x")
                    invoke("register-local", rc=4)
                    duplicate.write_bytes(original)
                    extra = journal / "unexpected"
                    extra.touch()
                    invoke("register-local", rc=4)
                    extra.unlink()
                    assert not native_installed()
                saved = snapshot(base / "etc")
                assert invoke("register-local") == "installed 0.3.0\n"
                if pm == "apk":
                    assert (off / "etc/apk/world").read_text().splitlines() == ["gl-fygc-helper"]
                assert native_installed() and snapshot(base / "etc") == saved
                if phase == "removed":
                    assert "recovery review" in invoke("status")
                    shutil.rmtree(journal)
                    clean.rename(journal)
                    invoke("preferences", "manual")
                if pm == "apk":
                    # Reflect the native registration in the separate engine fixture.
                    registered = True
                    with (base/"lib/apk/db/installed").open("a") as f:
                        f.write("\nP:gl-fygc-helper\n")
                else:
                    shutil.rmtree(off)
                    seed()
            shutil.rmtree(cache)
            assert "updates manual 0.3.0 - - - -" in invoke("status")
            assert not invoke("scheduled") and not pref.exists() and not worker.exists()
            invoke("preferences", "bogus", rc=2)
            invoke("preferences", "notify", scenario="no-procd", rc=4)
            assert not pref.exists()
            if pm == "opkg" and phase == "stock" and not registered:
                invoke("preferences", "notify", scenario="silent-procd", rc=4)
                assert not pref.exists()
            invoke("preferences", "notify")
            assert worker.exists() and pref.stat().st_mode & 0o777 == 0o600
            worker.unlink()
            invoke("resume-updates")
            assert worker.exists()
            initial = pref.read_bytes()
            for malformed in (initial + b"x", redirect(initial, b"notify", b"automatic\x00"),
                              b"FYGC1 automatic 1.2.3 - - 1800000000\n"):
                pref.write_bytes(malformed)
                invoke("scheduled", rc=15)
                invoke("status", rc=17)
                invoke("preferences", "manual", rc=4)
                env["FYGC_CORE_ONLY"] = "0"
                invoke("preferences", "manual")
                assert not pref.exists() and not worker.exists()
                env["FYGC_CORE_ONLY"] = "1"
                assert "updates manual" in invoke("status")
                invoke("preferences", "notify")
            pref.write_bytes(initial)
            pref.chmod(0o644)
            env["FYGC_CORE_ONLY"] = "0"
            invoke("preferences", "manual", rc=4)
            invoke("scheduled", rc=15)
            pref.chmod(0o600)
            pref.unlink()
            pref.symlink_to(base / "etc/config/gl_ddns")
            invoke("scheduled", rc=15)
            invoke("preferences", "manual", rc=4)
            assert pref.is_symlink()
            env["FYGC_CORE_ONLY"] = "1"
            pref.unlink()
            pref.write_bytes(initial)
            pref.chmod(0o600)
            fd = os.open(base / "etc", os.O_RDONLY)
            try:
                fcntl.flock(fd, fcntl.LOCK_EX)
                invoke("status", rc=9)
                env["FYGC_CORE_ONLY"] = "0"
                busy = invoke("status").splitlines()
                assert busy[-1] == f"state {phase}" and not any(
                    line.startswith(("cache ", "registration ")) for line in busy
                ), busy
                env["FYGC_CORE_ONLY"] = "1"
                invoke("scheduled", rc=9)
                invoke("resume-updates", rc=9)
            finally:
                os.close(fd)
            # Simulate procd's command with an accelerated clock. Fail the second
            # sleep to terminate the real worker loop after one successful check.
            pauses = work / "pauses"
            pauses.write_text("")
            wrapper("pause", 'echo "$1" >>"$WORK/pauses"\n[ "$1" = 120 ]')
            watch = redirect(script, 'sleep "$1" & sleeper=', '"$WORK/tools/pause" "$1" & sleeper=')
            watch = redirect(watch, 'worker_sleep 120', 'plugin_engine=$ROOT$plugin_engine\n\tworker_sleep 120')
            engine.write_text(watch)
            invoke("watch-updates", requests=2, rc=1, scenario="nginx-fail")
            assert pauses.read_text().splitlines() == ["120", "3600"]
            engine.write_text(script)
            status = invoke("status")
            assert f"updates notify 0.3.0 {version} firmware 1000000000 1800000000" in status, status
            assert 'VERSION="0.3.0"' in (off / "usr/bin/gl-fygc-helper").read_text()
            invoke("scheduled", clock="1800086399")
            if not registered and phase == "stock":
                release, signature = out / "release", out / "release.sig"
                cached, original, sig = pref.read_bytes(), release.read_bytes(), signature.read_bytes()
                for stamp, rc in [(b"0999999999", 14), (b"1000000001", 0)]:
                    release.write_bytes(redirect(redirect(original, b"1000000000", stamp), b"warning firmware\n", b""))
                    signature.unlink()
                    run(usign, "-S", "-s", work / "key", "-m", release)
                    invoke("scheduled", clock="1800086400", requests=2, rc=rc)
                    if rc:
                        assert pref.read_bytes() == cached
                    else:
                        assert f"updates notify 0.3.0 {version} - - 1800086400" in invoke("status")
                release.write_bytes(original)
                signature.write_bytes(sig)
                invoke("scheduled", clock="1800172800", requests=2, rc=14)
                assert b"1000000001 - " in pref.read_bytes()
                pref.write_bytes(cached)
            invoke("preferences", "automatic")
            invoke("scheduled", clock="1800086399")
            (base / "sysupgrade.tgz").touch()
            invoke("scheduled", clock="1800086400", rc=9)
            (base / "sysupgrade.tgz").unlink()
            saved = pref.read_bytes()
            invoke("scheduled", clock="1800086400", scenario="nginx-fail", rc=4)
            invoke("scheduled", clock="1800086400", scenario="corrupt", rc=14, requests=3)
            assert pref.read_bytes() == saved
            # A trusted older cache must not cause a fifth request.
            if registered:
                invoke("cache-release")
                check_status("ready")
                if phase == "removed":
                    (cache / "release").write_bytes(old_manifest.read_bytes())
                    (cache / "release.sig").write_bytes((work / "trusted-old.sig").read_bytes())
                    check_status("stale")
                prior = snapshot(cache)
            retry = recovery and registered
            transient = retry and phase == "stock"
            scenario = "transient" if transient else "no-companion" if registered else "starting"
            (work / "engine-log").write_text("")
            result = invoke("scheduled", clock="1800086400", requests=5 if retry else 4, scenario=scenario)
            failed_refresh = registered and not transient
            assert not (work / "hook-worker").exists()
            if failed_refresh:
                assert "Offline installer cache unavailable" in (work / "engine-log").read_text()
            assert result == f"installed {version}\n", result
            assert native_installed()
            if pm == "apk":
                assert (off / "etc/apk/world").read_text().splitlines() == ["gl-fygc-helper"]
            assert pref.read_text() == f"FYGC1 automatic {version} 1000000000 firmware 1800086400\n"
            invoke("scheduled", clock="1800086401")
            if pm == "opkg" and phase == "stock" and not registered:
                invoke("preferences", "manual", scenario="silent-delete", rc=4)
                assert worker.exists() and pref.exists()
            invoke("preferences", "manual")
            assert not pref.exists() and not worker.exists()
            invoke("scheduled")
            if failed_refresh:
                assert snapshot(cache) == prior
            else:
                check_cache(out)
            # Read with the actual replacement engine. The synthetic router holds the cache and
            # vendor database, while the native installer writes its files under a separate root.
            # A promoted reserve no longer trusts the retired working signer.
            expected_cache = ("invalid" if recovery else "stale") if failed_refresh else "ready"
            # The replacement engine checks the digest of its own installed verifier.
            live_verifier = base / "usr/bin/fygc-verify"
            previous = live_verifier.read_bytes()
            try:
                live_verifier.write_bytes((off / "usr/bin/fygc-verify").read_bytes())
                check_status(expected_cache, off / "usr/bin/gl-fygc-helper")
            finally:
                live_verifier.write_bytes(previous)
            shutil.rmtree(cache)
            assert snapshot(base / "etc") == before
            print(pm, phase, registered, "schedule passed", flush=True)
            shutil.rmtree(off)
            seed()
            cases = ["wrong-state", "busy", "archive", "cleanup", "damaged", "corrupt", "race", "ok"]
            if pm == "apk":
                cases.insert(2, "wrong-key")
            for case in cases:
                log.write_text("")
                marker = Path("/tmp/sysupgrade.img")
                if case == "archive":
                    marker = base / "sysupgrade.tgz"
                if case == "cleanup":
                    marker = base / "etc/.gl-fygc-restored"
                if case in ("busy", "archive", "cleanup"):
                    marker.touch()
                if case == "damaged":
                    (base / "usr/bin/fygc-verify").chmod(0o644)
                confirm = ("stock" if phase == "removed" else "removed") if case == "wrong-state" else phase
                result = subprocess.run([*shell, engine, "update", "--confirm-" + confirm],
                                        env=dict(env, CASE=case), capture_output=True, text=True, timeout=40)
                marker.unlink(missing_ok=True)
                print(pm, phase, registered, case, result.returncode, result.stdout.strip(), flush=True)
                assert (result.returncode == 0) == (case == "ok"), result.stderr
                if case == "damaged":
                    (base / "usr/bin/fygc-verify").chmod(0o755)
                expected_rc = {"busy": 9, "race": 9, "archive": 9, "cleanup": 13, "damaged": 15,
                               "wrong-state": 4, "corrupt": 14, "wrong-key": 14, "ok": 0}
                assert result.returncode == expected_rc[case], result.stderr
                assert result.stdout == (f"installed {version}\n" if case == "ok" else "")
                rows = log.read_text().splitlines()
                assert len(rows) == (0 if case in ("wrong-state", "busy", "archive", "cleanup", "damaged") else (4 if case == "ok" else 3)), result.stderr
                assert all(not Path(d).exists() for d in rows)
                assert native_installed() == (registered or case == "ok")
                if case == "ok":
                    check_cache(out)
                    if not registered:
                        invoke("register-local", rc=14)
                    shutil.rmtree(cache)
                assert before == snapshot(base / "etc")
                expected = version if case == "ok" else "0.3.0"
                assert f'VERSION="{expected}"' in (off / "usr/bin/gl-fygc-helper").read_text()
            def verify_package(ok):
                result = subprocess.run([*shell, off / "usr/bin/gl-fygc-helper", "verify-package"],
                                        env=dict(env, FYGC_ROOT=str(off)))
                assert result.returncode == (0 if ok else 3)

            verify_package(True)
            link = off / "etc/rc.d/S11gl-fygc-helper"
            target = os.readlink(link)
            link.unlink()
            verify_package(False)
            for bad in [target + "\n", "../init.d/other"]:
                link.symlink_to(bad)
                verify_package(False)
                link.unlink()
            link.symlink_to(target)
            for name in paths:
                path = off / name
                if path != link:
                    bits = path.stat().st_mode & 0o7777
                    path.chmod(bits | 0o002)
                    verify_package(False)
                    path.chmod(bits)
            verify_package(True)
            def clear_repair():
                # A stale dashboard cannot erase an intervening repair marker. CLI recovery can.
                before = pref.read_bytes()
                for action in (("prepare", "--confirm-0755"), ("remove",), ("restore",),
                               ("purge", "--confirm-" + phase)):
                    invoke(*action, rc=15)
                    assert pref.read_bytes() == before
                invoke("preferences", "manual", rc=4)
                assert pref.read_bytes() == before
                env["FYGC_CORE_ONLY"] = "0"
                # Recovery via CLI still requires intact package files during repair.
                companion = base / "www/fygc.js"
                saved_js = companion.read_bytes()
                companion.write_bytes(saved_js + b"damaged")
                invoke("remove" if phase == "stock" else "restore", rc=15)
                assert pref.read_bytes() == before
                companion.write_bytes(saved_js)
                invoke("preferences", "manual")
                env["FYGC_CORE_ONLY"] = "1"

            for damage in ("partial", "mode"):
                shutil.rmtree(off)
                seed()
                result = subprocess.run([*shell, engine, "update", "--confirm-" + phase],
                                        env=dict(env, CASE=damage), capture_output=True, text=True, timeout=40)
                assert result.returncode == 16 and not result.stdout and "package files do not match" in result.stderr
                verify_package(False)
                assert "updates manual 0.3.0 - repair repair " in invoke("status")
                invoke("update", "--confirm-" + phase, rc=15)
                clear_repair()
                assert not pref.exists()
                print(pm, phase, registered, damage, "upgrade rejected")
            # A failed postinst has no access to the parent lock. The
            # parent's recheck inherits the locked directory descriptor.
            if not registered and phase == "stock":
                shutil.rmtree(off)
                seed()
                conf = base / "etc/nginx/gl-conf.d/fygc.conf"
                disabled = conf.with_name("fygc.conf.fygc-disabled")
                conf.parent.chmod(0o755)
                conf.parent.parent.chmod(0o755)
                invoke("update", "--confirm-stock", scenario="postfail", requests=3, rc=16)
                assert disabled.is_file() and not conf.exists()
                assert "updates manual 0.3.0 - repair repair " in invoke("status")
                invoke("update", "--confirm-stock", rc=15)
                disabled.rename(conf)
                (base / "www/gl_home.html").write_text("fixture")
                clear_repair()
            # Pause after the installer may have written data, even on the next day.
            shutil.rmtree(off)
            seed()
            invoke("preferences", "automatic")
            invoke("scheduled", scenario="mode", requests=3, rc=16)
            assert "updates automatic 0.3.0 - repair repair 1800000000" in invoke("status")
            invoke("scheduled", clock="1800086400", rc=15)
            invoke("resume-updates", rc=4)
            clear_repair()
            assert not pref.exists() and not worker.exists()
            print(pm, phase, registered, "automatic retry blocked", flush=True)
