#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Build a fresh IPK and APK with an unsigned stable release manifest for external signing."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import tempfile
import tarfile
import time

BUILD = Path(__file__).resolve().with_name("build.py")
COMPONENT = r"(?:0|[1-9][0-9]{0,5})"
VERSION = rf"{COMPONENT}\.{COMPONENT}\.{COMPONENT}"
MAX_SIZE = 1048576


def check_published(published):
    if not re.fullmatch(r"[1-9][0-9]{9}", published):
        raise ValueError("expected a ten-digit publication timestamp without leading zeros")


def manifest(stage, published, firmware_warning=False):
    packages = list(stage.iterdir())
    if len(packages) != 2 or any(p.is_symlink() or not p.is_file() for p in packages):
        raise ValueError("expected exactly two regular package files")
    apk, ipk = sorted(packages, key=lambda p: p.suffix)
    match = re.fullmatch(rf"gl-fygc-helper_({VERSION})-1_all\.ipk", ipk.name)
    if not match or apk.name != f"gl-fygc-helper-{match[1]}-r1.apk":
        raise ValueError("expected matching stable IPK and APK filenames")
    lines = ["gl-fygc-helper stable 1", f"version {match[1]}", f"published {published}"]
    for package in (ipk, apk):
        with package.open("rb") as stream:
            data = stream.read(MAX_SIZE + 1)
        if not 1 <= len(data) <= MAX_SIZE:
            raise ValueError(f"invalid package size for {package.name}")
        lines.append(f"{package.suffix[1:]} {len(data)} {hashlib.sha256(data).hexdigest()}")
    if firmware_warning:
        lines.append("warning firmware")
    check_published(published)
    return ("\n".join(lines) + "\n").encode("ascii")


def installer_inputs(ipk):
    # Take the exact verifier, keys and paths from the completed package.
    with tarfile.open(ipk) as outer:
        with tarfile.open(fileobj=outer.extractfile("./data.tar.gz")) as archive:
            # First-install collision checks cover payload files and symlinks.
            files = [m.name.removeprefix(".") for m in archive if not m.isdir()]
            if not all(re.fullmatch(r"/[a-zA-Z0-9_./-]+", name) for name in files):
                raise ValueError("Unexpected install path")
            engine = archive.extractfile("./usr/bin/gl-fygc-helper").read()
            verifier = archive.extractfile("./usr/bin/fygc-verify").read()
    key = re.search(rb"^APK_KEY='([^']+)'$", engine, re.M)
    if not key:
        raise ValueError("Missing APK verification key")
    return files, engine, verifier, key[1]


def verify_apk(apk, package, key):
    with tempfile.TemporaryDirectory(dir=package.parent) as keys:
        (Path(keys) / "fygc.pub").write_bytes(key + b"\n")
        result = subprocess.run([apk, "--no-network", "--keys-dir", Path(keys).absolute(),
                                 "verify", package.absolute()], check=True, capture_output=True)
        if result.stdout != os.fsencode(package.absolute()) + b": OK\n" or result.stderr:
            raise ValueError("APK verification did not report a clean signature")


def reserve_options(parser):
    parser.add_argument("--reserve-update-key", type=Path)
    parser.add_argument("--reserve-apk-public-key", type=Path)


def reserve_args(args):
    if (args.reserve_update_key is None) != (args.reserve_apk_public_key is None):
        raise ValueError("Supply both reserve keys or neither")
    if args.reserve_update_key is None:
        return []
    return ["--reserve-update-key", args.reserve_update_key,
            "--reserve-apk-public-key", args.reserve_apk_public_key]


def embedded(script, name):
    values = re.findall(rb"^" + name + rb"='([^']*)'$", script, re.M)
    if len(values) != 1:
        raise ValueError("Missing or ambiguous " + name.decode())
    return values[0]


def installer(content, files, engine, verifier, key):
    template = BUILD.with_name("install.sh.in").read_bytes()
    reserve = embedded(engine, b"RESERVE_APK")
    if bool(reserve) != bool(embedded(verifier, b"RESERVE_USIGN")):
        raise ValueError("Incomplete reserve pair")
    reserve_file = (b"cat >keys/reserve.pub <<'PUBLIC_KEY'\n" + reserve + b"PUBLIC_KEY"
                    if reserve else b":")
    return (template.replace(b"@VERSION@", content.splitlines()[1].split()[1])
            .replace(b"@FILES@", b" ".join(name.encode() for name in files))
            .replace(b"@APK_KEY@", key)
            .replace(b"@RESERVE_APK@", reserve_file)
            .replace(b"@ENGINE_HASH@", hashlib.sha256(engine).hexdigest().encode())
            .replace(b"@VERIFIER@", verifier))


def main():
    from build import payload, write_packages

    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--apk", required=True, help="native apk-tools v3 executable")
    parser.add_argument("--apk-sign-key", required=True, help="native APK signing key path for mkpkg")
    parser.add_argument("--apk-public-key", type=Path, help="working APK public key to embed instead of deriving it")
    parser.add_argument("--out", required=True, type=Path, help="new output directory")
    parser.add_argument("--published", default=str(int(time.time())), metavar="EPOCH",
                        help="signed Unix publication time in seconds, newer than the previous publication (default: now)")
    parser.add_argument("--update-key", required=True, type=Path, metavar="PUBLIC_KEY_PATH")
    parser.add_argument("--firmware-warning", action="store_true",
                        help="advise users to check the README before upgrading GL firmware")
    parser.add_argument("--installer", action="store_true", help="include the first-install script and SHA-256 file")
    reserve_options(parser)
    args = parser.parse_args()
    if not args.apk_sign_key:
        parser.error("expected a nonempty --apk-sign-key")
    if os.path.lexists(args.out):
        parser.error("output already exists")
    try:
        check_published(args.published)
        args.out.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=args.out.parent) as tmp:
            stage = Path(tmp)
            reserve_args(args)  # Reject an incomplete reserve pair before building.
            signing_key = Path(args.apk_sign_key)
            # With an explicit public pin only apk mkpkg needs the signing path.
            if args.apk_public_key is not None:
                pins = (args.update_key, args.apk_public_key, args.reserve_update_key, args.reserve_apk_public_key)
                if any(pin.samefile(signing_key) for pin in pins if pin is not None):
                    raise ValueError("A public key path points to the APK signing key")
            files = payload(args.update_key,
                            apk_sign_key=signing_key if args.apk_public_key is None else None,
                            apk_public_key=args.apk_public_key,
                            reserve_update_key=args.reserve_update_key,
                            reserve_apk_public_key=args.reserve_apk_public_key)
            write_packages(stage, files, args.apk, signing_key)
            packages = list(stage.iterdir())
            release = stage / "release"
            content = manifest(stage, args.published, args.firmware_warning)
            files, engine, verifier, key = installer_inputs(next(stage.glob("*.ipk")))
            verify_apk(args.apk, next(stage.glob("*.apk")), key)
            if args.installer:
                script = stage / "install-gl-fygc-helper.sh"
                data = installer(content, files, engine, verifier, key)
                script.write_bytes(data)
                script.chmod(0o755)
                checksum = stage / (script.name + ".sha256")
                checksum.write_text(f"{hashlib.sha256(data).hexdigest()}  {script.name}\n", encoding="ascii")
                packages.extend([script, checksum])
            with release.open("xb") as stream:
                stream.write(content)
            # Reserve the destination exclusively, then link the complete manifest last.
            args.out.mkdir(mode=0o700)
            for path in [*packages, release]:
                os.link(path, args.out / path.name)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
