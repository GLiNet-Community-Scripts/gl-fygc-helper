#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Supplemental offline regression. Requires a Git checkout with v1.0.0–v1.0.6 tags.
Run from the project root, once per shell (dash or busybox sh):
bwrap --die-with-parent --unshare-pid --ro-bind / / --proc /proc \
  --dev /dev --tmpfs /tmp --tmpfs "$PWD/tests/tmp" python3 -B tests/older-updaters.py dash
"""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

assert os.readlink("/proc/1/exe").endswith("/bwrap")
shell = sys.argv[1:]
assert shell in [["dash"], ["busybox", "sh"]]
os.umask(0o022)
repo = Path.cwd()
work = Path(tempfile.mkdtemp(dir=repo / "tests/tmp"))
source = "src/scripts/gl-fygc-helper"
candidate = (repo / source).read_text()
version = re.search(r'^VERSION="([0-9.]+)"$', candidate, re.M)[1]
job = "etc/gl_crontabs/crontabs.d/aw_arp_scan"
fragment = b"*/1 * * * * /dummy/retained\n"
candidate = re.sub(r"^LEGACY_AW_SHA256=[0-9a-f]{64}$",
                   "LEGACY_AW_SHA256=" + hashlib.sha256(fragment).hexdigest(), candidate, flags=re.M)
engine = "usr/bin/gl-fygc-helper"


def write(path, data, mode=0o644):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(data)
    path.chmod(mode)


# Keep install_update, its own lock acquisition and the post-install calls from
# each tag. Substitute local file paths, the package manager and transport.
def driver(tagged, base):
    files = re.search(r"^plugin_files='([^']+)'$", tagged, re.M)[1].splitlines()
    hashes = []
    for name in files:
        path = base / name[1:]
        data = verifier if name == "/usr/bin/fygc-verify" else "fixture"
        mode = 0o755 if name in ("/usr/bin/fygc-verify", "/etc/init.d/gl-fygc-helper") else 0o644
        write(path, data, 0o600 if name.endswith("fygc.conf") else mode)
        hashes.append(hashlib.sha256(data.encode()).hexdigest())
    link = "etc/rc.d/S11gl-fygc-helper"
    (base / link).symlink_to("../init.d/gl-fygc-helper")
    (base / "etc/nginx").chmod(0o755)
    (base / "etc/nginx/gl-conf.d").chmod(0o755)
    write(base / "www/gl_home.html", "fixture")
    write(base / "usr/share/gl-ngx/oui-access.lua", "fixture")
    write(base / "etc/apk/world", "gl-fygc-helper\n")
    with (base / ("usr/lib/opkg/status" if pm == "opkg" else "lib/apk/db/installed")).open("a") as db:
        db.write("\nPackage: gl-fygc-helper\nStatus: install user installed\n" if pm == "opkg"
                 else "\nP:gl-fygc-helper\n")
    names = files + ["/" + link, "/" + engine]
    write(base / "tmp/list", "".join(n[1:] + "\n" for n in names))
    if pm == "opkg":
        write(base / "usr/lib/opkg/info/gl-fygc-helper.list", "".join(n + "\n" for n in names))
    tagged = tagged.replace("PACKAGE_DIGEST=''", "PACKAGE_DIGEST='" + "\n".join(hashes) + "'")
    tagged = tagged.replace("UPDATE_DIGEST=''", "UPDATE_DIGEST='" + hashlib.sha256(verifier.encode()).hexdigest() + "'")
    tagged = tagged.replace('[ "$MODE" = live ] ||', '[ "$MODE" = fixture ] ||')
    tagged = tagged.replace('export PATH=/usr/sbin:/usr/bin:/sbin:/bin', 'export PATH')
    tagged = tagged.replace("verifier=/usr/bin/", "verifier=$ROOT/usr/bin/")
    for directory in ("/usr/lib/opkg/info", "/lib/apk/packages"):
        tagged = tagged.replace("-d " + directory, '-d "$ROOT' + directory + '"')
    tagged = tagged.replace('/etc/apk/world', '"$ROOT/etc/apk/world"')
    for method in ("status", "verify", "guard-ui"):
        tagged = tagged.replace('"$plugin_engine" ' + method, '"$ROOT$plugin_engine" ' + method)
    write(base / engine, tagged, 0o755)


verifier = r"""#!/bin/sh
case "$3" in
fetch) printf 'fixture\nversion %s\npublished 1797750310\n' "$NEXT" >release
       : >"payload.$2" ;;
package|companion) ;;
*) exit 92 ;;
esac
echo "verified $NEXT"
"""

manager = r"""#!/bin/sh
set -eu
case "$*" in
*--noaction*) exit 0 ;;
*'info -L'*) echo header; cat "$FYGC_ROOT/tmp/list" ;;
*'--simulate del'*) echo "(1/1) Purging gl-fygc-helper ($OLD-r1)" ;;
*'--simulate add'*) echo "(1/1) Upgrading gl-fygc-helper ($OLD-r1 -> $NEXT-r1)" ;;
*'list --installed'*) echo "gl-fygc-helper-$NEXT-r1 noarch" ;;
*payload.*)
    if [ "$TIMER" = during ] && [ -f "$FYGC_ROOT/$JOB" ]; then
        dir=$FYGC_ROOT/tmp/gl_crontabs
        mkdir -p "$dir/crontabs.d"
        cp -p "$FYGC_ROOT/$JOB" "$dir/crontabs.d/aw_arp_scan"
        cp "$FYGC_ROOT/$JOB" "$dir/root"
    fi
    cp -p "$WORK/wrapper" "$FYGC_ROOT/tmp/wrapper"
    mv "$FYGC_ROOT/tmp/wrapper" "$FYGC_ROOT/usr/bin/gl-fygc-helper"
    sha256sum <"$FYGC_ROOT/usr/bin/gl-fygc-helper" | cut -d ' ' -f 1 >engine.sha256 ;;
*) exit 93 ;;
esac
"""
write(work / "candidate", candidate)
write(work / "wrapper", """#!/bin/sh
set -eu
echo "$1" >>"$FYGC_ROOT/tmp/calls"
[ "$1" != verify-package ] || exit 0
[ "$FYGC_CORE_ONLY" = 0 ] && [ /proc/$$/fd/9 -ef "$FYGC_ROOT/etc" ] || exit 94
grep -q 'FLOCK.*WRITE' /proc/$$/fdinfo/9 || exit 95
""" + " ".join(shell) + ' "$WORK/candidate" "$@" >"$FYGC_ROOT/tmp/$1.log" || exit $?; cat "$FYGC_ROOT/tmp/$1.log"\n', 0o755)
for tool in ("opkg", "apk"):
    write(work / tool, manager, 0o755)
for tool in ("nginx", "logger"):
    write(work / tool, "#!/bin/sh\nexit 0\n", 0o755)


def run(script, *args, expected=0):
    result = subprocess.run([*shell, script, *args], env=env, text=True, capture_output=True)
    assert result.returncode == expected, (label, args, result.returncode, result.stderr[-256:])
    return result.stdout


for minor in range(7):
    writer = f"1.0.{minor}"
    release = subprocess.check_output(["git", "show", f"v{writer}:{source}"], text=True)
    assert f'VERSION="{writer}"' in release
    if minor >= 5:
        release = re.sub(r"^LEGACY_AW_SHA256=[0-9a-f]{64}$",
                         "LEGACY_AW_SHA256=" + hashlib.sha256(fragment).hexdigest(), release, flags=re.M)
    write(work / "previous", release)
    for pm in ("opkg", "apk"):
        label = f"{writer}-{pm}"
        original = work / label
        original.mkdir()
        subprocess.run(["tests/mkfixture.sh", original, pm, "ddns-on"], check=True)
        env = dict(PATH=f"{work}:{repo}/tests/stubs:{os.defpath}", FYGC_ROOT=str(original),
                   OLD=writer, NEXT=version, WORK=str(work), JOB=job)
        if minor == 3:
            # Direct upgrade from the first announced version. Run the tagged
            # updater without an intermediate install, in both cloud states.
            for state in ("stock", "removed"):
                base = work / (label + "-jump-" + state)
                shutil.copytree(original, base, symlinks=True)
                env.update(FYGC_ROOT=str(base), FYGC_CORE_ONLY="1", TIMER="clean")
                if state == "removed":
                    run(work / "previous", "remove", "--yes")
                driver(release, base)
                prefs = base / "etc/gl-fygc-updates"
                write(prefs, "FYGC1 notify - - - -\n", 0o600)
                ddns = base / "etc/config/gl_ddns"
                before = ddns.read_bytes()
                assert run(base / engine, "status").startswith(f"gl-fygc-helper {writer}\n")
                assert run(base / engine, "update", "--confirm-" + state) == f"installed {version}\n"
                expected = ["verify-package", "status"] + (["verify"] if state == "removed" else [])
                assert (base / "tmp/calls").read_text().splitlines() == expected
                current = run(work / "candidate", "status")
                assert current.startswith(f"gl-fygc-helper {version}\n") and current.endswith(f"state {state}\n")
                assert prefs.read_text().split()[:2] == ["FYGC1", "notify"]
                if state == "removed":
                    assert run(work / "candidate", "verify") == "verify clean\n"
                    run(work / "candidate", "restore")
                    assert run(work / "candidate", "status").endswith("state stock\n")
                assert ddns.read_bytes() == before
                print(label, "direct to", version, state, "passed", flush=True)
            env.update(FYGC_ROOT=str(original), FYGC_CORE_ONLY="0")
        run(work / "previous", "remove", "--yes")
        driver(release, original)
        write(original / job, fragment.decode(), 0o755)
        for timer in ("before", "during", "early"):
            base = work / (label + "-" + timer)
            shutil.copytree(original, base, symlinks=True)
            env.update(FYGC_ROOT=str(base), FYGC_CORE_ONLY="1", TIMER=timer)
            calls = base / "tmp/calls"
            if timer == "before":
                # Older helpers reject an already active orphan before the upgrade.
                write(base / "tmp/gl_crontabs/crontabs.d/aw_arp_scan", fragment.decode(), 0o755)
                write(base / "tmp/gl_crontabs/root", fragment.decode())
            if minor >= 5:
                # 1.0.5 and later detect even an inactive persistent orphan before updating.
                run(base / engine, "verify", expected=1)
                run(base / engine, "update", "--confirm-removed", expected=4)
                assert not calls.exists()
                run(base / engine, "reapply")
                assert not (base / job).exists()
                assert run(base / engine, "verify") == "verify clean\n"
            elif timer == "before":
                refusal = run(base / engine, "verify", expected=1).splitlines()
                assert refusal == ["FOUND cron aw_arp_scan", "verify failed 1"], (label, refusal)
                assert "check purge refuse verify" in run(base / engine, "purge", "--dry-run", expected=4).splitlines()
                run(base / engine, "update", "--confirm-removed", expected=4)
                assert not calls.exists()
                continue
            result = run(base / engine, "update", "--confirm-removed")
            assert result == f"installed {version}\n", (label, timer, result)
            assert calls.read_text().splitlines() == ["verify-package", "status", "verify"]
            assert not (base / "etc/gl-fygc-updates").exists()
            if minor >= 5:
                assert run(work / "candidate", "verify") == "verify clean\n"
                continue
            assert (base / job).read_bytes() == fragment
            run(work / "candidate", "verify", expected=1)
            run(work / "candidate", "reapply")
            assert not (base / job).exists()
            assert run(work / "candidate", "verify") == "verify clean\n"
        print(label, "preflight refusal, active and absent timer handoffs passed", flush=True)
