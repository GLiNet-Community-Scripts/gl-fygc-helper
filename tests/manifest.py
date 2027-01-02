#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline release manifest checks. Pass a native apk-tools v3 executable."""
import base64
import hashlib
import io
from pathlib import Path
import re
import runpy
import subprocess
import sys
from key_fixture import reserve_args
import tarfile
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "packaging/manifest.py"
APK = sys.argv.pop(1)


class ManifestTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        self.ec = self.work / "ec.pem"
        subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", self.ec], check=True,
                       stderr=subprocess.DEVNULL)
        self.reserves = reserve_args(self.work)
        self.out = self.work / "release files"
        self.published = "1000000000"
        self.key = self.work / "fixture.pub"
        self.key.write_bytes(b"untrusted comment: fixture\n" + base64.b64encode(b"Ed" + bytes(range(1, 41))) + b"\n")

    def invoke(self, apk=APK, published=None, keyed=True, firmware_warning=False, signed=True,
               public_key=None, installer=False):
        extra = ["--update-key", self.key, *self.reserves] if keyed else []
        if signed:
            extra.extend(["--apk-sign-key", self.ec])
        if public_key is not None:
            extra.extend(["--apk-public-key", public_key])
        if installer:
            extra.append("--installer")
        if firmware_warning:
            extra.append("--firmware-warning")
        if published is not None:
            extra.extend(["--published", published])
        return subprocess.run([sys.executable, CLI, "--apk", apk, "--out", self.out, *extra],
                              capture_output=True)

    def test_missing_apk_key(self):
        result = self.invoke(signed=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"--apk-sign-key", result.stderr)
        self.assertFalse(self.out.exists())

    def test_public_candidate(self):
        # Mirror the feed's key type without using any production credentials.
        self.ec = self.work / "test-ec.pem"
        subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey",
                        "-noout", "-out", self.ec], check=True)
        pub = self.work / "apk.pub"
        subprocess.run(["openssl", "pkey", "-in", self.ec, "-pubout", "-out", pub], check=True)
        build = [sys.executable, ROOT / "packaging/build.py", "--apk", APK, "--apk-public-key"]
        for extra in ([pub], [self.ec, "--update-key", self.key],
                      [pub, "--update-key", self.key, "--apk-sign-key", self.ec]):
            rejected = subprocess.run([*build, *extra, "--out", self.work / "bad"], capture_output=True)
            self.assertNotEqual(rejected.returncode, 0)
            self.assertFalse(list((self.work / "bad").glob("*")))
        a, b = self.work / "a", self.work / "b"
        for out in (a, b):
            subprocess.run([*build, pub, "--update-key", self.key, *self.reserves, "--out", out], check=True)
        self.assertEqual(len(list(a.iterdir())), 2)
        for asset in a.iterdir():
            self.assertEqual(asset.read_bytes(), (b / asset.name).read_bytes())
        result = self.invoke(published=self.published)
        self.assertEqual(result.returncode, 0, result.stderr)
        ipk = next(a.glob("*.ipk"))
        self.assertEqual(ipk.read_bytes(), (self.out / ipk.name).read_bytes())
        def metadata(folder):
            return subprocess.check_output([APK, "adbdump", "--format", "json", next(folder.glob("*.apk"))])
        self.assertEqual(metadata(a), metadata(self.out))
        with self.assertRaises((subprocess.CalledProcessError, ValueError)):
            runpy.run_path(str(CLI))["verify_apk"](APK, next(a.glob("*.apk")), pub.read_bytes())

    def test_working_only(self):
        self.reserves = []
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        module = runpy.run_path(str(CLI))
        paths, engine, verifier, _ = module["installer_inputs"](next(self.out.glob("*.ipk")))
        # The SSH installer checks the payload and startup link, not their parent.
        self.assertNotIn("/usr/share/gl-fygc-helper", paths)
        self.assertIn("/etc/rc.d/S11gl-fygc-helper", paths)
        self.assertEqual(sum(p.startswith("/usr/share/gl-fygc-helper/") for p in paths), 4)
        self.assertEqual(len(paths), 14)
        self.assertEqual(module["embedded"](engine, b"RESERVE_APK"), b"")
        self.assertEqual(module["embedded"](verifier, b"RESERVE_USIGN"), b"")

    def test_explicit_public_key(self):
        pub = self.work / "working public.pem"
        subprocess.run(["openssl", "pkey", "-in", self.ec, "-pubout", "-out", pub], check=True)
        for reserves in (self.reserves, []):
            self.reserves = reserves
            self.out = legacy = self.work / f"legacy-{len(reserves)}"
            result = self.invoke(published=self.published, installer=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.out = self.work / f"explicit-{len(reserves)}"
            result = self.invoke(published=self.published, public_key=pub, installer=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            for item in legacy.iterdir():
                if item.suffix == ".apk":
                    # ECDSA signatures and the manifest's APK size/hash can vary.
                    def dump(path):
                        return subprocess.check_output([APK, "adbdump", "--format", "json", path])
                    self.assertEqual(dump(item), dump(self.out / item.name))
                elif item.name == "release":
                    self.assertEqual(item.read_bytes().splitlines()[:-1],
                                     (self.out / item.name).read_bytes().splitlines()[:-1])
                else:
                    self.assertEqual(item.read_bytes(), (self.out / item.name).read_bytes())

    def test_only_mkpkg_needs_signing_key(self):
        pub = self.work / "working.pem"
        subprocess.run(["openssl", "pkey", "-in", self.ec, "-pubout", "-out", pub], check=True)
        # The supplied path is a directory. Only the mkpkg stand-in can map it
        # to the test key. Any attempt to derive a public key from it must fail.
        proxy = self.work / "apk"
        proxy.write_text(f"""#!{sys.executable}
import os, sys
args = sys.argv[1:]
if args[0] == "mkpkg":
    pos = args.index("--sign-key") + 1
    assert args[pos] == {str(self.work.resolve())!r}
    args[pos] = {str(self.ec)!r}
os.execv({str(Path(APK).resolve())!r}, ["apk", *args])
""")
        proxy.chmod(0o700)
        self.ec = self.work
        self.assertNotEqual(self.invoke(apk=proxy).returncode, 0)
        self.assertFalse(self.out.exists())
        result = self.invoke(apk=proxy, public_key=pub)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_bad_explicit_key_never_falls_back(self):
        other = self.work / "other"
        other.mkdir()
        unrelated = reserve_args(other)[3]
        for key in (unrelated, self.reserves[3], self.work / "missing", self.ec, ""):
            with self.subTest(key=key):
                self.assertNotEqual(self.invoke(public_key=key).returncode, 0)
                self.assertFalse(self.out.exists())

    def test_signing_key_alias_rejected_before_reading(self):
        alias = self.work / "alias.pub"
        alias.hardlink_to(self.ec)
        result = self.invoke(public_key=alias)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"public key path points to the APK signing key", result.stderr)
        self.assertFalse(self.out.exists())

    def test_invalid_or_missing_reserves(self):
        public = self.work / "working.pem"
        subprocess.check_call(["openssl", "pkey", "-in", self.ec, "-pubout", "-out", public])
        build = [sys.executable, ROOT / "packaging/build.py", "--apk", APK,
                 "--update-key", self.key, "--apk-public-key", public, "--out", self.out]
        for missing in (self.reserves[:2], self.reserves[2:]):
            assert subprocess.run(build + missing, capture_output=True).returncode
            self.assertFalse(self.out.exists())
        key, pem = self.reserves[1::2]
        wrong_curve = subprocess.check_output(["openssl", "ecparam", "-name", "secp384r1", "-genkey", "-noout"])
        wrong_public = subprocess.check_output(["openssl", "pkey", "-pubout"], input=wrong_curve)
        comment = b"untrusted comment: fixture\n"
        for target, bad in ((pem, wrong_public),
                            (key, comment + base64.b64encode(b"XX" + bytes(range(40))) + b"\n"),
                            (key, comment + base64.b64encode(b"Ed" + bytes(40)) + b"\n"),
                            (key, self.key.read_bytes()), (key, key.read_bytes() + b"extra\n"),
                            (key, key.read_bytes().replace(b"fixture", b"bad'quote")),
                            (key, key.read_bytes().rstrip()), (pem, public.read_bytes()),
                            (pem, pem.read_bytes() * 2), (pem, b"invalid\n")):
            saved = target.read_bytes()
            target.write_bytes(bad)
            self.assertNotEqual(self.invoke().returncode, 0)
            self.assertFalse(self.out.exists())
            target.write_bytes(saved)

    def test_mismatched_apk_key(self):
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        other = self.work / "other"
        subprocess.run(["openssl", "genrsa", "-out", other, "2048"], check=True,
                       stderr=subprocess.DEVNULL)
        public = subprocess.check_output(["openssl", "pkey", "-in", other, "-pubout"])
        with self.assertRaises(subprocess.CalledProcessError) as failure:
            runpy.run_path(str(CLI))["verify_apk"](APK, next(self.out.glob("*.apk")), public)
        self.assertIn(b"UNTRUSTED", failure.exception.stdout)

    def test_real_build(self):
        result = self.invoke(published=self.published)
        self.assertEqual(result.returncode, 0, result.stderr)
        engine = (ROOT / "src/scripts/gl-fygc-helper").read_text()
        version = re.search(r'^VERSION="([^"]+)"$', engine, re.M)[1]
        ipk = self.out / f"gl-fygc-helper_{version}-1_all.ipk"
        apk = self.out / f"gl-fygc-helper-{version}-r1.apk"
        release = self.out / "release"
        self.assertEqual(set(self.out.iterdir()), {ipk, apk, release})
        expected = f"gl-fygc-helper stable 1\nversion {version}\npublished {self.published}\n"
        for package in (ipk, apk):
            digest = hashlib.sha256(package.read_bytes()).hexdigest()
            expected += f"{package.suffix[1:]} {package.stat().st_size} {digest}\n"
        self.assertEqual(release.read_bytes(), expected.encode("ascii"))
        with tarfile.open(ipk, "r:gz") as archive:
            data = archive.extractfile("./data.tar.gz").read()
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as payload:
            verifier = payload.extractfile("./usr/bin/fygc-verify").read()
        self.assertIn(b"UPDATE_KEY='" + self.key.read_bytes().splitlines()[1] + b"'", verifier)
        release.write_bytes(b"keep")
        self.assertNotEqual(self.invoke().returncode, 0)
        self.assertEqual(release.read_bytes(), b"keep")

    def test_firmware_warning(self):
        result = self.invoke(firmware_warning=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = (self.out / "release").read_bytes().splitlines(keepends=True)
        self.assertEqual(len(lines), 6)
        self.assertEqual(lines[-1], b"warning firmware\n")

    def test_build_failure(self):
        for result in (self.invoke(apk=self.work / "missing"), self.invoke(keyed=False)):
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(self.out.exists())
        self.key.write_bytes(b"invalid\n")
        self.assertNotEqual(self.invoke().returncode, 0)
        self.assertFalse(self.out.exists())

    def test_existing_directory_and_symlink(self):
        self.out.mkdir()
        self.assertNotEqual(self.invoke().returncode, 0)
        self.assertEqual(list(self.out.iterdir()), [])
        self.out.rmdir()
        self.out.symlink_to(self.work)
        self.assertNotEqual(self.invoke().returncode, 0)
        self.assertEqual(set(self.work.iterdir()), {self.out, self.key, self.ec, *self.reserves[1::2], self.work / "reserve.pem"})

    def test_default_publication(self):
        before = int(time.time())
        result = self.invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        line = (self.out / "release").read_bytes().splitlines()[2]
        self.assertRegex(line, rb"^published [1-9][0-9]{9}$")
        self.assertLessEqual(before, int(line.split()[1]))
        self.assertLessEqual(int(line.split()[1]), int(time.time()))

    def test_publication(self):
        result = self.invoke(published="9999999999")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.out / "release").read_bytes().splitlines()[2], b"published 9999999999")

    def test_invalid_publication(self):
        for invalid in ("", "999999999", "0123456789", "10000000000", "+1800000001",
                        "1800000001\n", "180000000１", "1800000001.0"):
            with self.subTest(invalid=invalid):
                result = self.invoke(published=invalid)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(b"ten-digit", result.stderr)
                self.assertFalse(self.out.exists())

    def test_package_pair(self):
        manifest = runpy.run_path(str(CLI))["manifest"]
        for version in ("0.999999.0", "01.0.0", "0.00.0", "0.0.01", "1.2.1000000",
                        "1.2.3rc1", "1.2", "1.2.３"):
            with self.subTest(version=version), tempfile.TemporaryDirectory() as tmp:
                stage = Path(tmp)
                ipk = stage / f"gl-fygc-helper_{version}-1_all.ipk"
                apk = stage / f"gl-fygc-helper-{version}-r1.apk"
                ipk.write_bytes(b"x")
                apk.write_bytes(bytes(1048576))
                if version != "0.999999.0":
                    with self.assertRaises(ValueError):
                        manifest(stage, self.published)
                    continue
                self.assertIn(b"version 0.999999.0\n", manifest(stage, self.published))
                for size in (0, 1048577):
                    apk.write_bytes(bytes(size))
                    with self.assertRaises(ValueError):
                        manifest(stage, self.published)
                apk.write_bytes(b"x")
                other = stage / "gl-fygc-helper-1.2.3-r1.apk"
                other.write_bytes(b"x")
                with self.assertRaises(ValueError):
                    manifest(stage, self.published)
                apk.unlink()
                with self.assertRaises(ValueError):
                    manifest(stage, self.published)
                other.unlink()
                with self.assertRaises(ValueError):
                    manifest(stage, self.published)
                apk.symlink_to(ipk)
                with self.assertRaises(ValueError):
                    manifest(stage, self.published)


if __name__ == "__main__":
    unittest.main(verbosity=2)
