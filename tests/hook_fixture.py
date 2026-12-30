# SPDX-License-Identifier: GPL-3.0-or-later
"""Redirect packaged postinst for suites whose native offline roots suppress package scripts."""
import io
import os
import tarfile


def postinst(directory, ipk, lock, *, legacy=False):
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
    script.write_text(redirect_cache(hook, legacy))
    script.chmod(0o755)


def redirect_cache(hook, legacy):
    if legacy:
        hook = redirect(hook, '/etc/gl-fygc-cache/release.sig', '$OFF/etc/gl-fygc-cache/release.sig')
    else:
        hook = redirect(hook, 'cache=/etc/gl-fygc-cache', 'cache="$OFF"/etc/gl-fygc-cache')
    if hook.count('/etc/gl-fygc-cache') != 1:
        raise AssertionError("unexpected recovery cache path")
    return hook


def redirect(text, old, new, expected=1):
    """Fail on fixture drift instead of silently exercising a different path."""
    actual = text.count(old)
    if actual != expected:
        raise AssertionError(f"{old!r}: expected {expected} matches, found {actual}")
    return text.replace(old, new)


def managed_hook(hook):
    """Catch even a silent worker without letting it touch the host."""
    hook = redirect(hook, 'exec 3>&-', ': >"$WORK/hook-worker"\n\t\texit 1\n\t\texec 3>&-')
    return hook + '\nwait\n[ ! -e "$WORK/hook-worker" ]\n'


def engine_log(script, tagged=False):
    # BusyBox can prefer its built-in logger over PATH.
    return redirect(script, 'logger -t gl-fygc-helper', '"$WORK/tools/engine-logger" -t gl-fygc-helper',
                    1 if tagged else 3)
