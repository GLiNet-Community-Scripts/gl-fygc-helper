# SPDX-License-Identifier: GPL-3.0-or-later
"""Independent disposable test identities. Never use a release key."""
import base64
import subprocess


def reserve_args(work, usign=None):
    public = work / "reserve.pub"
    if usign:
        subprocess.check_call([usign, "-G", "-s", work / "reserve.sec", "-p", public])
    else:
        # The metadata-only suite has no usign dependency.
        public.write_bytes(b"untrusted comment: fixture\n" + base64.b64encode(b"Ed" + bytes(range(40))) + b"\n")
    private = work / "reserve.pem"
    apk = work / "reserve.pub.pem"
    subprocess.check_call(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", private])
    subprocess.check_call(["openssl", "pkey", "-in", private, "-pubout", "-out", apk])
    return ["--reserve-update-key", public, "--reserve-apk-public-key", apk]
