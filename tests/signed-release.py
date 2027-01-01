#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise the actual packaged verifier with an ephemeral release key and both package formats."""
import fcntl
import hashlib
import io
import os
from pathlib import Path
import re
import runpy
from types import SimpleNamespace
from unittest.mock import patch
import subprocess
import sys
from key_fixture import reserve_args
from hook_fixture import redirect
import tarfile
import tempfile

root = Path(__file__).resolve().parents[1]
apk, usign = [Path(arg).resolve(strict=True) for arg in sys.argv[1:]]
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    out = work / "release-dir"
    public, secret = work / "public", work / "secret"
    subprocess.run([usign, "-G", "-s", secret, "-p", public], check=True)
    subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", work / "ec.pem"], check=True,
                   stderr=subprocess.DEVNULL)
    reserves = reserve_args(work, usign)
    build = [sys.executable, root / "packaging/manifest.py", "--apk", apk,
             "--apk-sign-key", work / "ec.pem", "--installer", *reserves,
             "--out", out, "--published", "1000000000"]
    for bad in ([], ["--update-key", secret]):
        result = subprocess.run(build + bad, capture_output=True)
        assert result.returncode and not out.exists()
        assert secret.read_bytes().splitlines()[1] not in result.stderr + result.stdout
    subprocess.run(build + ["--update-key", public], check=True)
    apk_public = work / "apk.pub"
    subprocess.run(["openssl", "pkey", "-in", work / "ec.pem", "-pubout", "-out", apk_public], check=True)
    audit = [sys.executable, "-B", root / "packaging/verify-release.py", out, "--apk", apk, *reserves,
             "--usign", usign, "--update-key", public, "--apk-public-key", apk_public,
             "--epoch", os.environ.get("SOURCE_DATE_EPOCH", "1797033600"), "--published", "1000000000"]
    other = work / "other"
    other.mkdir()
    unrelated = reserve_args(other, usign)
    precheck = audit + ["--before-usign"]
    # Match the unified signer's option order, including trailing reserve pins.
    explicit = work / "explicit"
    subprocess.run([sys.executable, "-B", root / "packaging/manifest.py", "--apk", apk,
                    "--update-key", public, "--installer", "--apk-sign-key", work / "ec.pem",
                    "--published", "1000000000", "--out", explicit,
                    "--apk-public-key", apk_public, *reserves], check=True)
    subprocess.run([explicit if arg == out else arg for arg in precheck] + ["--production"], check=True)
    for asset in ("release", "install-gl-fygc-helper.sh"):
        subprocess.run([usign, "-S", "-s", secret, "-m", explicit / asset], check=True)
    subprocess.run([explicit if arg == out else arg for arg in audit] + ["--production"], check=True)
    single_out = work / "working-only"
    single_build = [single_out if a == out else a for a in build if a not in reserves] + ["--update-key", public]
    single_audit = [single_out if a == out else a for a in audit if a not in reserves]
    for partial in (reserves[:2], reserves[2:]):
        assert subprocess.run(single_build + partial, capture_output=True).returncode
        assert not single_out.exists()
    subprocess.run(single_build, check=True)
    for asset in ("release", "install-gl-fygc-helper.sh"):
        subprocess.run([usign, "-S", "-s", secret, "-m", single_out / asset], check=True)
    for check in (single_audit, single_audit + ["--before-usign"]):
        denied = subprocess.run(check + ["--production"], capture_output=True)
        assert denied.returncode and b"requires both reserve" in denied.stderr
    result = subprocess.run(single_audit, check=True, capture_output=True)
    assert result.stdout.splitlines()[-1] == b"WORKING-ONLY compatibility check. No reserve keys. Do not distribute."
    for asset in ("release.sig", "install-gl-fygc-helper.sh.sig"):
        (single_out / asset).unlink()
    result = subprocess.run(single_audit + ["--before-usign"], check=True, capture_output=True)
    assert result.stdout.splitlines()[-1] == b"WORKING-ONLY compatibility check. No reserve keys. Do not distribute."
    for asset in ("release", "install-gl-fygc-helper.sh"):
        subprocess.run([usign, "-S", "-s", secret, "-m", single_out / asset], check=True)
    for extra in (reserves[:2], reserves[2:], reserves):
        assert subprocess.run(single_audit + extra, capture_output=True).returncode
    assert subprocess.run([a for a in precheck if a not in reserves], capture_output=True).returncode
    for pin in reserves[1::2]:
        assert pin.read_bytes() not in (single_out / "install-gl-fygc-helper.sh").read_bytes()
    sys.path.insert(0, str(root / "packaging"))
    verifier = runpy.run_path(str(root / "packaging/verify-release.py"))
    sys.path.pop(0)
    for pin, wrong in zip(reserves[1::2], unrelated[1::2]):
        tampered = [wrong if arg == pin else arg for arg in precheck]
        assert subprocess.run(tampered, capture_output=True).returncode
        # A rebuild that silently uses the original pins still produces an identical
        # IPK. The independent check must catch each wrong input even in that case.
        inputs = SimpleNamespace(production=True, directory=out, apk=apk, usign=usign, update_key=public,
                                 apk_public_key=apk_public, before_usign=True, firmware_warning=False,
                                 epoch=audit[-3], published=audit[-1],
                                 reserve_update_key=wrong if pin == reserves[1] else reserves[1],
                                 reserve_apk_public_key=wrong if pin == reserves[3] else reserves[3])
        with patch.object(verifier["manifest"], "reserve_args", return_value=reserves):
            try:
                verifier["verify"](inputs)
            except ValueError as exc:
                assert "Embedded reserve keys differ" in str(exc), exc
            else:
                raise AssertionError("Rebuild masked an incorrect reserve pin")
    for public_file in reserves[1::2]:
        assert public_file.read_bytes() in (out / "install-gl-fygc-helper.sh").read_bytes()
    result = subprocess.run(precheck, check=True, capture_output=True)
    assert b"Do not distribute" in result.stdout and b"Dual-key" in result.stdout
    subprocess.run(precheck + ["--production"], check=True)
    # A reserve signature is valid on-device but must not pass the working release gate.
    native = next(out.glob("*.apk"))
    original_apk = native.read_bytes()
    builder = runpy.run_path(str(root / "packaging/build.py"))
    files = builder["payload"](public, None, apk_public, reserves[1], reserves[3])
    digest = hashlib.sha256(files["usr/bin/gl-fygc-helper"][0]).hexdigest().encode()
    hook = redirect((root / "packaging/reload").read_bytes(), b"@ENGINE_HASH@", digest)
    native.unlink()
    builder["build_apk"](out, (out / "release").read_text().splitlines()[1].split()[1],
                         files, hook, apk, work / "reserve.pem")
    verifier["manifest"].verify_apk(apk, native, reserves[3].read_bytes().rstrip())
    refused = subprocess.run(precheck + ["--production"], capture_output=True)
    assert refused.returncode and b"APK verification failed with the working public key" in refused.stderr, refused
    native.write_bytes(original_apk)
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
    result = subprocess.run(audit + ["--production"], check=True, capture_output=True)
    assert b"Dual-key" in result.stdout
    for asset in (out / "release", installer):
        sig_path = asset.with_name(asset.name + ".sig")
        working = sig_path.read_bytes()
        sig_path.unlink()
        subprocess.run([usign, "-S", "-s", work / "reserve.sec", "-m", asset], check=True)
        subprocess.run([usign, "-V", "-p", reserves[1], "-m", asset], check=True)
        refused = subprocess.run(audit + ["--production"], capture_output=True)
        assert refused.returncode and b"unexpected signature" in refused.stderr
        # Keep a valid reserve signature and change only its unauthenticated comment.
        sig_path.write_bytes(working.splitlines(keepends=True)[0] + sig_path.read_bytes().splitlines(keepends=True)[1])
        subprocess.run([usign, "-V", "-p", reserves[1], "-m", asset], check=True)
        refused = subprocess.run(audit + ["--production"], capture_output=True)
        assert refused.returncode and b"non-zero exit status" in refused.stderr and b"'-V'" in refused.stderr, refused
        sig_path.write_bytes(working)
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
    assert reserves[1].read_bytes() in verifier
    assert reserves[3].read_bytes() in engine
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
    check = redirect(engine.decode(), "verifier=/usr/bin/fygc-verify", f"verifier={script}")
    check = redirect(check, "export PATH=/usr/sbin:", f"export PATH={work}:", 4)
    check = redirect(check, "exec 9</etc", f"exec 9<{lock}")
    check = redirect(check, "/sysupgrade.tgz", str(work / "sysupgrade.tgz"), 7)
    check = redirect(check, "/tmp/sysupgrade.tar", str(work / "sysupgrade.tar"), 7)
    for path, name in (("/usr/lib/opkg/info", "opkg"), ("/lib/apk/packages", "apk")):
        check = redirect(check, path, str(work / name), 19 if name == "opkg" else 15)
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
        for marker in (work / "sysupgrade.tgz", work / "sysupgrade.tar"):
            marker.touch()
            run("ok", 3, 0)
            marker.unlink()
        directory.rmdir()
    directory.mkdir()
    script.write_bytes(verifier + b"\n")
    run("ok", 3, 0)
    print("CLI manager selection, fixed requests, download failure, oversized data, cleanup and guards passed")
