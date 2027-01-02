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
DESCRIPTION = ("Remove or restore GoodCloud. Install or upgrade may contact GitHub once "
               "for recovery files even in Manual mode, revealing version and public IP.")
EPOCH = int(os.environ.get("SOURCE_DATE_EPOCH", "1797033600"))
KIT_DIR = f"usr/share/{NAME}"
KIT = {
    "KEYRING": "7d01a00618ba1e8332272abc3b4f6bacf58103bc13ee759a5f65237bc26ecbf8",
    "gl-open-repo-setup.sh": "39bc8263500ecc494dce4eef1bb5848beced226fb17669d9725b56ab922e1780",
    "gl-open-repo-keyring_1.1.0_all.ipk": "11850b4549f1ea86aaf2acd0ec84297536c72711c4f17cb5d3ac80ebd2c2cb80",
    "gl-open-repo-keyring-1.1.0.apk": "11a233d1fec0320c0e5fc52dd27243ad4bc61965ac347f4f862b23262ce4dcdd",
}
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
    **{f"{KIT_DIR}/{file}": (f"repo/{file}", 0o644) for file in KIT},
}
LINK = "etc/rc.d/S11gl-fygc-helper"


def usign_public(path):
    data = path.read_bytes()
    # The reserve file is embedded verbatim inside a single-quoted shell assignment.
    if not re.fullmatch(rb"untrusted comment: [A-Za-z0-9 ._:/+-]{1,128}\n[A-Za-z0-9+/]{56}\n", data):
        raise ValueError("Expected a two-line usign public key")
    raw = base64.b64decode(data.splitlines()[1], validate=True)
    if raw[:2] != b"Ed" or not any(raw[10:]):
        raise ValueError("Invalid usign public key")
    return data, raw


def apk_public(path, private=False):
    source = [] if private else ["-pubin"]
    subprocess.check_output(["openssl", "pkey", *source, "-in", path, "-pubcheck", "-noout"],
                            stdin=subprocess.DEVNULL)
    pem = subprocess.check_output(["openssl", "pkey", *source, "-in", path, "-pubout"],
                                  stdin=subprocess.DEVNULL)
    if not private and path.read_bytes() != pem:
        raise ValueError("Expected exactly one canonical APK public key")
    if not re.fullmatch(rb"-----BEGIN PUBLIC KEY-----\nMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQg[A-Za-z0-9+/=\n]+-----END PUBLIC KEY-----\n", pem):
        raise ValueError("Expected a P-256 APK public key")
    return pem


def embed_pin(script, name, data):
    marker = name + b"=''"
    if script.count(marker) != 1 or b"'" in data:
        raise ValueError("Invalid key or placeholder: " + name.decode())
    return script.replace(marker, name + b"='" + data + b"'")


def payload(update_key=None, apk_sign_key=None, apk_public_key=None,
            reserve_update_key=None, reserve_apk_public_key=None):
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
    for file, expected in KIT.items():
        if hashlib.sha256(data[f"{KIT_DIR}/{file}"][0]).hexdigest() != expected:
            raise ValueError("Setup kit checksum mismatch: " + file)
    if update_key is not None:
        working, raw = usign_public(update_key)
        reserve = b""
        if reserve_update_key is not None:
            reserve, other = usign_public(reserve_update_key)
            if raw[2:10] == other[2:10] or raw[10:] == other[10:]:
                raise ValueError("Duplicate usign identity")
        verifier = "usr/bin/fygc-verify"
        script, mode = data[verifier]
        script = embed_pin(script, b"UPDATE_KEY", working.splitlines()[1])
        data[verifier] = (embed_pin(script, b"RESERVE_USIGN", reserve), mode)
    # The package manager's records can disappear on upgrade. Bind this engine
    # to the exact companion files it may subsequently uninstall.
    engine = "usr/bin/gl-fygc-helper"
    script, mode = data[engine]
    if update_key is not None:
        if script.count(b"UPDATE_DIGEST=''") != 1:
            raise ValueError("Missing update digest placeholder")
        pin = hashlib.sha256(data[verifier][0]).hexdigest()
        script = script.replace(b"UPDATE_DIGEST=''", f"UPDATE_DIGEST='{pin}'".encode())
        public = apk_public(apk_public_key or apk_sign_key, private=apk_sign_key is not None)
        reserve_public = apk_public(reserve_apk_public_key) if reserve_apk_public_key else b""
        if public == reserve_public:
            raise ValueError("Duplicate APK key")
        script = embed_pin(script, b"APK_KEY", public.rstrip(b"\n"))
        script = embed_pin(script, b"RESERVE_APK", reserve_public)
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
            if value is None:
                info.type = tarfile.DIRTYPE
                info.uname = info.gname = "root"
                tar.addfile(info)
            elif isinstance(value, str):
                info.type, info.linkname = tarfile.SYMTYPE, value
                tar.addfile(info)
            else:
                info.size = len(value)
                tar.addfile(info, io.BytesIO(value))
    return gzip.compress(buffer.getvalue(), mtime=0)


def build_ipk(out, version, files, hook):
    # opkg needs the private kit directory before its files on a fresh router.
    data = archive({KIT_DIR: (None, 0o755), **files})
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
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--apk", help="also build APK using this native apk-tools v3 executable")
    keys = parser.add_mutually_exclusive_group()
    keys.add_argument("--apk-sign-key", type=Path, help="native APK signing key path")
    keys.add_argument("--apk-public-key", type=Path, help="pin the public key for an unsigned candidate")
    parser.add_argument("--update-key", type=Path, help="pin this usign public key for release verification")
    parser.add_argument("--reserve-update-key", type=Path)
    parser.add_argument("--reserve-apk-public-key", type=Path)
    parser.add_argument("--out", type=Path, default=ROOT / "build")
    args = parser.parse_args()
    pins = (args.update_key, args.apk_public_key or args.apk_sign_key,
            args.reserve_update_key, args.reserve_apk_public_key)
    if any(pins) and not all(pins[:2]):
        parser.error("Keyed builds require both working usign and APK keys")
    if any(pins[2:]) and not all(pins[2:]):
        parser.error("Supply both reserve keys or neither")
    files = payload(args.update_key, args.apk_sign_key, args.apk_public_key,
                    args.reserve_update_key, args.reserve_apk_public_key)
    args.out.mkdir(parents=True, exist_ok=not args.apk_public_key)
    write_packages(args.out, files, args.apk, args.apk_sign_key)


def write_packages(out, files, apk, sign_key):
    version = re.search(rb'^VERSION="([0-9]+\.[0-9]+\.[0-9]+)"$', files["usr/bin/gl-fygc-helper"][0], re.M)
    if not version:
        raise ValueError("Missing engine version")
    release = version[1].decode()
    digest = hashlib.sha256(files["usr/bin/gl-fygc-helper"][0]).hexdigest().encode()
    hook = (ROOT / "packaging/reload").read_bytes().replace(b"@ENGINE_HASH@", digest)
    build_ipk(out, release, files, hook)
    if apk:
        build_apk(out, release, files, hook, apk, sign_key)


if __name__ == "__main__":
    main()
