#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Isolated update integration with real signed packages. Run in a networkless bwrap PID namespace."""
import fcntl
import hashlib
import io
from itertools import product
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
from tempfile import TemporaryDirectory

from hook_fixture import postinst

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
    args = ["--apk", apk, "--update-key", work / "key.pub", "--apk-sign-key", work / "apk.pem"]
    run(sys.executable, "packaging/manifest.py", *args, "--firmware-warning", "--out", out, "--published", "1000000000")
    run(usign, "-S", "-s", work / "key", "-m", out / "release")
    version = (out / "release").read_text().splitlines()[1].split()[1]
    old = work / "old"
    shutil.copytree("src", old / "src", symlinks=True)
    shutil.copytree("packaging", old / "packaging")
    source = old / "src/scripts/gl-fygc-helper"
    source.write_text(source.read_text().replace(f'VERSION="{version}"', 'VERSION="0.3.0"'))
    run(sys.executable, old / "packaging/build.py", *args)
    cache_source = work / "cache_source"
    run(sys.executable, old / "packaging/manifest.py", *args, "--out", cache_source, "--published", "1000000000")
    run(usign, "-S", "-s", work / "key", "-m", cache_source / "release")
    postinst(out, next(out.glob("*.ipk")), "FYGC_ROOT")
    postinst(cache_source, next(cache_source.glob("*.ipk")), "FYGC_ROOT")
    for kind in ("apk", "ipk"):
        next(cache_source.glob("*." + kind)).rename(cache_source / ("payload." + kind))
    cache_source.chmod(0o700)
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
while [ "$1" != --output ]; do shift; done
asset=${3##*/}
[ "$3" = "https://github.com/RemoteToHome-io/gl-fygc-helper/releases/${CHANNEL:-latest/download}/$asset" ]
printf '%s\n' "$PWD" >>"$WORK/log"
if [ "$CASE" = no-companion ] && [ "$2" = "payload.$OTHER" ]; then exit 22; fi
if [ "${CURRENT:-}" = 1 ]; then
    case "$asset" in
        gl-fygc-helper_0.3.0-1_all.ipk) asset=payload.ipk ;;
        gl-fygc-helper-0.3.0-r1.apk) asset=payload.apk ;;
        release|release.sig) ;;
        *) exit 22 ;;
    esac
    cat "$WORK/cache_source/$asset" >"$2"
else
    cat "$WORK/out/$asset" >"$2"
fi
if [ "$CASE" = corrupt ] && [ "$2" = "payload.$FMT" ]; then printf x >>"$2"; fi
if [ "$CASE" = race ]; then touch /tmp/sysupgrade.img; fi
''')
    wrapper("opkg", r'''
"$OPKG" -f "$WORK/opkg.conf" --offline-root "$OFF" "$@"
case "$*" in *--simulate*|*--noaction*) ;; *payload.*)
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
        case "$arg" in /tmp/fygc-update.??????/keys) rm "$arg/fygc.pub" ;; esac
    done
fi
"$APK" --root "$OFF" --no-scripts --usermode --force-non-repository "$@"
case "$*" in *--simulate*|*--noaction*) ;; *payload.*)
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
            base = work / (pm + phase + str(registered))
            off = work / ("native-" + base.name)
            base.mkdir()
            run("tests/mkfixture.sh", base, pm, "ddns-on")
            env = dict(PATH=f"{tools}:{root}/tests/stubs:{os.defpath}", FYGC_ROOT=str(base), OTHER=other,
                       FYGC_CORE_ONLY="1", STUB_UBUS=str(root / "tests/stubs/ubus"), WORK=temp, OFF=str(off), APK=str(apk), OPKG=str(opkg), FMT=fmt)
            with tarfile.open(next((old / "build").glob("*.ipk"))) as package:
                stream = io.BytesIO(package.extractfile("./data.tar.gz").read())
            with tarfile.open(fileobj=stream) as data:
                data.extractall(base, filter="data")
                paths = [entry.name[2:] for entry in data]
            def native_installed():
                args = ([apk, "--root", off, "--no-network", "list", "--installed"] if pm == "apk"
                        else [opkg, "-f", work / "opkg.conf", "--offline-root", off, "list-installed"])
                rows = subprocess.check_output(args, text=True).splitlines()
                return any(row.startswith(("gl-fygc-helper-", "gl-fygc-helper ")) for row in rows)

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
                assert 'VERSION="0.3.0"' in (off / "usr/bin/gl-fygc-helper").read_text()

            seed()
            for name in ("www/gl_home.html", "usr/share/gl-ngx/oui-access.lua"):
                (base / name).write_text("fixture")
            (base / "etc/nginx").chmod(0o755)
            (base / "etc/nginx/gl-conf.d").chmod(0o755)
            engine = base / "usr/bin/gl-fygc-helper"
            if phase == "removed":
                run(*shell, engine, "remove", "--yes", env=env, stdout=subprocess.DEVNULL)
            # Redirect only device boundaries. Start with a Keep Settings orphan.
            script = engine.read_text().replace('[ "$MODE" = live ] ||', '[ "$MODE" = fixture ] ||')
            script = script.replace('[ "$MODE" = live ] && [ -n "$PACKAGE_DIGEST" ]',
                                    '[ "$MODE" = fixture ] && [ -n "$PACKAGE_DIGEST" ]')
            script = script.replace("export PATH=/usr/sbin:/usr/bin:/sbin:/bin", "export PATH")
            script = script.replace("/etc/apk/world", '"$OFF/etc/apk/world"')
            script = script.replace("verifier=/usr/bin/", 'verifier=$ROOT/usr/bin/')
            script = script.replace("[ -d /usr/lib/opkg/info", "[ -d $ROOT/usr/lib/opkg/info")
            script = script.replace("[ ! -d /usr/lib/opkg/info", "[ ! -d $ROOT/usr/lib/opkg/info")
            script = script.replace("[ -d /lib/apk/packages", "[ -d $ROOT/lib/apk/packages")
            script = script.replace("[ ! -d /lib/apk/packages", "[ ! -d $ROOT/lib/apk/packages")
            script = script.replace('FYGC_CORE_ONLY=0 "$plugin_engine"', 'FYGC_CORE_ONLY=0 "$OFF$plugin_engine"')
            script = script.replace('package_file_ok "$ROOT$plugin_engine" "$plugin_engine" &&',
                                    'package_file_ok "$OFF$plugin_engine" "$plugin_engine" &&')
            script = script.replace('sha256sum <"$ROOT$plugin_engine"', 'sha256sum <"$OFF$plugin_engine"')
            script = script.replace('"$plugin_engine" guard-ui', '"$ROOT$plugin_engine" guard-ui')
            script = script.replace('"$plugin_engine" verify-package',
                                    'FYGC_ROOT="$OFF" "$OFF$plugin_engine" verify-package')
            script = script.replace("exists /sysupgrade.tgz", 'exists "$ROOT/sysupgrade.tgz"')
            # BusyBox can prefer its built-in date over PATH.
            script = script.replace("date +%s", '"$WORK/tools/date" +%s')
            for applet in ("pidof", "df"):
                script = script.replace(applet + " ", '"$WORK/tools/' + applet + '" ')
            engine.write_text(script)
            if registered:
                db = base / ("usr/lib/opkg/status" if pm == "opkg" else "lib/apk/db/installed")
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

            def invoke(*cmd, rc=0, scenario="ok", requests=0, clock="1800000000", executable=engine):
                log.write_text("")
                result = subprocess.run([*shell, executable, *cmd], text=True, capture_output=True,
                                        env=dict(env, CASE=scenario, CLOCK=clock), timeout=55,
                                        cwd=cache_source if cmd[0] == "cache-release" else root)
                assert result.returncode == rc, (cmd, result.returncode, result.stdout, result.stderr)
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

            invoke("cache-release", scenario="full", rc=14)
            assert not cache.exists()
            check_status("missing")
            invoke("refresh-cache")
            if registered:
                env["CURRENT"] = "1"
                command = ("update", "--confirm-" + phase)
                native_before = snapshot(off)
                invoke("preferences", "automatic")
                invoke("scheduled", requests=2)
                invoke("preferences", "manual")
                assert not cache.exists()
                for failure, count in (("corrupt", 3), ("no-companion", 4), ("full", 4)):
                    invoke(*command, scenario=failure, rc=14, requests=count)
                    assert not cache.exists()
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
                env["CHANNEL"] = "download/v0.3.0"
                del env["CURRENT"]
                # A newer signed release returned for the tag must never trigger an install.
                invoke("refresh-cache", requests=2, rc=14)
                env["CURRENT"] = "1"
                for failure, count in (("corrupt", 3), ("no-companion", 4), ("full", 4)):
                    invoke("refresh-cache", scenario=failure, requests=count, rc=14)
                    assert snapshot(cache) == stale
                invoke("refresh-cache", scenario="race", requests=3, rc=9)
                Path("/tmp/sysupgrade.img").unlink()
                assert snapshot(cache) == stale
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
            for malformed in (initial + b"x", initial.replace(b"notify", b"automatic\x00"),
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
            watch = script.replace('sleep "$1" & sleeper=', '"$WORK/tools/pause" "$1" & sleeper=')
            watch = watch.replace('worker_sleep 120', 'plugin_engine=$ROOT$plugin_engine\n\tworker_sleep 120')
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
                    release.write_bytes(original.replace(b"1000000000", stamp).replace(b"warning firmware\n", b""))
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
            failed_refresh = phase == "stock" and registered
            if failed_refresh:
                invoke("cache-release")
                check_status("ready")
            result = invoke("scheduled", clock="1800086400", requests=4,
                            scenario="no-companion" if failed_refresh else "starting")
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
            check_cache(cache_source if failed_refresh else out)
            # Read with the actual replacement engine. The synthetic router holds the cache and
            # vendor database, while the native installer writes its files under a separate root.
            check_status("stale" if failed_refresh else "ready", off / "usr/bin/gl-fygc-helper")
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
