#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run under bwrap with tests/tmp on tmpfs, as in tests/unit3.sh."""
import hashlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

assert os.readlink("/proc/1/exe").endswith("/bwrap")
shell = sys.argv[1:]
assert shell in [["dash"], ["busybox", "sh"]]
root = Path.cwd()
work = Path(tempfile.mkdtemp(dir="tests/tmp")).resolve()
subprocess.run([sys.executable, "packaging/build.py", "--out", work], check=True)
with tarfile.open(next(work.glob("*.ipk"))) as outer:
    stream = outer.extractfile("./data.tar.gz").read()
with tarfile.open(fileobj=io.BytesIO(stream)) as package:
    paths = [m.name[2:] for m in package if not m.isdir()]
assert len(paths) == 14 and "usr/bin/fygc-verify" in paths
kit = [path for path in paths if path.startswith("usr/share/gl-fygc-helper/")]
assert len(kit) == 4
engine = "usr/bin/gl-fygc-helper"
checks = 0


def snapshot(folder):
    result = {}
    for p in folder.rglob("*"):
        if p.is_symlink():
            result[p.relative_to(folder)] = os.readlink(p)
        elif p.is_file():
            result[p.relative_to(folder)] = (p.stat().st_mode, hashlib.sha256(p.read_bytes()).digest())
    return result


def run(code, *cmd):
    global checks
    result = subprocess.run([*shell, script, *cmd], env=env, capture_output=True)
    assert result.returncode == code, (pm, phase, cmd, result.returncode, result.stderr[-256:])
    assert b"SECRET-CANARY" not in result.stdout + result.stderr
    checks += 1
    return result.stdout


def check_repair_120():
    # Exercise refresh-cache with the unsigned fixture package. Point the entry checks at its
    # verifier and manager directories. An empty cache ends the real refresh before any download.
    original = script.read_text()
    verifier = base / "usr/bin/fygc-verify"
    pin = hashlib.sha256(verifier.read_bytes()).hexdigest()
    adapted = original.replace("UPDATE_DIGEST=''", f"UPDATE_DIGEST='{pin}'")
    adapted = adapted.replace('[ "$MODE" = live ] || die \'online check',
                              '[ "$MODE" = fixture ] || die \'online check')
    adapted = adapted.replace("verifier=/usr/bin/fygc-verify", 'verifier="$ROOT/usr/bin/fygc-verify"')
    adapted = adapted.replace(" /usr/lib/opkg/info ]", ' "$ROOT/usr/lib/opkg/info" ]')
    adapted = adapted.replace(" /lib/apk/packages ]", ' "$ROOT/lib/apk/packages" ]')
    script.write_text(adapted)
    pref = base / "etc/gl-fygc-updates"
    cache = base / "etc/gl-fygc-cache"
    cache.mkdir(mode=0o700)
    log = work / f"repair-{phase}.reloads"
    env["RELOAD_LOG"] = str(log)
    baseline = snapshot(base)
    cases = ["manual", "notify", "automatic"]
    if phase == "stock":
        cases += ["changed", "symlink", "missing", "unsafe-mode", "wrong-version", "wrong-marker", "wrong-published",
                  "unregistered", "ownership", "partial", "nginx-test", "reload"]
    for case in cases:
        mode = case if case in ("manual", "notify", "automatic") else "manual"
        version = "1.1.9" if case == "wrong-marker" else "1.2.0"
        published = "1798879151" if case == "wrong-published" else "1798879150"
        record = f"FYGC1 {mode} {version} {published} repair 1798879867\n"
        pref.write_text(record)
        pref.chmod(0o600)
        if case == "symlink":
            disabled.symlink_to(conf)
        elif case != "missing":
            shutil.copy2(conf, disabled)
        if case == "unsafe-mode":
            disabled.chmod(0o644)
        if case == "changed":
            disabled.write_bytes(saved + b"changed")
        if case == "wrong-version":
            env["INSTALLED_VERSION"] = "1.2.0-1"
        if case == "unregistered":
            db.write_bytes(good.replace(b"Package: gl-fygc-helper\n", b"Package: other\n"))
            listing.unlink()
        if case == "ownership":
            listing.write_text(owned + "/etc/config/gl_ddns\n")
        if case == "partial":
            payload = base / "usr/sbin/rtty"
            held = payload.with_suffix(".held")
            payload.rename(held)
        env["FAULT"] = case
        before = snapshot(base)
        if case == mode:
            assert run(0, "refresh-cache") == b"cache reason invalid-cache\n"
            assert log.read_text().splitlines() == ["active"]
            assert conf.read_bytes() == saved and not os.path.lexists(disabled)
            if mode == "manual":
                assert not os.path.lexists(pref)
            else:
                assert pref.read_text() == record.replace(" repair ", " - ")
                assert pref.stat().st_mode & 0o777 == 0o600
        else:
            assert run(15, "refresh-cache") == b"cache reason repair\n", case
            assert snapshot(base) == before, case
            assert log.exists() == (case == "reload"), case
        log.unlink(missing_ok=True)
        disabled.unlink(missing_ok=True)
        pref.unlink(missing_ok=True)
        env.pop("INSTALLED_VERSION", None)
        del env["FAULT"]
        if case == "unregistered":
            db.write_bytes(good)
        if case in ("ownership", "unregistered"):
            listing.write_text(owned)
        if case == "partial":
            held.rename(payload)
        assert snapshot(base) == baseline, case
    del env["RELOAD_LOG"]
    cache.rmdir()
    script.write_text(original)


for pm in ("opkg", "apk"):
    for phase in ("stock", "removed"):
        base = work / f"{pm}-{phase}"
        base.mkdir()
        subprocess.run(["tests/mkfixture.sh", base, pm, "ddns-on"], check=True)
        with tarfile.open(fileobj=io.BytesIO(stream)) as package:
            package.extractall(base, filter="data")
        script = base / engine
        # The installed feed has its own lifecycle. Only the bundled copies belong to FYGC.
        for name in ("etc/opkg/customfeeds.conf", "etc/opkg/keys/c286e93e57eb5783",
                     "etc/apk/repositories.d/customfeeds.list", "lib/upgrade/keep.d/gl-open-repo-keyring"):
            sentinel = base / name
            sentinel.parent.mkdir(exist_ok=True, parents=True)
            sentinel.write_bytes(b"independent feed")
        env = dict(FYGC_ROOT=str(base), PATH=str(root / "tests/stubs") + ":" + os.environ["PATH"])
        if phase == "removed":
            run(0, "remove", "--yes")
        marker = base / "tmp/sysupgrade.tar"
        marker.touch(exist_ok=False)
        assert b"check purge refuse upgrade" in run(4, "purge", "--dry-run")
        marker.unlink()
        original = snapshot(base)
        run(2, "purge")
        run(2, "purge", "--yes")
        run(2, "purge", "--dry-run", "--confirm-stock")
        run(4, "purge", "--confirm-" + ("removed" if phase == "stock" else "stock"))
        run(4, "purge", "--dry-run")  # Never dispatch real tools from a fixture.
        assert original == snapshot(base)
        # Only the external tool boundary is replaced, in the fixture's copy.
        source = script.read_text()
        begin, end = source.index("purge_tool() {"), source.index("purge_refuse()")
        stub = r'''purge_tool() {
    case "$*" in
    'pidof nginx') return "${PIDOF_RC:-0}" ;;
    'nginx -t')
        [ "${FAULT:-}" != nginx-test ] || return 1
        [ "${FAULT:-}" != detached-invalid ] || [ ! -e "$ticket" ] || return 1
        [ "${FAULT:-}" != invalid ] || [ -f "$engine" ] ;;
    'nginx -s reload')
        [ "${INTERRUPT:-}" != detached ] || exit 71
        if [ -n "${RELOAD_LOG:-}" ]; then
            if [ -f "$ROOT/etc/nginx/gl-conf.d/fygc.conf" ]; then echo active; else echo detached; fi >>"$RELOAD_LOG"
        fi
        [ "${FAIL_RELOAD:-}" != 1 ] && [ "${FAULT:-}" != reload ] ;;
    'opkg --noaction remove gl-fygc-helper') return 0 ;;
    'opkg list-installed gl-fygc-helper') echo "gl-fygc-helper - ${INSTALLED_VERSION:-$VERSION-1}" ;;
    'apk --no-network info -L gl-fygc-helper')
        echo 'gl-fygc-helper-1.0.7-r1 contains:'
        sed 's|^/||' "$LISTDIR/gl-fygc-helper.list" ;;
    'apk --no-network --simulate del gl-fygc-helper')
        echo '(1/1) Purging gl-fygc-helper (1.0.7-r1)'
        if [ "${EXTRA:-}" = 1 ]; then echo '(2/2) Purging unrelated (1)'; fi ;;
    'apk --no-network del gl-fygc-helper'|'opkg remove gl-fygc-helper')
        if [ "${INTERRUPT:-}" = registered ]; then
            rm "$ROOT$plugin_link" "$ROOT/www/fygc.js" || exit 1
            exit 71
        fi
        for name in $plugin_files "$plugin_engine" "$plugin_link"; do rm -f "$ROOT$name" || exit 1; done
        if [ "${FAULT:-}" = disconnect ]; then
            read -r ack && [ "$ack" = closed ] || exit 2
        fi
        printf 'manager chatter\n'
        printf 'manager diagnostic\n' >&2
        [ "${FAULT:-}" = stale-list ] || rm "$LISTDIR/gl-fygc-helper.list" || exit 1
        case "${FAULT:-}" in
        registered) return 0 ;;
        empty) : >"$DB"; return 1 ;;
        missing) rm "$DB"; return 1 ;;
        leftover) touch "$ROOT/www/fygc.js" ;;
        esac
        sed -i '/^P:gl-fygc-helper$/d;/^Package: gl-fygc-helper$/{N;d;}' "$DB" || exit 1
        [ -z "${FAULT:-}" ] || [ "$FAULT" = disconnect ] ;;
    *) exit 99 ;;
    esac
}
'''
        source = source[:begin] + stub + source[end:]
        source = source.replace('[ "$MODE" = live ] && [ -n "$PACKAGE_DIGEST" ]',
                                '[ "$MODE" = fixture ] && [ -n "$PACKAGE_DIGEST" ]')
        source = source.replace("export PATH=/usr/sbin:/usr/bin:/sbin:/bin",
                                "export PATH")
        script.write_text(source)
        tools = work / "tools"
        tools.mkdir(exist_ok=True)
        nginx = tools / "nginx"
        nginx.write_text('#!/bin/sh\n[ "$*" = "-t" ] || exit 2\n'
                         'case "$FAIL" in always) exit 1 ;; conflict) [ ! -f fygc.conf ] ;; esac\n')
        nginx.chmod(0o755)
        env["PATH"] = str(tools) + ":" + env["PATH"]
        conf = base / "etc/nginx/gl-conf.d/fygc.conf"
        disabled = conf.with_name("fygc.conf.fygc-disabled")
        for directory in [conf.parent, conf.parent.parent]:
            directory.chmod(0o755)
        home = base / "www/gl_home.html"
        access = base / "usr/share/gl-ngx/oui-access.lua"
        for vendor in (home, access):
            vendor.write_text("vendor")
        normal = snapshot(base)
        run(0, "guard-ui")
        assert normal == snapshot(base)
        env["FAIL"] = "always"
        run(3, "guard-ui")
        assert normal == snapshot(base)
        env["FAIL"] = "conflict"
        saved = conf.read_bytes()
        conf.write_bytes(saved + b"x")
        run(3, "guard-ui")
        assert not disabled.exists()
        conf.write_bytes(saved)
        disabled.symlink_to(home)
        run(3, "guard-ui")
        assert disabled.is_symlink()
        disabled.unlink()
        for missing in (None, home, access):
            if missing:
                del env["FAIL"]
                missing.unlink()
            run(10, "guard-ui")
            assert not conf.exists() and disabled.read_bytes() == saved
            run(0, "purge", "--dry-run")
            disabled.write_bytes(b"unexpected")
            run(4, "purge", "--dry-run")
            disabled.write_bytes(saved)
            # A package reinstall recreates the active file. Never discard
            # a different backup, even if the active payload is valid.
            conf.write_bytes(saved)
            conf.chmod(0o600)
            disabled.write_bytes(b"unrecognized")
            run(3, "guard-ui")
            assert disabled.read_bytes() == b"unrecognized" and conf.read_bytes() == saved
            disabled.write_bytes(saved)
            run(10, "guard-ui")
            assert disabled.read_bytes() == saved and not conf.exists()
            disabled.rename(conf)
            if missing:
                missing.write_text("vendor")
                env["FAIL"] = "conflict"
            assert normal == snapshot(base)
        del env["FAIL"]
        shutil.copy2(conf, disabled)
        run(0, "guard-ui")
        assert normal == snapshot(base)
        apply = ("purge", "--confirm-" + phase)
        baseline = snapshot(base)
        env["FYGC_CORE_ONLY"] = "1"
        assert b"purge supported\n" in run(0, "status")
        if phase == "removed":
            # Restore requires a matching firmware inventory. Purge uses its
            # own package ownership and leaves the removal marker alone.
            lists = base / ("usr/lib/opkg/info" if pm == "opkg" else "lib/apk/packages")
            unknown = lists / "unknown.list"
            unknown.symlink_to("missing")
            try:
                assert b"firmware defaults\n" in run(0, "status")
                run(4, "restore", "--dry-run")
                run(4, "restore")
            finally:
                unknown.unlink()
            assert baseline == snapshot(base)
            owner = lists / "mptun-core.list"
            content = owner.read_bytes()
            owner.write_bytes(content.replace(b"/etc/config/mptun\n", b""))
            try:
                assert b"recovery review\n" not in run(0, "status")
                assert b"keep private recovery data" in run(0, "purge", "--dry-run")
            finally:
                owner.write_bytes(content)
            assert baseline == snapshot(base)
            required = base / "rom/usr/sbin/rtty"
            held = required.with_suffix(".held")
            required.rename(held)
            try:
                assert b"firmware defaults\n" in run(0, "status")
                run(4, "restore", "--dry-run")
                run(4, "restore")
            finally:
                held.rename(required)
            assert baseline == snapshot(base)
        assert run(0, "purge", "--dry-run").count(b"WOULD uninstall ") == len(paths)
        assert baseline == snapshot(base)
        env["FAIL_RELOAD"] = "1"
        run(3, *apply)
        del env["FAIL_RELOAD"]
        assert baseline == snapshot(base)
        for name in ["www/fygc.js", *kit]:
            file = base / name
            content = file.read_bytes()
            file.write_bytes(content + b"changed")
            run(4, *apply)
            file.write_bytes(content)
        link = base / "etc/rc.d/S11gl-fygc-helper"
        link.unlink()
        link.symlink_to("../init.d/gl_ddns")
        run(4, *apply)
        link.unlink()
        link.symlink_to("../init.d/gl-fygc-helper")
        assert baseline == snapshot(base)
        copy = work / ("unregistered-" + base.name)
        shutil.copytree(base, copy, symlinks=True)
        # After Keep Settings, guard-ui can quarantine a config before registration.
        # A failed detach must remain retryable even if the server is still stopped.
        for outcome in ("running", "stopped"):
            target = work / (outcome + "-" + base.name)
            shutil.copytree(copy, target, symlinks=True)
            script = target / engine
            env["FYGC_ROOT"] = str(target)
            env["FAIL"] = "conflict"
            run(10, "guard-ui")
            del env["FAIL"]
            held = target / disabled.relative_to(base)
            env["FAIL_RELOAD"] = "1"
            run(3, *apply)
            assert held.read_bytes() == saved and script.exists()
            run(0, "purge", "--dry-run")
            env["PIDOF_RC"] = "2"
            del env["FAIL_RELOAD"]
            run(3, *apply)
            assert held.read_bytes() == saved
            if outcome == "stopped":
                env["PIDOF_RC"] = "1"
                env["FAIL_RELOAD"] = "1"
            else:
                env["PIDOF_RC"] = "0"
            assert run(0, *apply).endswith(b"purge done\n")
            assert not held.exists() and not script.exists()
            del env["PIDOF_RC"]
            env.pop("FAIL_RELOAD", None)
        script = base / engine
        env["FYGC_ROOT"] = str(base)
        db = base / ("usr/lib/opkg/status" if pm == "opkg" else "lib/apk/db/installed")
        info = base / ("usr/lib/opkg/info" if pm == "opkg" else "lib/apk/packages")
        db_entry = snapshot(base)[db.relative_to(base)]
        with db.open("a") as f:
            f.write("Package: gl-fygc-helper\nStatus: install user installed\n" if pm == "opkg" else "P:gl-fygc-helper\n")
        listing = info / "gl-fygc-helper.list"
        owned = "".join("/" + path + "\n" for path in paths)
        listing.write_text(owned + "/etc/config/gl_ddns\n")
        run(4, *apply)
        # A directory entry never authorizes extra files inside the kit.
        listing.write_text(owned + "/usr/share/gl-fygc-helper/unrelated\n")
        assert b"check purge refuse ownership" in run(4, "purge", "--dry-run")
        listing.write_text(owned)
        if pm == "opkg":
            good = db.read_bytes()
            header = good.removesuffix(b"Status: install user installed\n")
            for bad in (b"", b"Status: install ok half-configured\n",
                        b"Status: install ok unpacked\n", b"Status: install user installed extra\n",
                        b"Status: install ok installed\nStatus: install ok installed\n",
                        b"Status: deinstall ok installed\n", b"Status: install reinstreq installed\n"):
                # Never count an adjacent healthy record as this package's status.
                db.write_bytes(header + bad + b"\nPackage: other\nStatus: install user installed\n")
                before = snapshot(base)
                assert b"registration broken\n" in run(0, "status"), bad
                assert b"check purge refuse database" in run(4, "purge", "--dry-run")
                assert before == snapshot(base)
            for flag in ("hold", "ok", "user"):
                db.write_bytes(header + f"Status: install {flag} installed\n".encode() +
                               b"\nPackage: gl-fygc-helper-extra\nStatus: install ok unpacked\n")
                assert b"registration present\n" in run(0, "status")
                run(0, "purge", "--dry-run")
            db.write_bytes(good)
            check_repair_120()
        if pm == "apk":
            env["EXTRA"] = "1"
            run(4, *apply)
            del env["EXTRA"]
        if phase == "stock":
            for fault in ("registered", "empty", "missing", "leftover", "stale-list",
                          "invalid", "reload", "complete", "disconnect"):
                target = work / (fault + "-" + base.name)
                shutil.copytree(base, target, symlinks=True)
                script = target / engine
                env["FYGC_ROOT"] = str(target)
                receipt = target / (engine + ".purging")
                if fault == "disconnect":
                    # Close both readers after the plan, before the manager produces output.
                    with subprocess.Popen([*shell, script, *apply], env=dict(env, FAULT=fault),
                                          stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                          stderr=subprocess.STDOUT) as proc:
                        assert proc.stdout.readline().startswith(b"purge FYGC only")
                        for _ in paths:
                            assert proc.stdout.readline().startswith(b"uninstall ")
                        proc.stdout.close()
                        proc.stdin.write(b"closed\n")
                        proc.stdin.close()
                        proc.wait(timeout=20)
                    assert not script.exists() and not receipt.exists()
                    assert snapshot(target)[db.relative_to(base)] == db_entry
                    continue
                env["FAULT"] = fault
                success = fault == "complete"
                report = run(0 if success else 3, *apply)
                del env["FAULT"]
                assert b"manager chatter" not in report
                assert report.endswith(b"purge done\n") == success
                assert receipt.exists() != success and not script.exists()
            env["FYGC_ROOT"] = str(base)
            script = base / engine
            pref = base / "etc/gl-fygc-updates"
            pref.write_text("FYGC1 manual 1.0.7 1800000000 repair 1800000000\n")
            pref.chmod(0o600)
            env["FYGC_CORE_ONLY"] = "0"
            before = snapshot(base)
            run(4, *apply)
            assert before == snapshot(base)
            pref.unlink()
            env["FYGC_CORE_ONLY"] = "1"
        if pm == "apk" and phase == "stock":
            # Model a manual branch switch after the new native manager has registered FYGC.
            old = work / "previous-opkg"
            old.mkdir()
            subprocess.run(["tests/mkfixture.sh", old, "opkg", "ddns-on"], check=True)
            migrated = work / "migrated-apk"
            shutil.copytree(base, migrated, symlinks=True)
            for folder in (old, migrated):
                for image in (folder, folder / "rom"):
                    cloud = image / "etc/config/gl-cloud"
                    cloud.write_text("".join(line for line in cloud.read_text().splitlines(True)
                                             if "bindtime" not in line and "option token" not in line))
                    (image / "etc/gl-switch.d").mkdir(exist_ok=True)
                    if folder == old:
                        (image / "etc/gl-switch.d/GoodPAS.sh").write_text("old")
                        with (image / "usr/lib/opkg/info/aw-s2s.list").open("a") as f:
                            f.write("/etc/gl-switch.d/GoodPAS.sh\n")
                    else:
                        lists = image / "lib/apk/packages"
                        core = lists / "mptun-core.list"
                        core.write_text("".join(line for line in core.read_text().splitlines(True)
                                                if not line.startswith("/etc/")))
                        with (lists / "aw-s2s.list").open("a") as f:
                            f.write("/etc/init.d/mptun\n/etc/config/mptun\n")
            env.pop("FYGC_CORE_ONLY", None)
            env["FYGC_ROOT"] = str(old)
            run(0, "remove", "--yes")
            shutil.copytree(old / "etc/gl-fygc-helper", migrated / "etc/gl-fygc-helper")
            env["FYGC_ROOT"] = str(migrated)
            script = migrated / engine
            ddns = migrated / "etc/config/gl_ddns"
            prior_ddns = ddns.read_bytes()
            config = migrated / "etc/config/mptun"
            original = config.read_bytes()
            generated = original + b"# new defaults\n"
            config.write_bytes(generated)
            run(0, "reapply")
            env["FYGC_CORE_ONLY"] = "1"
            assert b"firmware defaults" in run(0, "status")
            assert b"keep private recovery data" in run(0, "purge", "--dry-run")
            del env["FYGC_CORE_ONLY"]
            run(2, "restore", "--keep-duplicates")
            plan = run(0, "restore", "--dry-run")
            assert b"WOULD put /etc/config/mptun" in plan and not config.exists()
            run(0, "restore")
            archive = migrated / "etc/gl-fygc-conflicts"
            assert not archive.exists()
            assert config.read_bytes() == (migrated / "rom/etc/config/mptun").read_bytes() != generated
            # A directory with no recognized archive must remain untouched.
            archive.mkdir(mode=0o700)
            (archive / "unrelated").write_bytes(b"unrelated")
            backups = [migrated / "etc/gl-fygc-scan/aw_arp_scan", migrated / "etc/gl-fygc-disabled/startup"]
            for file in backups:
                file.parent.mkdir(mode=0o700)
                file.write_bytes(b"private")
                file.chmod(0o600)
            plan = run(0, "purge", "--dry-run")
            assert b"/etc/gl-fygc-scan/" in plan and b"/etc/gl-fygc-disabled/" in plan
            retained = snapshot(archive)
            env["FYGC_CORE_ONLY"] = "1"
            assert b"state stock" in run(0, "status")
            assert b"purge FYGC only, cloud state stock" in run(0, "purge", "--dry-run")
            assert run(0, "purge", "--confirm-stock").endswith(b"purge done\n")
            assert all(file.read_bytes() == b"private" for file in backups)
            assert snapshot(archive) == retained and ddns.read_bytes() == prior_ddns
            assert not script.exists() and not (migrated / "etc/gl-switch.d/GoodPAS.sh").exists()
            script = base / engine
            env["FYGC_ROOT"] = str(base)
        for source_root, kind in ((base, "registered"), (copy, "detached")):
            target = work / ("interrupted-" + source_root.name)
            shutil.copytree(source_root, target, symlinks=True)
            script = target / engine
            env["FYGC_ROOT"] = str(target)
            before = snapshot(target)
            companion = target / "www/fygc.js"
            content = companion.read_bytes()
            companion.unlink()
            run(4, *apply)  # Missing without proof of a started uninstall.
            companion.write_bytes(content)
            companion.chmod(before[Path("www/fygc.js")][0])
            env["INTERRUPT"] = kind
            run(71, *apply)
            del env["INTERRUPT"]
            receipt = target / (engine + ".purging")
            proof = receipt.read_bytes()
            assert proof
            if kind == "registered":
                assert not (target / "etc/rc.d/S11gl-fygc-helper").is_symlink()
            if kind == "detached":
                assert (target / "etc/nginx/gl-conf.d/fygc.conf.fygc-off").is_file()
                companion.unlink()
            receipt.write_bytes(proof + b"invalid")
            run(4, *apply)
            receipt.write_bytes(proof)
            other = target / "usr/lib/oui-httpd/rpc/fygc"
            original_bytes = other.read_bytes()
            other.write_bytes(b"changed")
            changed = snapshot(target)
            run(4, *apply)
            assert snapshot(target) == changed
            other.write_bytes(original_bytes)
            interrupted = snapshot(target)
            run(0, "purge", "--dry-run")
            assert interrupted == snapshot(target)
            assert run(0, *apply).endswith(b"purge done\n")
            for path in paths:
                del before[Path(path)]
            before.pop(listing.relative_to(base), None)
            before[db.relative_to(base)] = db_entry
            assert before == snapshot(target)
        for target in (base, copy):
            script = target / engine
            env["FYGC_ROOT"] = str(target)
            before = snapshot(target)
            if phase == "removed":
                env["FAIL"] = "conflict"
                run(10, "guard-ui")
                del env["FAIL"]
            pref = target / "etc/gl-fygc-updates"
            worker = target / "tmp/worker"
            pref.write_text("FYGC1 automatic - - - -\n")
            pref.chmod(0o600)
            worker.touch()
            cache = target / "etc/gl-fygc-cache"
            pending = cache.with_name("gl-fygc-cache.pending")
            pending.mkdir(mode=0o700)
            (pending / cache.name).mkdir(mode=0o700)
            (pending / cache.name / "payload.ipk").write_bytes(b"interrupted")
            (pending / cache.name / "payload.ipk").chmod(0o600)
            cache.mkdir(mode=0o700)
            for name in ("payload.ipk", "payload.apk", "release", "release.sig"):
                (cache / name).write_bytes(b"cached " + name.encode())
                (cache / name).chmod(0o600)
            alias = cache / "other"
            alias.symlink_to(pref)
            run(4, *apply)
            assert alias.is_symlink() and pref.exists()
            alias.unlink()
            active = snapshot(target)
            assert b"stop FYGC update checks" in run(0, "purge", "--dry-run")
            assert snapshot(target) == active
            if target == copy:
                # Unregistered, with either a live or a quarantined dashboard.
                for fault in ("detached-invalid", "reload"):
                    env["FAULT"] = fault
                    run(3, *apply)
                    del env["FAULT"]
                    assert snapshot(target) == active, (pm, phase, fault)
                    assert cache.stat().st_mode & 0o777 == 0o700
            env["FAIL_STOP"] = "1"
            log = work / (target.name + ".reloads")
            env["RELOAD_LOG"] = str(log)
            run(3, *apply)
            del env["RELOAD_LOG"]
            del env["FAIL_STOP"]
            assert pref.exists() and worker.exists() and script.exists()
            if target == copy and phase == "stock":
                # A failed worker stop must not strand a previously live dashboard.
                assert snapshot(target) == active
                assert log.read_text().splitlines() == ["detached", "active"]
            assert run(0, *apply).endswith(b"purge done\n")
            assert not cache.exists() and not pending.exists()
            after = snapshot(target)
            for path in paths:
                del before[Path(path)]
            before.pop(listing.relative_to(base), None)
            before[db.relative_to(base)] = db_entry
            assert before == after, (pm, phase, before.keys() ^ after.keys())
            if phase == "removed":
                # Reinstall the unmodified package into this same synthetic firmware.
                with tarfile.open(fileobj=io.BytesIO(stream)) as package:
                    package.extractall(target, filter="data")
                run(0, "verify")
                run(0, "restore")
                assert not (target / "etc/gl-fygc-helper").exists()
                assert b"state stock\n" in run(0, "status")
print(shell, checks, "purge checks passed")
