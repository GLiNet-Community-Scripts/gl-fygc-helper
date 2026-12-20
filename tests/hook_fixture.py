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
    script.write_text(hook.replace("-ef /etc", f'-ef "${{{lock}}}/etc"')
                      .replace("$3==0 && $4==0", f"$3=={os.getuid()} && $4=={os.getgid()}")
                      .replace("engine=/usr/bin/", 'engine="$OFF"/usr/bin/')
                      .replace("-s /www/", '-s "$OFF"/www/')
                      .replace("-s /usr/share/", '-s "$OFF"/usr/share/')
                      .replace("FYGC_ROOT=''", 'FYGC_ROOT="$OFF"'))
    script.chmod(0o755)
