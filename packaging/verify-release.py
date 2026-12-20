#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Check an offline release against independently supplied public keys and a clean rebuild."""
import argparse
import base64
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import manifest


def verify(args):
    manifest.check_published(args.published)
    manifest.check_published(args.epoch)
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        candidate = base / "candidate"
        subprocess.run([sys.executable, manifest.BUILD, "--apk", args.apk,
                        "--update-key", args.update_key, "--apk-public-key", args.apk_public_key,
                        "--out", candidate], check=True,
                       env={**os.environ, "SOURCE_DATE_EPOCH": args.epoch})
        ipk = next(candidate.glob("*.ipk"))
        apk = next(candidate.glob("*.apk"))
        script = "install-gl-fygc-helper.sh"
        names = {ipk.name, apk.name, "release", script, script + ".sha256"}
        if not args.before_usign:
            names.update({"release.sig", script + ".sig"})
        files = list(args.directory.iterdir())
        if {p.name for p in files} != names or any(p.is_symlink() or not p.is_file() for p in files):
            raise ValueError(f"expected exactly {len(names)} regular release files")
        # Verify and compare the same private copies, never execute the supplied installer.
        packages = base / "packages"
        packages.mkdir()
        for p in files:
            if p.stat().st_size > manifest.MAX_SIZE:
                raise ValueError("oversize release asset")
            shutil.copyfile(p, (packages if p.suffix in (".ipk", ".apk") else base) / p.name)
        for name in (() if args.before_usign else ("release", script)):
            # The signature does not authenticate comments. Only ship the default key ID line.
            sig = base / (name + ".sig")
            fingerprint = subprocess.check_output([args.usign, "-F", "-p", args.update_key]).strip()
            header = b"untrusted comment: signed by key " + fingerprint + b"\n"
            raw = sig.read_bytes()
            body = base64.b64decode(raw.removeprefix(header).rstrip(b"\n"), validate=True)
            if len(body) != 74 or raw != header + base64.b64encode(body) + b"\n":
                raise ValueError("unexpected signature format or comment")
            subprocess.run([args.usign, "-V", "-p", args.update_key, "-m", base / name,
                            "-x", base / (name + ".sig")], check=True)
        if ipk.read_bytes() != (packages / ipk.name).read_bytes():
            raise ValueError("IPK differs from reviewed source or public keys")
        paths, engine, verifier, key = manifest.installer_inputs(ipk)
        signed = packages / apk.name
        manifest.verify_apk(args.apk, signed, key)
        def dump(path):
            return subprocess.check_output([args.apk, "--no-network", "adbdump", "--format", "json", path])
        if dump(apk) != dump(signed):
            raise ValueError("APK contents differ from reviewed build")
        expected = manifest.manifest(packages, args.published, args.firmware_warning)
        if (base / "release").read_bytes() != expected:
            raise ValueError("manifest does not match the expected publication and packages")
        data = manifest.installer(expected, paths, engine, verifier, key)
        digest = hashlib.sha256(data).hexdigest()
        if (base / script).read_bytes() != data or (base / (script + ".sha256")).read_bytes() != (
                f"{digest}  {script}\n".encode("ascii")):
            raise ValueError("installer or checksum differs from reviewed build")
        if args.before_usign:
            print("Pre-signing checks passed. No detached signatures verified. Do not distribute.")
            for name in ("release", script):
                print(hashlib.sha256((base / name).read_bytes()).hexdigest(), name)
            return
        print(f"Verified {ipk.name} and {apk.name}. Installer SHA-256 {digest}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("directory", type=Path)
    for flag in ("apk", "usign", "update-key", "apk-public-key", "epoch", "published"):
        parser.add_argument("--" + flag, required=True)
    parser.add_argument("--before-usign", action="store_true",
                        help="check five inputs before detached signing, never for release acceptance")
    parser.add_argument("--firmware-warning", action="store_true")
    try:
        verify(parser.parse_args())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))
