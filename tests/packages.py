#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline package contract and lifecycle test. Pass an apk-tools v3 executable."""
import hashlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
APK = sys.argv[1]
POSTREMOVE = (ROOT / "packaging/postremove").read_bytes()
HOOK = (ROOT / "packaging/reload").read_bytes()
KEEP = {line[1:] for p in (ROOT / "src/upgrade/keep.d").iterdir()
        for line in p.read_text().splitlines() if not line.endswith("/")}
KEEP.remove("etc/gl-fygc-updates")  # opt-in data, never installed by a package
LINK = "etc/rc.d/S11gl-fygc-helper"


def unpack(stream):
    result = {}
    with tarfile.open(fileobj=io.BytesIO(stream), mode="r:gz") as archive:
        for item in archive:
            name = item.name.removeprefix("./")
            assert item.uid == item.gid == 0 and name not in result
            assert item.isfile() or (name == LINK and item.issym())
            data = item.linkname if item.issym() else archive.extractfile(item).read()
            result[name] = (data, item.mode)
    return result


def compare_packages(ipk, apk):
    outer = unpack(ipk.read_bytes())
    assert list(outer) == ["debian-binary", "data.tar.gz", "control.tar.gz"]
    assert outer["debian-binary"][0] == b"2.0\n"
    control = unpack(outer["control.tar.gz"][0])
    assert control["postrm"] == (POSTREMOVE, 0o755)
    payload = unpack(outer["data.tar.gz"][0])
    digest = hashlib.sha256(payload["usr/bin/gl-fygc-helper"][0]).hexdigest().encode()
    hook = HOOK.replace(b"@ENGINE_HASH@", digest)
    assert control["postinst"] == (hook, 0o755)
    assert payload.keys() == KEEP
    for data, _ in payload.values():
        if isinstance(data, bytes):
            assert b"--with-ddns" not in data and b"core+ddns" not in data
    assert payload[LINK] == ("../init.d/gl-fygc-helper", 0o777)
    assert payload["etc/nginx/gl-conf.d/fygc.conf"][1] == 0o600
    doc = json.loads(subprocess.check_output([APK, "adbdump", "--format", "json", apk]))
    assert doc["info"]["arch"] == "noarch"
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
    sentinels = ["etc/config/gl_ddns", "www/gl_home.html", "etc/gl-fygc-helper/state"]
    for path in sentinels:
        file = root / path
        file.parent.mkdir(exist_ok=True, parents=True)
        file.write_bytes(b"unchanged")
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
    assert all((root / path).read_bytes() == b"unchanged" for path in sentinels)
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
    helper.write_text('#!/bin/sh\necho "$*" >> "$LOG"\nexit "$GUARD"\n')
    helper.chmod(0o755)
    digest = hashlib.sha256(helper.read_bytes()).hexdigest()
    install.write_text(HOOK.decode().replace("@ENGINE_HASH@", digest)
                       .replace("/etc/gl-fygc-cache", str(work / "cache"))
                       .replace("/www/gl_home.html", str(stub))
                       .replace("/usr/share/gl-ngx/oui-access.lua", str(stub))
                       .replace("/usr/bin/gl-fygc-helper", str(helper)))
    install.chmod(0o755)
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
    cache = work / "cache"
    cache.mkdir(mode=0o700)
    (cache / "release.sig").touch()
    original_probe = pidof.read_bytes()
    # Drive the actual opkg configure hook with a controlled clock and manager.
    # A failed process probe must never count as an idle package manager.
    for name, body in {
        "sleep": 'if [ -e /proc/$$/fd/7 ]; then echo inherited >>"$LOG"; fi; echo tick >>"$LOG"',
        "logger": 'echo skipped >>"$LOG"',
        "pidof": """
case "$1" in
nginx) exit 0 ;;
apk) exit 1 ;;
opkg)
    case "$PROBE" in
        busy) exit 0 ;;
        error) exit 2 ;;
        finished) [ "$(grep -c tick "$LOG")" -eq 1 ] ;;
    esac ;;
esac""",
    }.items():
        tool = work / name
        tool.write_text("#!/bin/sh\n" + body + "\n")
        tool.chmod(0o755)
    for probe, expected in (("finished", ["tick", "tick", "refresh-cache"]),
                            ("busy", ["tick"] * 10 + ["skipped"]),
                            ("error", ["tick", "skipped"])):
        log.write_text("")
        env = dict(PATH=f"{work}:/usr/bin:/bin", LOG=str(log), FAIL="", GUARD="0", PROBE=probe)
        subprocess.run(["dash", "-c", 'exec 7<"$LOG"; exec "$1" configure', "test", install],
                       env=env, check=True, timeout=5)
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            if log.read_text().endswith(("refresh-cache\n", "skipped\n")):
                break
            time.sleep(0.01)
        assert log.read_text().splitlines() == ["-t -q", "-s reload", *expected], log.read_text()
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
    test_reload(work)
    for build in ("a", "b"):
        subprocess.run([sys.executable, ROOT / "packaging/build.py", "--out", work / build,
                        "--apk", APK], check=True)
    ipk, = (work / "a").glob("*.ipk")
    apk, = (work / "a").glob("*.apk")
    for package in (ipk, apk):
        assert package.read_bytes() == (work / "b" / package.name).read_bytes()
    files = compare_packages(ipk, apk)
    for parent in (0o755, 0o775):
        lifecycle(work / str(parent), apk, files, parent)
    print("Reproducible IPK and APK, identical payloads, offline APK add and delete passed")
