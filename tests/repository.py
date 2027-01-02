#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run with dash or busybox sh in networkless bwrap as for tests/purge.py, adding --uid 0 --gid 0."""
import fcntl
import io
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile

assert os.readlink("/proc/1/exe").endswith("/bwrap")
assert os.getuid() == 0 and os.getgid() == 0
shell = sys.argv[1:]
assert shell in [["dash"], ["busybox", "sh"]]
work = Path(tempfile.mkdtemp(dir="tests/tmp")).resolve()
subprocess.run([sys.executable, "packaging/build.py", "--out", work], check=True)
with tarfile.open(next(work.glob("*.ipk"))) as outer:
    data = outer.extractfile("./data.tar.gz").read()
add = ["repo-add", "--confirm-repository"]
checks = 0


def invoke(args, expected=None, rc=0, fault=""):
    global checks
    p = subprocess.run([*shell, engine, *args], env=dict(env, FAULT=fault), capture_output=True)
    assert p.returncode == rc, (pm, args, p.returncode, p.stderr)
    if expected:
        assert p.stdout == (expected + "\n").encode(), (pm, args, p.stdout, p.stderr)
    assert b"PRIVATE" not in p.stderr + p.stdout
    checks += 1


for pm in ("opkg", "apk"):
    root = work / pm
    root.mkdir()
    subprocess.run(["tests/mkfixture.sh", root, pm, "ddns-on"], check=True)
    with tarfile.open(fileobj=io.BytesIO(data)) as package:
        package.extractall(root, filter="data")
    engine = root / "usr/bin/gl-fygc-helper"
    kit = root / "usr/share/gl-fygc-helper"
    source = engine.read_text()
    env = dict(FYGC_ROOT=str(root), FYGC_CORE_ONLY="1",
               PATH=f"{root}/usr/bin:{Path.cwd()}/tests/stubs:/usr/bin:/bin")
    invoke(["repo-add"], rc=2)
    invoke(add + ["anything"], rc=2)
    invoke(add, rc=4)
    invoke(["repo-status"], rc=4)
    # Redirect only this test copy to an isolated fake package manager and
    # the kit's synthetic filesystem. Exercise the actual shipped setup script.
    source = source.replace("repo-status/live|repo-add/live)", "repo-status/fixture|repo-add/fixture)")
    source = source.replace("unset GL_OPEN_REPO_ROOT", "export GL_OPEN_REPO_ROOT=$ROOT")
    source = source.replace("kit=/usr/share/gl-fygc-helper", "kit=$ROOT/usr/share/gl-fygc-helper")
    source = source.replace("set -- /etc/opkg.conf /etc/opkg/", 'set -- "$ROOT"/etc/opkg.conf "$ROOT"/etc/opkg/')
    source = source.replace("set -- /etc/apk/repositories /etc/apk/", 'set -- "$ROOT"/etc/apk/repositories "$ROOT"/etc/apk/')
    engine.write_text(source)
    manager = root / "usr/bin" / pm
    manager.write_text(r'''#!/bin/sh
set -eu
cd "$FYGC_ROOT"
echo "PRIVATE" >&2
case "$*" in
"list-installed gl-open-repo-keyring"|"list --installed gl-open-repo-keyring")
    [ "$FAULT" != query ] || exit 1
    if [ -s version ]; then
        case "$0" in
        */apk) echo "gl-open-repo-keyring-$(cat version)-r1 noarch {x} [installed]" ;;
        *) echo "gl-open-repo-keyring - $(cat version)" ;;
        esac
    fi ;;
"install ./gl-open-repo-keyring_1.1.0_all.ipk"|"add --allow-untrusted ./gl-open-repo-keyring-1.1.0.apk")
    echo install >>calls
    [ "$FAULT" != install ] || exit 1
    echo 1.1.0 > version
    [ "$FAULT" = missing ] || echo "$SOURCE" > "$TEST_FEED" ;;
update)
    echo refresh >>calls
    [ "$FAULT" != offline ] || exit 1
    echo index >tmp/gl_open_repo ;;
"policy gl-open-repo-keyring") if [ -s tmp/gl_open_repo ]; then echo "$SOURCE"; fi ;;
"add gl-open-repo-keyring"|"upgrade gl-open-repo-keyring") echo "$*" >>calls
    if [ "$FAULT" = newer ] && [ "$1" = upgrade ]; then echo 1.2.0 >version; fi ;;
*) echo unexpected >>calls; exit 1 ;;
esac
''')
    manager.chmod(0o755)
    if pm == "opkg":
        feed = root / "etc/opkg/customfeeds.conf"
        url = "src/gz gl_open_repo https://gl-repo.remotetohome.io/opkg/all"
        (root / "etc/opkg.conf").write_text("lists_dir ext /tmp\n")
        db = root / "usr/lib/opkg/status"
        entry = "Package: gl-fygc-helper\nStatus: install user installed\n"
    else:
        feed = root / "etc/apk/repositories.d/customfeeds.list"
        url = "https://gl-repo.remotetohome.io/apk/noarch/packages.adb"
        db = root / "lib/apk/db/installed"
        entry = "P:gl-fygc-helper\n"
    feed.parent.mkdir(parents=True, exist_ok=True)
    env.update(SOURCE=url, TEST_FEED=str(feed))
    calls = root / "calls"
    version = root / "version"
    ddns = root / "etc/config/gl_ddns"
    original = ddns.read_bytes()
    invoke(add, rc=4)
    with db.open("a") as f:
        f.write("\n" + entry)
    invoke(["repo-status"], "absent")
    invoke(add, "unavailable", fault="query")
    fd = os.open(root / "etc", os.O_RDONLY)
    fcntl.flock(fd, fcntl.LOCK_EX)
    invoke(add, rc=9)
    os.close(fd)
    for file in kit.iterdir():
        raw = file.read_bytes()
        file.write_bytes(raw + b"!")
        invoke(add, "invalid")
        file.write_bytes(raw)
    feed.write_text("# " + url + "\n")
    invoke(add, "disabled")
    feed.write_text(url + "\n")
    invoke(add, "configured")
    version.write_text("1.0.2")
    invoke(add, "older")
    feed.unlink()
    invoke(add, "disabled")
    version.unlink()
    assert not calls.exists()
    invoke(add, "failed", fault="install")
    invoke(add, "disabled", fault="missing")
    (root / "tmp/gl_open_repo").unlink(missing_ok=True)
    version.unlink()
    invoke(add, "refresh", fault="offline")
    feed.unlink()
    version.unlink()
    invoke(add, "added", fault="newer")
    assert version.read_text().strip() == "1.2.0"
    invoke(["repo-status"], "older")
    feed.unlink()
    version.unlink()
    invoke(["remove", "--yes", "--firmware-defaults"])
    invoke(add, "added")
    assert calls.read_text().splitlines()[-1] == "upgrade gl-open-repo-keyring"
    log = calls.read_bytes()
    invoke(add, "present")
    invoke(["repo-status"], "present")
    invoke(["verify"])
    assert calls.read_bytes() == log and ddns.read_bytes() == original
print(f"Community repository checks passed: {checks}")
