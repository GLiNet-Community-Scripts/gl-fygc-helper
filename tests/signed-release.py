#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise the actual packaged verifier with an ephemeral release key and both package formats."""
import fcntl
import hashlib
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile

root = Path(__file__).resolve().parents[1]
apk, usign = [Path(arg).resolve(strict=True) for arg in sys.argv[1:]]
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    out = work / "release-dir"
    public, secret = work / "public", work / "secret"
    subprocess.run([usign, "-G", "-s", secret, "-p", public], check=True)
    subprocess.run(["openssl", "genrsa", "-out", work / "rsa", "2048"], check=True,
                   stderr=subprocess.DEVNULL)
    build = [sys.executable, root / "packaging/manifest.py", "--apk", apk,
             "--apk-sign-key", work / "rsa", "--installer",
             "--out", out, "--published", "1000000000"]
    for bad in ([], ["--update-key", secret]):
        result = subprocess.run(build + bad, capture_output=True)
        assert result.returncode and not out.exists()
        assert secret.read_bytes().splitlines()[1] not in result.stderr + result.stdout
    subprocess.run(build + ["--update-key", public], check=True)
    apk_public = work / "apk.pub"
    subprocess.run(["openssl", "pkey", "-in", work / "rsa", "-pubout", "-out", apk_public], check=True)
    audit = [sys.executable, "-B", root / "packaging/verify-release.py", out, "--apk", apk,
             "--usign", usign, "--update-key", public, "--apk-public-key", apk_public,
             "--epoch", os.environ.get("SOURCE_DATE_EPOCH", "1797033600"), "--published", "1000000000"]
    precheck = audit + ["--before-usign"]
    result = subprocess.run(precheck, check=True, capture_output=True)
    assert b"Do not distribute" in result.stdout
    assert subprocess.run(audit, capture_output=True).returncode
    for asset in out.iterdir():
        saved = asset.read_bytes()
        asset.write_bytes(saved + b"changed")
        result = subprocess.run(precheck, capture_output=True)
        asset.write_bytes(saved)
        assert result.returncode != 0, asset
    subprocess.run([usign, "-S", "-s", secret, "-m", out / "release"], check=True)
    installer = out / "install-gl-fygc-helper.sh"
    checksum = installer.with_suffix(".sh.sha256")
    verify = [usign, "-V", "-p", public, "-m", installer]
    subprocess.run([usign, "-S", "-s", secret, "-m", installer], check=True)
    original = installer.read_bytes()
    for data, valid in ((original, True), (b"!" + original[1:], False)):
        installer.write_bytes(data)
        for command in (verify, ["sha256sum", "-c", checksum]):
            result = subprocess.run(command, cwd=out, capture_output=True)
            print(command[0], result.returncode, result.stdout, result.stderr)
            assert (result.returncode == 0) == valid, result
    installer.write_bytes(original)
    signature = out / "release.sig"
    saved = signature.read_bytes()
    signature.write_bytes(b"untrusted comment: unexpected\n" + saved.split(b"\n", 1)[1])
    subprocess.run([usign, "-V", "-p", public, "-m", out / "release"], check=True)
    assert subprocess.run(audit, capture_output=True).returncode
    signature.write_bytes(saved)
    assert subprocess.run(precheck, capture_output=True).returncode
    subprocess.run(audit, check=True)
    for asset in out.iterdir():
        original_bytes = asset.read_bytes()
        asset.write_bytes(original_bytes + b"changed")
        result = subprocess.run(audit, capture_output=True)
        asset.write_bytes(original_bytes)
        assert result.returncode != 0, asset
    assert subprocess.run(audit[:-1] + ["1000000001"], capture_output=True).returncode
    assert subprocess.run(audit + ["--firmware-warning"], capture_output=True).returncode
    (work / "usign").symlink_to(usign)
    with tarfile.open(next(out.glob("*.ipk"))) as archive:
        data = archive.extractfile("./data.tar.gz").read()
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        engine = archive.extractfile("./usr/bin/gl-fygc-helper").read()
        verifier = archive.extractfile("./usr/bin/fygc-verify").read()
    assert public.read_bytes().splitlines()[1] in verifier
    assert hashlib.sha256(verifier).hexdigest().encode() in engine
    version = re.search(rb'^VERSION="([^"]+)"$', engine, re.M)[1].decode()
    script = work / "verifier"
    script.write_bytes(verifier)
    for fmt in ("ipk", "apk"):
        package = next(out.glob("*." + fmt))
        staged = out / ("payload." + fmt)
        staged.write_bytes(package.read_bytes())
        for current, mode, expected in [("0.0.0", "check", "available"),
                                        (version, "check", "current"),
                                        ("0.0.0", "package", "verified"),
                                        (version, "package", None),
                                        ("0.0.0", "package", None)]:
            if not expected and current == "0.0.0":
                staged.write_bytes(b"!" + staged.read_bytes()[1:])
            result = subprocess.run(["busybox", "sh", script, current, fmt, mode], cwd=out,
                                    env={"PATH": str(work) + ":" + os.defpath},
                                    text=True, capture_output=True)
            if expected:
                assert result.returncode == 0 and result.stdout == f"{expected} {version}\n"
            else:
                assert result.returncode == 4 and not result.stdout
        print(fmt, version, "signed release, version check, replay and tampering checks passed")

    # Redirect fixed device paths in a private engine copy. The verifier itself is unmodified.
    script.chmod(0o755)
    cli = work / "engine"
    lock = work / "etc"
    lock.mkdir()
    check = engine.decode().replace("verifier=/usr/bin/fygc-verify", f"verifier={script}")
    check = check.replace("export PATH=/usr/sbin:", f"export PATH={work}:")
    check = check.replace("exec 9</etc", f"exec 9<{lock}")
    check = check.replace("/sysupgrade.tgz", str(work / "sysupgrade.tgz"))
    for path, name in (("/usr/lib/opkg/info", "opkg"), ("/lib/apk/packages", "apk")):
        check = check.replace(path, str(work / name))
    cli.write_text(check)
    curl = work / "curl"
    curl.write_text("""#!/bin/sh
set -eu
[ "$1" = -q ]
while [ "$1" != --output ]; do shift; done
[ "$#" = 3 ]
[ "$3" = "https://github.com/RemoteToHome-io/gl-fygc-helper/releases/latest/download/$2" ]
[ "$(stat -c %a .)" = 700 ]
printf '%s %s\\n' "$PWD" "$2" >>"$FIXTURE/log"
case "$RESPONSE" in
fail) exit 22 ;;
oversize) head -c 2048 /dev/zero >"$2" ;;
*) cat "$FIXTURE/release-dir/$2" >"$2" ;;
esac
""")
    curl.chmod(0o755)
    log = work / "log"

    def run(response, status, calls):
        log.write_text("")
        result = subprocess.run(["busybox", "sh", cli, "check-update"], capture_output=True,
                                env={"FIXTURE": str(work), "RESPONSE": response, "PATH": os.defpath},
                                text=True, timeout=10)
        assert result.returncode == status, result.stderr
        assert result.stdout == ("" if status else "current " + version + "\n")
        rows = [line.split() for line in log.read_text().splitlines()]
        assert [r[1] for r in rows] == ["release", "release.sig"][:calls]
        assert all(not Path(r[0]).exists() for r in rows)

    run("ok", 3, 0)
    unkeyed = subprocess.run(["dash", root / "src/scripts/gl-fygc-helper", "check-update"],
                             capture_output=True, text=True)
    assert unkeyed.returncode == 3 and "update key not configured" in unkeyed.stderr
    for manager in ("opkg", "apk"):
        directory = work / manager
        directory.mkdir()
        fd = os.open(lock, os.O_RDONLY)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            run("ok", 3, 0)
        finally:
            os.close(fd)
        run("ok", 0, 2)
        run("fail", 3, 1)
        run("oversize", 3, 1)
        marker = work / "sysupgrade.tgz"
        marker.touch()
        run("ok", 3, 0)
        marker.unlink()
        directory.rmdir()
    directory.mkdir()
    script.write_bytes(verifier + b"\n")
    run("ok", 3, 0)
    print("CLI manager selection, fixed requests, download failure, oversized data, cleanup and guards passed")
