#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline package contract and lifecycle test. Pass an apk-tools v3 executable."""
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

from hook_fixture import engine_log, managed_hook, postinst, redirect, redirect_cache

ROOT = Path(__file__).resolve().parents[1]
APK = sys.argv[1]
POSTREMOVE = (ROOT / "packaging/postremove").read_bytes()
HOOK = (ROOT / "packaging/reload").read_bytes()
KEEP = {line[1:] for p in (ROOT / "src/upgrade/keep.d").iterdir()
        for line in p.read_text().splitlines() if not line.endswith("/")}
KEEP.remove("etc/gl-fygc-updates")  # opt-in data, never installed by a package
LINK = "etc/rc.d/S11gl-fygc-helper"
KIT_DIR = "usr/share/gl-fygc-helper"
KIT = ("KEYRING", "gl-open-repo-setup.sh", "gl-open-repo-keyring_1.1.0_all.ipk",
       "gl-open-repo-keyring-1.1.0.apk")


def test_kit(work):
    # Run the real builder against an isolated copy. Check each pinned file independently.
    tree = work / "source"
    shutil.copytree(ROOT / "src", tree / "src", symlinks=True)
    shutil.copytree(ROOT / "packaging", tree / "packaging")
    cmd = [sys.executable, tree / "packaging/build.py", "--out", tree / "out"]
    for name in KIT:
        path = tree / "src/repo" / name
        assert not path.is_symlink() and not path.parent.is_symlink()
        original = path.read_bytes()
        path.write_bytes(original + b"x")
        result = subprocess.run(cmd, capture_output=True)
        assert result.returncode and b"Setup kit checksum mismatch: " + name.encode() in result.stderr, result
        assert not (tree / "out").exists()
        path.write_bytes(original)
    subprocess.run(cmd, check=True)


def unpack(stream, install_root=None):
    result = {}
    with tarfile.open(fileobj=io.BytesIO(stream), mode="r:gz") as archive:
        for item in archive:
            name = item.name.removeprefix("./")
            assert item.uid == item.gid == 0 and name not in result
            if install_root is not None and item.isdir():
                assert name == KIT_DIR and item.mode == 0o755
                assert item.mtime == int(os.environ.get("SOURCE_DATE_EPOCH", "1797033600"))
                assert item.uname == item.gname == "root"
                (install_root / name).mkdir()
                continue
            assert item.isfile() or (name == LINK and item.issym())
            data = item.linkname if item.issym() else archive.extractfile(item).read()
            if install_root is not None:
                assert name in KEEP, name
                target = install_root / name
                if item.issym():
                    target.symlink_to(data)
                else:
                    target.write_bytes(data)
            result[name] = (data, item.mode)
    return result


def compare_packages(ipk, apk, install_root):
    outer = unpack(ipk.read_bytes())
    assert list(outer) == ["debian-binary", "data.tar.gz", "control.tar.gz"]
    assert outer["debian-binary"][0] == b"2.0\n"
    control = unpack(outer["control.tar.gz"][0])
    description = next(line.removeprefix("Description: ") for line in
                       control["control"][0].decode().splitlines() if line.startswith("Description: "))
    assert "GitHub" in description and "Manual" in description and "public IP" in description
    assert control["postrm"] == (POSTREMOVE, 0o755)
    # Seed the shared firmware directories only. Each child must have a parent when read.
    for name in KEEP:
        parent = Path(name).parent
        if parent == Path(KIT_DIR):
            parent = parent.parent
        (install_root / parent).mkdir(parents=True, exist_ok=True)
    assert not (install_root / KIT_DIR).exists()
    payload = unpack(outer["data.tar.gz"][0], install_root)
    digest = hashlib.sha256(payload["usr/bin/gl-fygc-helper"][0]).hexdigest().encode()
    hook = HOOK.replace(b"@ENGINE_HASH@", digest)
    assert control["postinst"] == (hook, 0o755)
    assert payload.keys() == KEEP
    for name in KIT:
        assert payload["usr/share/gl-fygc-helper/" + name] == ((ROOT / "src/repo" / name).read_bytes(), 0o644)
    version, ipk_pin, apk_pin = (ROOT / "src/repo/KEYRING").read_text().splitlines()
    assert version == "version 1.1.0"
    for kind, line, name in (("ipk", ipk_pin, KIT[2]), ("apk", apk_pin, KIT[3])):
        digest = hashlib.sha256(payload["usr/share/gl-fygc-helper/" + name][0]).hexdigest()
        assert line == f"{kind} {name} {digest}"
    for data, _ in payload.values():
        if isinstance(data, bytes):
            assert b"--with-ddns" not in data and b"core+ddns" not in data
    assert payload[LINK] == ("../init.d/gl-fygc-helper", 0o777)
    assert payload["etc/nginx/gl-conf.d/fygc.conf"][1] == 0o600
    doc = json.loads(subprocess.check_output([APK, "adbdump", "--format", "json", apk]))
    assert doc["info"]["arch"] == "noarch"
    assert doc["info"]["description"] == description
    assert doc["scripts"] == {"post-install": hook.decode(), "post-upgrade": hook.decode(),
                              "post-deinstall": POSTREMOVE.decode()}
    seen = set()
    for entry in doc["paths"]:
        for f in entry.get("files", []):
            name = entry["name"] + "/" + f["name"]
            assert name not in seen
            seen.add(name)
            data, mode = payload[name]
            assert f["acl"] == {"mode": mode, "user": "root", "group": "root"}
            if name == LINK:
                assert bytes.fromhex(f["target"])[2:].decode() == data
            else:
                assert hashlib.sha256(data).hexdigest() == f["hash"]
    assert seen == KEEP
    return payload


def lifecycle(root, apk, payload, mode):
    root.mkdir()
    etc = root / "etc"
    etc.mkdir()
    etc.chmod(mode)
    sentinels = ["etc/config/gl_ddns", "www/gl_home.html", "etc/gl-fygc-helper/state",
                 "etc/apk/repositories.d/customfeeds.list",
                 "etc/apk/keys/gl-open-repo-11dd7253ededdeba5aaf9d633eb34f02.pem"]
    for path in sentinels:
        file = root / path
        file.parent.mkdir(exist_ok=True, parents=True)
        file.write_bytes(b"# unchanged\n")
    args = [APK, "--root", root, "--no-network", "--no-scripts"]
    subprocess.run([*args, "add", "--usermode", "--initdb", "--allow-untrusted",
                    "--force-non-repository", apk], check=True)
    for name, (content, bits) in payload.items():
        file = root / name
        assert (os.readlink(file) if name == LINK else file.read_bytes()) == content
        assert file.lstat().st_mode & 0o7777 == bits
    assert etc.stat().st_mode & 0o7777 == mode
    listed = subprocess.check_output([APK, "--root", root, "--no-network", "info", "-L", "gl-fygc-helper"], text=True)
    assert set(listed.splitlines()[1:]) - {""} == KEEP
    simulated = subprocess.check_output([*args, "--simulate", "del", "gl-fygc-helper"], text=True)
    assert simulated.startswith("(1/1) Purging gl-fygc-helper (")
    assert all(os.path.lexists(root / path) for path in KEEP)
    subprocess.run([*args, "del", "gl-fygc-helper"], check=True)
    assert not any(os.path.lexists(root / path) for path in KEEP)
    assert all((root / path).read_bytes() == b"# unchanged\n" for path in sentinels)
    assert etc.stat().st_mode & 0o7777 == mode


def test_reload(work):
    log = work / "log"
    stub = work / "nginx"
    stub.write_text("""#!/bin/sh
echo "$*" >> "$LOG"
if [ "$FAIL" = "$1" ]; then echo 'nginx failure' >&2; exit 1; fi
if [ "$1" = -t ] && [ "${2:-}" != -q ]; then echo 'syntax is ok' >&2; fi
""")
    stub.chmod(0o755)
    pidof = work / "pidof"
    pidof.write_text('#!/bin/sh\n[ "$1" = nginx ] && exit "${PID_STATUS:-0}"\n')
    pidof.chmod(0o755)
    install = work / "postinst"
    helper = work / "guard"
    helper.write_text('''#!/bin/sh
echo "$*" >> "$LOG"
case "${PROBE:-}" in
    transient) [ "$(grep -c tick "$LOG")" -le 2 ] || exit 0 ;;
    delayed) [ "$(grep -c tick "$LOG")" -le 24 ] || exit 0 ;;
    held) ;;
    upgrade) exit 9 ;;
    failed) echo "cache reason user-private-value"; exit 14 ;;
    invalid) echo "cache reason invalid-cache"; exit 0 ;;
    reason-*) echo "cache reason ${PROBE#reason-}"; exit 14 ;;
    *) exit "$GUARD" ;;
esac
echo "check busy refuse writer-lock"
exit 9
''')
    helper.chmod(0o755)
    digest = hashlib.sha256(helper.read_bytes()).hexdigest()
    install.write_text(HOOK.decode().replace("@ENGINE_HASH@", digest)
                       .replace("/etc/gl-fygc-cache", str(work / "cache"))
                       .replace("/www/gl_home.html", str(stub))
                       .replace("/usr/share/gl-ngx/oui-access.lua", str(stub))
                       .replace("/usr/bin/gl-fygc-helper", str(helper)))
    install.chmod(0o755)
    cache = work / "cache"
    cache.mkdir(mode=0o700)  # incomplete cache must not launch a worker
    for offline, arg, fail, expected in [
        ("", "configure", "", ["-t -q", "-s reload"]),
        ("", "remove", "", ["-t -q", "-s reload"]),
        ("", "upgrade", "", []),
        ("/image", "configure", "", []),
        ("", "configure", "-t", ["-t -q", "guard-ui"]),
        ("", "configure", "-s", ["-t -q", "-s reload"]),
        ("", "configure", "stopped", ["-t -q"]),
        ("", "configure", "probe", ["-t -q"]),
        ("", "configure", "guard", ["-t -q", "guard-ui"]),
    ]:
        log.write_text("")
        env = dict(PATH=f"{work}:/usr/bin:/bin", LOG=str(log), FAIL=fail, IPKG_INSTROOT=offline)
        env.update(PID_STATUS={"stopped": "1", "probe": "2"}.get(fail, "0"),
                   GUARD="3" if fail == "guard" else "10")
        if fail == "guard":
            env["FAIL"] = "-t"
        result = subprocess.run([install, arg], env=env, capture_output=True, text=True)
        if fail in ("-t", "-s", "guard"):
            assert "nginx failure" in result.stderr
        else:
            assert not result.stderr, result.stderr
        assert (result.returncode != 0) == (fail in ("-s", "probe", "guard"))
        assert log.read_text().splitlines() == expected

    # Redirect every device path before exercising direct native deletion.
    hook, pref, engine = work / "postremove", work / "pref", work / "engine"
    cache.rmdir()
    original_probe = pidof.read_bytes()
    # Drive the actual opkg configure hook with a controlled clock and manager.
    # A failed process probe must never count as an idle package manager.
    for name, body in {
        "sleep": 'if [ -e /proc/$$/fd/7 ]; then echo inherited >>"$LOG"; fi; echo tick >>"$LOG"',
        "logger": 'echo "$*" >>"$LOG"',
        "pidof": """
case "$1" in
nginx) exit 0 ;;
apk) exit 1 ;;
opkg)
    case "$PROBE" in
        delayed) [ "$(grep -c tick "$LOG")" -le 9 ] ;;
        busy) exit 0 ;;
        error) exit 2 ;;
        fresh|finished) [ "$(grep -c tick "$LOG")" -eq 1 ] ;;
        *) exit 1 ;;
    esac ;;
esac""",
    }.items():
        tool = work / name
        tool.write_text("#!/bin/sh\n" + body + "\n")
        tool.chmod(0o755)
    # Source and wait for children so a mistaken launch cannot escape the assertion.
    for kind in ("empty", "file", "dangling", "linked"):
        if kind == "empty":
            cache.mkdir()
        elif kind == "file":
            cache.touch()
        else:
            cache.symlink_to(work / ("absent" if kind == "dangling" else "foreign"))
            if kind == "linked":
                (work / "foreign").mkdir()
                (work / "foreign/release.sig").touch()
        log.write_text("")
        env = dict(PATH=f"{work}:/usr/bin:/bin", LOG=str(log), FAIL="", GUARD="0", PROBE="fresh")
        subprocess.run(["dash", "-c", '. "$0"; wait', install, "configure"], env=env, check=True, timeout=5)
        assert log.read_text().splitlines() == ["-t -q", "-s reload"], kind
        cache.rmdir() if kind == "empty" else cache.unlink()
    prefix = "-t gl-fygc-helper "
    failure = prefix + "Offline installer cache refresh failed "
    skipped = prefix + "Offline installer cache refresh skipped, "
    for probe, expected in (("fresh", ["tick", "tick", "refresh-cache"]),
                            ("transient", ["tick", "refresh-cache"] * 3),
                            ("delayed", ["tick"] * 9 + ["tick", "refresh-cache"] * 16),
                            ("held", ["tick", "refresh-cache"] * 20 + [skipped + "writer lock busy (rc=9)"]),
                            ("upgrade", ["tick", "refresh-cache", failure + "(rc=9 reason=unknown)"]),
                            ("failed", ["tick", "refresh-cache", failure + "(rc=14 reason=unknown)"]),
                            ("invalid", ["tick", "refresh-cache", skipped + "invalid-cache"]),
                            *(("reason-" + why, ["tick", "refresh-cache", failure + f"(rc=14 reason={why})"])
                              for why in ("verifier firmware cleanup preferences repair package registration dashboard none uninstalling lock unconfirmed partial recovery preflight staging pending native companion installation verification unsafe-cache measurement space source publication transaction").split()),
                            ("finished", ["tick", "tick", "refresh-cache"]),
                            ("busy", ["tick"] * 10 + [skipped + "package manager busy"]),
                            ("error", ["tick", prefix + "Package manager status unknown"])):
        if probe == "finished":
            cache.mkdir(mode=0o700)
            (cache / "release.sig").touch()
        log.write_text("")
        env = dict(PATH=f"{work}:/usr/bin:/bin", LOG=str(log), FAIL="", GUARD="0", PROBE=probe)
        subprocess.run(["dash", "-c", 'exec 7<"$LOG"; . "$0"; wait', install, "configure"],
                       env=env, check=True, timeout=5)
        assert log.read_text().splitlines() == ["-t -q", "-s reload", *expected], log.read_text()
    # A managed engine warning must not look like a postinst worker launch.
    guarded = work / "guarded"
    guarded_text = redirect(managed_hook(install.read_text()), "-ef /etc", '-ef "$WORK/etc"')
    guarded_text = redirect(guarded_text, "$3==0 && $4==0", f"$3=={os.getuid()} && $4=={os.getgid()}")
    guarded.write_text(redirect(guarded_text, "/tmp/fygc-update.??????/", '"$WORK"/'))
    env["WORK"] = str(work)
    (work / "etc").mkdir()
    (work / "tools").mkdir()
    (work / "tools/engine-logger").symlink_to(work / "logger")
    engine_text = engine_log((ROOT / "src/scripts/gl-fygc-helper").read_text())
    start = engine_text.index('if ! fetch_companion "$stage"')
    warning = engine_text[start:engine_text.index('\n\t\tfi', start)] + '\nfi'
    marker = work / "hook-worker"
    for shell in (["dash"], ["busybox", "sh"]):
        log.write_text("")
        subprocess.run([*shell, "-c", 'fetch_companion() { return 1; }\n' + warning], env=env, check=True)
        assert log.read_text().strip() == "-t gl-fygc-helper Offline installer cache unavailable"
        # The next managed install must deliver its receipt without launching a worker.
        subprocess.run([*shell, "-c", 'exec 9<etc 8>engine.sha256; flock -n 9 || exit 1; '
                        'dash ./guarded configure; exit $?'], cwd=work, env=env, check=True, timeout=5)
        assert (work / "engine.sha256").read_text().strip() == digest
        assert not marker.exists()
        # Without a receipt, the same hook must trip the guard even for a silent launch.
        result = subprocess.run(["dash", guarded, "configure"], env=env, timeout=5)
        assert result.returncode == 1 and marker.exists()
        marker.unlink()
    pidof.write_bytes(original_probe)
    (work / "sleep").unlink()
    (work / "logger").unlink()
    hook.write_text(POSTREMOVE.decode().replace("/etc/gl-fygc-cache", str(cache)).replace("/etc/gl-fygc-updates", str(pref))
                    .replace("/usr/bin/gl-fygc-helper", str(engine))
                    .replace("$3==0 && $4==0", f"$3=={os.getuid()} && $4=={os.getgid()}"))
    hook.chmod(0o755)
    (work / "ubus").symlink_to(stub)
    env = dict(PATH=f"{work}:/usr/bin:/bin", LOG=str(log), FAIL="")
    def remove(arg="remove", offline=""):
        log.write_text("")
        subprocess.run([hook, arg], env=dict(env, IPKG_INSTROOT=offline), check=True)
        return log.read_text().splitlines()

    pref.write_text("FYGC1 automatic - - - -\n")
    pref.chmod(0o600)
    assert remove("upgrade") == remove(offline="/image") == [] and pref.exists()
    engine.touch()
    assert remove() == ["-t -q", "-s reload"] and pref.exists()
    assert cache.exists()
    engine.unlink()
    saved = pref.rename(work / "saved")
    pending = work / "cache.pending"
    pending.mkdir(mode=0o700)
    (pending / "cache").mkdir(mode=0o700)
    partial = pending / "cache/payload.ipk"
    partial.touch(mode=0o600)
    foreign = pending / ".other"
    foreign.touch()
    remove()
    assert partial.exists() and foreign.exists()
    foreign.unlink()
    with_lock = os.open(work, os.O_RDONLY)
    try:
        fcntl.flock(with_lock, fcntl.LOCK_EX)
        remove()
        assert partial.exists()
    finally:
        os.close(with_lock)
    remove()
    assert not pending.exists()
    pref.symlink_to(saved)
    assert remove() == ["-t -q", "-s reload"] and pref.is_symlink()
    assert not cache.exists()
    pref.unlink()
    saved.rename(pref)
    pref.chmod(0o644)
    assert remove() == ["-t -q", "-s reload"] and pref.exists()
    pref.chmod(0o600)
    assert remove() == ['-S -t 3 call service delete {"name":"fygc-updates"}', "-t -q", "-s reload"]
    assert not pref.exists()
    for mode in ("manual", "automatic", "notify"):
        marker = f"FYGC1 {mode} 0.3.0 1800000000 repair 1800000000\n"
        pref.write_text(marker)
        pref.chmod(0o600)
        assert remove() == ["-t -q", "-s reload"] and pref.read_text() == marker
    env["PID_STATUS"] = "1"
    assert remove() == ["-t -q"]
    env["PID_STATUS"] = "0"
    for fail in ("-t", "-s"):
        env["FAIL"] = fail
        assert subprocess.run([hook, "remove"], env=env).returncode != 0


with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    test_kit(work)
    test_reload(work)
    for build in ("a", "b"):
        subprocess.run([sys.executable, ROOT / "packaging/build.py", "--out", work / build,
                        "--apk", APK], check=True)
    ipk, = (work / "a").glob("*.ipk")
    apk, = (work / "a").glob("*.apk")
    for package in (ipk, apk):
        assert package.read_bytes() == (work / "b" / package.name).read_bytes()
    files = compare_packages(ipk, apk, work / "ipk-root")
    postinst(work, ipk, "OFF")
    assert 'cache="$OFF"/etc/gl-fygc-cache' in (work / "postinst").read_text()
    old = 'if [ -f /etc/gl-fygc-cache/release.sig ]; then'
    assert '$OFF/etc/gl-fygc-cache/release.sig' in redirect_cache(old, True)
    for drift, legacy in ((old, False), (HOOK.decode(), True),
                          (HOOK.decode().replace("cache=/etc", "dir=/etc"), False),
                          (HOOK.decode() + old, False)):
        try:
            redirect_cache(drift, legacy)
        except AssertionError:
            continue
        raise AssertionError("cache redirect accepted unexpected hook")
    for parent in (0o755, 0o775):
        lifecycle(work / str(parent), apk, files, parent)
    print("Reproducible IPK and APK, identical payloads, offline APK add and delete passed")
