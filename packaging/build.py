#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Build unsigned local test packages. No router files or configuration enter the payload."""
import argparse
import base64
import gzip
import hashlib
import io
import os
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
NAME = "gl-fygc-helper"
DESCRIPTION = "Manage GoodCloud removal and restoration on GL.iNet routers"
EPOCH = int(os.environ.get("SOURCE_DATE_EPOCH", "1797033600"))
FILES = {
    "usr/bin/gl-fygc-helper": ("scripts/gl-fygc-helper", 0o755),
    "usr/bin/fygc-verify": ("scripts/fygc-verify", 0o755),
    "etc/init.d/gl-fygc-helper": ("init.d/gl-fygc-helper", 0o755),
    "etc/rc.d/S11gl-fygc-helper": ("rc.d/S11gl-fygc-helper", 0o777),
    "etc/nginx/gl-conf.d/fygc.conf": ("nginx/fygc.conf", 0o600),
    "usr/share/gl-ngx/fygc-shell.lua": ("nginx/fygc-shell.lua", 0o644),
    "usr/lib/oui-httpd/rpc/fygc": ("rpc/fygc", 0o644),
    "www/fygc.js": ("www/fygc.js", 0o644),
    "lib/upgrade/keep.d/gl-fygc-helper": ("upgrade/keep.d/gl-fygc-helper", 0o644),
    "lib/upgrade/keep.d/gl-fygc-ui": ("upgrade/keep.d/gl-fygc-ui", 0o644),
}
LINK = "etc/rc.d/S11gl-fygc-helper"


def payload(update_key=None, apk_sign_key=None, apk_public_key=None):
    data = {}
    for name, (source, mode) in FILES.items():
        path = ROOT / "src" / source
        if name == LINK:
            target = os.readlink(path)
            if target != "../init.d/gl-fygc-helper":
                raise ValueError("Unexpected startup link")
            data[name] = (target, mode)
        else:
            if path.is_symlink() or not path.is_file():
                raise ValueError(source)
            data[name] = (path.read_bytes(), mode)
    if update_key is not None:
        lines = update_key.read_bytes().splitlines()
        if len(lines) != 2 or not lines[0].startswith(b"untrusted comment: "):
            raise ValueError("Expected a usign public key")
        raw = base64.b64decode(lines[1], validate=True)
        if len(raw) != 42 or raw[:2] != b"Ed" or base64.b64encode(raw) != lines[1]:
            raise ValueError("Invalid usign public key")
        verifier = "usr/bin/fygc-verify"
        script, mode = data[verifier]
        if script.count(b"UPDATE_KEY=''") != 1:
            raise ValueError("Missing release key placeholder")
        data[verifier] = (script.replace(b"UPDATE_KEY=''", b"UPDATE_KEY='" + lines[1] + b"'"), mode)
    # The package manager's records can disappear on upgrade. Bind this engine
    # to the exact companion files it may subsequently uninstall.
    engine = "usr/bin/gl-fygc-helper"
    script, mode = data[engine]
    if update_key is not None:
        if script.count(b"UPDATE_DIGEST=''") != 1:
            raise ValueError("Missing update digest placeholder")
        pin = hashlib.sha256(data[verifier][0]).hexdigest()
        script = script.replace(b"UPDATE_DIGEST=''", f"UPDATE_DIGEST='{pin}'".encode())
        if apk_sign_key or apk_public_key:
            # Allow independent unsigned rebuilds without access to either secret.
            source = ["-pubin", "-in", apk_public_key] if apk_public_key else ["-in", apk_sign_key]
            public = subprocess.check_output(
                ["openssl", "pkey", *source, "-pubout"], stdin=subprocess.DEVNULL
            ).rstrip(b"\n")
            if not re.fullmatch(rb"-----BEGIN PUBLIC KEY-----\n[A-Za-z0-9+/=\n]+-----END PUBLIC KEY-----", public):
                raise ValueError("Invalid APK public key")
            if script.count(b"APK_KEY=''") != 1:
                raise ValueError("Missing APK key placeholder")
            script = script.replace(b"APK_KEY=''", b"APK_KEY='" + public + b"'")
    names = re.search(rb"^plugin_files='([^']+)'$", script, re.M)[1].decode().splitlines()
    if sorted(names) != sorted("/" + p for p in data if p not in (LINK, engine)):
        raise ValueError("Uninstall scope differs from the package")
    values = "".join(hashlib.sha256(data[n[1:]][0]).hexdigest() + "\n" for n in names)
    digest = values.rstrip("\n")
    if script.count(b"PACKAGE_DIGEST=''") != 1:
        raise ValueError("Missing package digest placeholder")
    data[engine] = (script.replace(b"PACKAGE_DIGEST=''", f"PACKAGE_DIGEST='{digest}'".encode()), mode)
    return data


def archive(entries):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w", format=tarfile.GNU_FORMAT) as tar:
        for name, (value, mode) in entries.items():
            info = tarfile.TarInfo("./" + name)
            info.mode = mode
            info.mtime = EPOCH
            if isinstance(value, str):
                info.type, info.linkname = tarfile.SYMTYPE, value
                tar.addfile(info)
            else:
                info.size = len(value)
                tar.addfile(info, io.BytesIO(value))
    return gzip.compress(buffer.getvalue(), mtime=0)


def build_ipk(out, version, files, hook):
    data = archive(files)
    control = (f"Package: {NAME}\nVersion: {version}-1\nArchitecture: all\n"
               f"Description: {DESCRIPTION}\nLicense: GPL-3.0-or-later\n"
               f"Installed-Size: {len(gzip.decompress(data))}\n")
    metadata = archive({"control": (control.encode(), 0o644),
                        "postinst": (hook, 0o755), "postrm": ((ROOT / "packaging/postremove").read_bytes(), 0o755)})
    package = archive({"debian-binary": (b"2.0\n", 0o644),
                       "data.tar.gz": (data, 0o644), "control.tar.gz": (metadata, 0o644)})
    (out / f"{NAME}_{version}-1_all.ipk").write_bytes(package)


def build_apk(out, version, files, hook, apk, sign_key=None):
    with tempfile.TemporaryDirectory() as tmp:
        stage = Path(tmp) / "payload"
        for name, (value, mode) in files.items():
            dest = stage / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(value, str):
                dest.symlink_to(value)
            else:
                dest.write_bytes(value)
                dest.chmod(mode)
        paths = [stage, *stage.rglob("*")]
        for path in paths:
            if path.is_dir():
                path.chmod(0o755)
            os.utime(path, (EPOCH, EPOCH), follow_symlinks=False)
        # apk-tools looks up host IDs in the supplied root. Map only staging owners.
        db = Path(tmp) / "root/etc"
        db.mkdir(parents=True)
        (db / "passwd").write_text(f"root:x:{os.getuid()}:{os.getgid()}:root:/root:/bin/sh\n")
        gids = sorted({path.lstat().st_gid for path in paths})
        (db / "group").write_text("".join(f"root:x:{gid}:\n" for gid in gids))
        args = [apk, "mkpkg", "--root", db.parent, "--no-xattrs", "--files", stage,
                "--output", out / f"{NAME}-{version}-r1.apk"]
        if sign_key:
            args.extend(["--sign-key", sign_key.resolve(strict=True)])
        for field in (f"name:{NAME}", f"version:{version}-r1", "arch:noarch",
                      f"description:{DESCRIPTION}", "license:GPL-3.0-or-later"):
            args.extend(["--info", field])
        reload_hook = Path(tmp) / "reload"
        reload_hook.write_bytes(hook)
        for action in ("post-install", "post-upgrade", "post-deinstall"):
            path = ROOT / "packaging/postremove" if action == "post-deinstall" else reload_hook
            args.extend(["--script", f"{action}:{path}"])
        subprocess.run(args, check=True, env={**os.environ, "SOURCE_DATE_EPOCH": str(EPOCH)})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", help="also build APK using this native apk-tools v3 executable")
    keys = parser.add_mutually_exclusive_group()
    keys.add_argument("--apk-sign-key", type=Path, help="native APK signing key path")
    keys.add_argument("--apk-public-key", type=Path, help="pin the public key for an unsigned candidate")
    parser.add_argument("--update-key", type=Path, help="pin this usign public key for release verification")
    parser.add_argument("--out", type=Path, default=ROOT / "build")
    args = parser.parse_args()
    if args.apk_public_key and not args.update_key:
        parser.error("--apk-public-key requires --update-key")
    args.out.mkdir(parents=True, exist_ok=not args.apk_public_key)
    files = payload(args.update_key, args.apk_sign_key, args.apk_public_key)
    version = re.search(rb'^VERSION="([0-9]+\.[0-9]+\.[0-9]+)"$', files["usr/bin/gl-fygc-helper"][0], re.M)
    if not version:
        raise ValueError("Missing engine version")
    release = version[1].decode()
    digest = hashlib.sha256(files["usr/bin/gl-fygc-helper"][0]).hexdigest().encode()
    hook = (ROOT / "packaging/reload").read_bytes().replace(b"@ENGINE_HASH@", digest)
    build_ipk(args.out, release, files, hook)
    if args.apk:
        build_apk(args.out, release, files, hook, args.apk, args.apk_sign_key)


if __name__ == "__main__":
    main()
