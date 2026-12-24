#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run inside a networkless bwrap PID namespace with a private /tmp."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from hook_fixture import postinst

assert os.readlink("/proc/1/exe").endswith("/bwrap")
apk, usign, opkg = (Path(p).resolve(strict=True) for p in sys.argv[1:])
run = subprocess.check_call
with tempfile.TemporaryDirectory() as tmp:
    w = Path(tmp)
    out = w / "release-dir"
    tools = w / "tools"
    tools.mkdir()
    (tools / "usign").symlink_to(usign)
    run([usign, "-G", "-p", w/"pub", "-s", w/"private"])
    run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", w/"apk.pem"], stderr=subprocess.DEVNULL)
    run([sys.executable, "packaging/manifest.py", "--installer", "--apk", apk,
         "--apk-sign-key", w/"apk.pem", "--update-key", w/"pub", "--out", out])
    run([usign, "-S", "-s", w/"private", "-m", out/"release"])
    script = out / "install-gl-fygc-helper.sh"
    run(["shellcheck", script])
    text = script.read_text()
    assert "PRIVATE KEY" not in text and (w/"private").read_text().splitlines()[1] not in text

    def wrapper(name, body):
        f = tools / name
        f.write_text("#!/bin/sh\nset -eu\n" + body)
        f.chmod(0o700)

    wrapper("curl", '''
while [ "$1" != --output ]; do shift; done
cp "$OUT/${3##*/}" "$2"
if [ "$CASE" = "$2" ]; then echo corrupt >>"$2"; fi
''')
    postinst(w, next(out.glob("*.ipk")), "OFF")
    wrapper("nginx", '[ "$*" = -t ] || [ "$*" = "-s reload" ]')
    wrapper("opkg", '"$OPKG" -f "$WORK/opkg.conf" --offline-root "$OFF" "$@"\nif [ "$1" = install ]; then "$WORK/postinst"; fi')
    wrapper("apk", '''
case "$*" in *" add "*)
    "$APK" --root "$OFF" --no-scripts --usermode --force-non-repository "$@"
    case "$*" in *--simulate*) ;; *) "$WORK/postinst" ;; esac
    exit 0 ;;
esac
exec "$APK" --root "$OFF" "$@"
''')
    (w/"opkg.conf").write_text("dest root /\narch all 1\n")
    for fmt, shell in (("apk", ["busybox", "sh"]), ("ipk", ["dash"])):
        off = w / fmt
        (off/"tmp").mkdir(parents=True)
        for path in ("usr/bin", "etc/init.d", "etc/rc.d", "etc/nginx/gl-conf.d", "usr/lib/oui-httpd/rpc", "lib/upgrade/keep.d"):
            (off / path).mkdir(parents=True)
        for directory in ("etc/nginx", "etc/nginx/gl-conf.d"):
            (off / directory).chmod(0o755)
        for path in ("etc/glversion", "www/gl_home.html", "usr/share/gl-ngx/oui-access.lua"):
            f = off / path
            f.parent.mkdir(exist_ok=True, parents=True)
            f.write_text("fixture")
        db = off / ("lib/apk/db/installed" if fmt == "apk" else "usr/lib/opkg/status")
        if fmt == "apk":
            (off/"lib/apk/packages").mkdir(parents=True)
            run([apk, "--root", off, "--no-network", "--initdb", "--usermode", "add", "--virtual", ".fixture=1"])
            initial_world = (off / "etc/apk/world").read_text().splitlines()
        else:
            (off/"usr/lib/opkg/info").mkdir(parents=True)
            db.write_text("Package: base\nVersion: 1\nArchitecture: all\nStatus: install ok installed\n\n")
        # Redirect absolute router paths, leaving /tmp and executable search intact.
        body = text.replace("export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin", "export LC_ALL=C")
        body = body.replace('$(id -u)" = 0', '$(id -u)" = ' + str(os.getuid()))
        body = re.sub(r'(?<![a-zA-Z0-9])/(etc|lib|usr|www)(?=/| |$)', str(off)+r'/\1', body, flags=re.M)
        body = body.replace("$3==0 && $4==0", f"$3=={os.getuid()} && $4=={os.getgid()}")
        body = body.replace('"$engine" guard-ui', 'FYGC_ROOT="$OFF" "$engine" guard-ui')
        # Installed files and registration come from real native tools. The
        # separate install-update suite exercises the actual cache-release command.
        body = body.replace('"$engine" verify-package', 'FYGC_ROOT="$OFF" "$engine" verify-package')
        body = body.replace('"$engine" cache-release', 'cmp payload.ipk "$OUT/"*.ipk && cmp payload.apk "$OUT/"*.apk')
        test = w / "install"
        test.write_text(body)
        env = dict(PATH=f"{tools}:{os.defpath}", APK=str(apk), OPKG=str(opkg),
                   OUT=str(out), WORK=str(w), OFF=str(off))
        engine = off/"usr/bin/gl-fygc-helper"
        def invoke(case, success=False):
            r = subprocess.run([*shell, test], env=dict(env, CASE=case), capture_output=True, text=True)
            assert (r.returncode == 0) == success, (case, r.stdout, r.stderr)
            assert not list(Path("/tmp").glob("fygc-update.??????"))
            return r
        other = off / ("usr/lib/opkg/info" if fmt == "apk" else "lib/apk/packages")
        other.mkdir(parents=True)
        assert "Cannot determine package manager" in invoke("ambiguous").stderr
        other.rmdir()
        before = db.read_bytes()
        for case in ("release.sig", "payload.apk", "payload.ipk"):
            assert "verify" in invoke(case).stderr
            assert not engine.exists() and db.read_bytes() == before
        state = off/"etc/gl-fygc-helper"
        state.mkdir()
        assert "Existing FYGC" in invoke("state").stderr
        state.rmdir()
        assert "retained" in invoke("ok", True).stdout
        if fmt == "apk":
            assert (off / "etc/apk/world").read_text().splitlines() == initial_world + ["gl-fygc-helper"]
        assert engine.exists() and "Existing FYGC" in invoke("repeat").stderr
        print(fmt, "installer checks passed")
