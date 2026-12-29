# SPDX-License-Identifier: GPL-3.0-or-later
"""Redirect packaged postinst for suites whose native offline roots suppress package scripts."""
import io
import os
import tarfile


def postinst(directory, ipk, lock):
    with tarfile.open(ipk) as package:
        control = package.extractfile("./control.tar.gz").read()
    with tarfile.open(fileobj=io.BytesIO(control)) as archive:
        hook = archive.extractfile("./postinst").read().decode()
    script = directory / "postinst"
    hook = redirect(hook, "-ef /etc", f'-ef "${{{lock}}}/etc"')
    hook = redirect(hook, "$3==0 && $4==0", f"$3=={os.getuid()} && $4=={os.getgid()}")
    hook = redirect(hook, "engine=/usr/bin/", 'engine="$OFF"/usr/bin/')
    hook = redirect(hook, "-s /www/", '-s "$OFF"/www/')
    hook = redirect(hook, "-s /usr/share/", '-s "$OFF"/usr/share/')
    hook = redirect(hook, "FYGC_ROOT=''", 'FYGC_ROOT="$OFF"', 2)
    script.write_text(hook)
    script.chmod(0o755)


def redirect(text, old, new, expected=1):
    """Fail on fixture drift instead of silently exercising a different path."""
    actual = text.count(old)
    if actual != expected:
        raise AssertionError(f"{old!r}: expected {expected} matches, found {actual}")
    return text.replace(old, new)
