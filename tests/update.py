#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline release verification tests. Pass the path to a native usign executable."""
from hashlib import sha256
from pathlib import Path
from shutil import which
import subprocess
import sys
from tempfile import TemporaryDirectory


SOURCE = Path(__file__).resolve().parents[1] / "src/scripts/fygc-verify"
PAYLOADS = {"ipk": b"ipk\x00test", "apk": b"apk\x00test"}
VERSION = "1.10.0"


def manifest(version=VERSION, published="1700000000"):
    text = (f"gl-fygc-helper stable 1\nversion {version}\n"
            f"published {published}\n")
    for kind, data in PAYLOADS.items():
        text += f"{kind} {len(data)} {sha256(data).hexdigest()}\n"
    return text.encode("ascii")


def suite(root, usign):
    (root / "usign").symlink_to(usign)
    applets = root / "applets"
    applets.mkdir()
    for command in ("awk", "cmp", "sha256sum", "wc", "cp", "mktemp", "rm", "rmdir"):
        (applets / command).symlink_to(which("busybox"))
    curl = root / "curl"
    curl.write_text("""#!/bin/sh
set -eu
while [ "$1" != --output ]; do shift; done
case "$2" in release|release.sig) ;; *) exit 42 ;; esac
[ "$3" = "https://github.com/RemoteToHome-io/gl-fygc-helper/releases/latest/download/$2" ] || exit 43
cp "$FIXTURE/$2" "$2"
""")
    curl.chmod(0o700)
    for key in ("trusted", "reserve", "other"):
        subprocess.run([usign, "-G", "-s", root / key, "-p", root / (key + ".pub")],
                       check=True)
    public = (root / "trusted.pub").read_text().splitlines()[1]
    source = SOURCE.read_text()
    if source.count("UPDATE_KEY=''") != 1:
        raise RuntimeError("expected one empty update key in verifier")
    pinned = root / "verify"
    pinned.write_text(source.replace("UPDATE_KEY=''", f"UPDATE_KEY='{public}'"))
    dual = root / "dual"
    reserve = (root / "reserve.pub").read_text()
    dual.write_text(pinned.read_text().replace("RESERVE_USIGN=''", f"RESERVE_USIGN='{reserve}'"))
    padded = root / "padded"
    measure = 'bytes=$(wc -c <"$1") || return 1'
    assert dual.read_text().count(measure) == 1
    padded.write_text(dual.read_text().replace(measure, measure + '\n\tbytes=$(printf "%10d" "$bytes")'))
    valid = manifest()
    warning = b"warning firmware\n"
    count = 0

    def case(name, expected=None, *, release=valid, current="1.9.99", kind="ipk",
             mode="check", signer="trusted", tamper=None, link=None, payload=None,
             verifier=pinned):
        nonlocal count
        with TemporaryDirectory(dir=root) as tmp:
            work = Path(tmp)
            message = work / "release"
            message.write_bytes(release)
            if signer:
                subprocess.run([usign, "-S", "-s", root / signer, "-m", message],
                               check=True)
                # Prove even malformed test inputs carry a valid signature before tampering.
                subprocess.run([usign, "-V", "-q", "-p", root / (signer + ".pub"),
                                "-m", message], check=True)
            if tamper == "published":
                message.write_bytes(manifest(published="9999999999"))
            elif tamper == "warning":
                message.write_bytes(valid + warning)
            elif tamper:
                (work / tamper).write_bytes(valid.replace(b"1.10.0", b"1.10.1")
                                            if tamper == "release" else b"corrupt\n")
            if payload is not None:
                (work / f"payload.{kind}").write_bytes(payload)
            if link:
                (work / link).rename(work / "original")
                (work / link).symlink_to("original")
            for shell in (["dash"], ["busybox", "sh"]):
                path = f"{root}:/usr/bin:/bin"
                if shell[0] == "busybox":
                    path = f"{applets}:{path}"
                env = {"PATH": path, "LC_ALL": "C", "FIXTURE": str(work)}
                result = subprocess.run([*shell, verifier, current, kind, mode],
                                        cwd=work, env=env, capture_output=True, timeout=5)
                if expected is None:
                    passed = 0 < result.returncode < 126 and not result.stdout
                else:
                    passed = result.returncode == 0 and result.stdout == (expected + "\n").encode()
                print(*shell, name, result.returncode, repr(result.stdout), repr(result.stderr))
                if not passed:
                    raise AssertionError(f"{name}: expected {expected or 'rejection'}")
                count += 1

    case("newer", "available " + VERSION)
    case("reserve absent", signer="reserve")
    case("unknown with two pins", signer="other", verifier=dual)
    for signer in ("trusted", "reserve"):
        case(signer + " inspect", "available " + VERSION + " 1700000000 -",
             mode="inspect", signer=signer, verifier=dual)
        case(signer + " downgrade", current="2.0.0", signer=signer, verifier=dual)
        case(signer + " changed timestamp", tamper="published", signer=signer, verifier=dual)
        case(signer + " wrong project", release=valid.replace(b"gl-fygc-helper", b"other"),
             signer=signer, verifier=dual)
        for fmt, payload in PAYLOADS.items():
            case(signer + " package", "verified " + VERSION, kind=fmt, mode="package",
                 payload=payload, signer=signer, verifier=dual)
            case(signer + " cache", "verified " + VERSION, kind=fmt, mode="exact",
                 current=VERSION, payload=payload, signer=signer, verifier=dual)
            case(signer + " altered payload", kind=fmt, mode="package",
                 payload=payload + b"x", signer=signer, verifier=dual)
    for release, notice in ((valid, "-"), (valid + warning, "firmware")):
        case("latest " + notice, "available " + VERSION, mode="latest", release=release)
        for state, current in (("current", VERSION), ("available", "1.9.99")):
            case(f"inspect {state} {notice}", f"{state} {VERSION} 1700000000 {notice}",
                 mode="inspect", release=release, current=current)
    case("untrusted warning", mode="inspect", release=valid + warning, signer="other")
    case("added warning", mode="inspect", tamper="warning")
    case("downgrade warning", mode="inspect", release=valid + warning, current="2.0.0")
    case("wrong key", signer="other")
    case("empty pin", verifier=SOURCE)
    case("unsigned", signer=None)
    case("changed release", tamper="release")
    case("changed publication time", tamper="published")
    case("corrupt signature", tamper="release.sig")
    case("linked signature", link="release.sig")
    case("linked release", link="release")
    case("current", "current " + VERSION, current=VERSION)
    case("downgrade", current="1.10.1")
    for stamp in ("1000000000", "9999999999"):
        case("published " + stamp, "available " + VERSION, release=manifest(published=stamp))
    for stamp in ("", "999999999", "0123456789", "10000000000", "+123456789", "123456789x"):
        case(f"bad publication {stamp!r}", release=manifest(published=stamp))
    for kind, small in PAYLOADS.items():
        for size in (1048576, 1048577):
            data = bytes(size)
            row = f"{kind} {len(small)} {sha256(small).hexdigest()}".encode()
            assert valid.count(row) == 1
            large = valid.replace(row, f"{kind} {size} {sha256(data).hexdigest()}".encode())
            case(f"{kind} padded exact {size}", "verified " + VERSION if size == 1048576 else None,
                 release=large, mode="exact", current=VERSION, payload=data, verifier=padded, kind=kind)
    case("size limit", "available " + VERSION, release=valid.replace(b"ipk 8 ", b"ipk 1048576 "))
    case("patch ordering", "available 1.10.10", current="1.10.9", release=manifest("1.10.10"))
    case("upper bound", "available 999999.999999.999999", release=manifest("999999.999999.999999"))
    case("invalid kind", kind="zip")
    case("invalid mode", mode="install")
    for version in ("1.10.0-rc1", "01.10.0", "1.010.0", "1.10.00", "1.10",
                    "1.10.0.0", "1.10.1000000", "1.10.+1", "1.10.0\n"):
        case(f"release {version!r}", release=manifest(version))
        case(f"installed {version!r}", current=version, release=manifest("2.0.0"))

    header, version, published, ipk, apk = valid.splitlines(keepends=True)
    for name, data in {
        "legacy expiry": valid.replace(b"published ", b"expires "),
        "missing publication": valid.replace(published, b""),
        "duplicate publication": valid.replace(published, published * 2),
        "non-ASCII publication": valid.replace(published, "published 170000000０\n".encode()),
        "wrong project": valid.replace(header, b"another stable 1\n"),
        "wrong channel": valid.replace(b"stable", b"beta"),
        "wrong format": valid.replace(header, b"gl-fygc-helper stable 2\n"),
        "duplicate version": valid + version,
        "duplicate warning": valid + warning * 2,
        "arbitrary warning": valid + b"warning custom\n",
        "warning extra line": valid + warning + b"extra\n",
        "warning missing LF": valid + warning[:-1],
        "warning NUL": valid + b"warning firm\x00ware\n",
        "warning double space": valid + b"warning  firmware\n",
        "duplicate package": valid.replace(apk, ipk),
        "reordered": valid.replace(ipk + apk, apk + ipk),
        "missing final LF": valid[:-1],
        "extra LF": valid + b"\n",
        "trailing bytes": valid + b"x",
        "CRLF": valid.replace(b"\n", b"\r\n"),
        "embedded NUL": valid.replace(b"stable", b"sta\x00ble"),
        "double space": valid.replace(b"version ", b"version  "),
        "tab": valid.replace(b"ipk ", b"ipk\t"),
        "bad digest length": valid.replace(ipk, ipk[:-2] + b"\n"),
        "uppercase digest": valid.replace(apk, apk[:6] + apk[6:].upper()),
        "zero size": valid.replace(b"ipk 8 ", b"ipk 0 "),
        "oversize": valid.replace(b"ipk 8 ", b"ipk 1048577 "),
        "size with leading zero": valid.replace(b"ipk 8 ", b"ipk 08 "),
    }.items():
        case(name, release=data)

    for kind, data in PAYLOADS.items():
        case(f"{kind} check", "available " + VERSION, kind=kind)
        exact = dict(kind=kind, mode="exact", payload=data)
        case(f"{kind} offline repair", "verified " + VERSION, current=VERSION, **exact)
        case(f"{kind} offline newer", **exact)
        case(f"{kind} offline older", current="2.0.0", **exact)
        case(f"{kind} offline wrong key", current=VERSION, signer="other", **exact)
        case(f"{kind} offline tamper", current=VERSION, tamper="published", **exact)
        package = dict(kind=kind, mode="package", payload=data)
        case(f"{kind} verified", "verified " + VERSION, **package)
        case(f"{kind} with warning", "verified " + VERSION, release=valid + warning, **package)
        case(f"{kind} replay", current=VERSION, **package)
        case(f"{kind} downgrade", current="2.0.0", **package)
        case(f"{kind} wrong key", signer="other", **package)
        case(f"{kind} symlink", link=f"payload.{kind}", **package)
        case(f"{kind} absent", kind=kind, mode="package")
        case(f"{kind} wrong digest", kind=kind, mode="package", payload=b"!" + data[1:])
        wrong_size = valid.replace(f"{kind} {len(data)} ".encode(), f"{kind} {len(data)+1} ".encode())
        case(f"{kind} wrong signed size", release=wrong_size, **package)
    print(f"{count} verifier checks passed")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: python3 tests/update.py PATH_TO_USIGN")
    with TemporaryDirectory() as directory:
        suite(Path(directory), Path(sys.argv[1]).resolve(strict=True))
