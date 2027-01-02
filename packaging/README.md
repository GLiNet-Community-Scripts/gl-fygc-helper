# Local development packages

From the repository root, run `python3 packaging/build.py` for an unsigned IPK. To also
build an unsigned APK, pass `--apk /path/to/apk` with native apk-tools v3. Output goes
under `build/`. Do not publish these test artifacts. Set SOURCE_DATE_EPOCH for a release.
The build only reads the listed project files. It embeds a separate SHA-256 digest for
each companion file in the engine. The startup symlink is checked separately.

The four files in [src/repo](../src/repo) come from the gl-open-repo setup kit at revision
`76f9336447ad019b574d1ee889e5901f73d625f4` and its pinned keyring 1.1.0 release. Both FYGC
packages carry both keyring formats under `/usr/share/gl-fygc-helper/`. The files stay together
in the Keep Settings list. An installed keyring and the router's feed settings are separate.

To reproduce the bundle offline with gl-open-repo checked out alongside this project, put the
two original packages named in [KEYRING](../src/repo/KEYRING) in an existing directory and set
`KEYRING_DIR` to its path. Use a fresh destination and compare before replacing any files.

```sh
sh ../gl-open-repo/kit/fetch-keyring.sh --from "$KEYRING_DIR" build/repo
diff -r src/repo build/repo
```

The builder checks all four files against SHA-256 values in `packaging/build.py` before writing
either package. When updating the kit, review the setup script and the release checksums, then
update the pins and any changed filenames in the engine, keep list and package tests together.

Run `python3 tests/packages.py /path/to/apk` for two independent builds, package content
and owner checks, isolated offline APK installation and removal, and stubbed reload tests.
The IPK test starts without the kit directory and processes members in archive order.
The directory must precede its files. On the MT3000 with 4.11.5, opkg can register
missing files and return success even when extraction fails.

For hardware validation, install the actual IPK on a router without the kit directory
and repeat as an upgrade from v1.1.0. Check that the directory is absent before each
test, since an uninstall can leave it behind. Run `gl-fygc-helper verify-package` and
check its exit status, the startup link, and `nginx -t` after each installation.

The APK lifecycle uses a temporary root with scripts disabled. The synthetic hook tests redirect
the device paths and stub nginx and ubus. Never run these hooks directly on the
development machine.

Run `dash tests/cache-stage.sh` and `busybox sh tests/cache-stage.sh` to check cache
publication, low space, diagnostic codes and interrupted installs without signing.

Run `tests/purge.py` with Python in the same private PID namespace and disposable tests/tmp
as the other engine tests. Pass `dash` or `busybox sh`. The fixture replaces only the
external package manager and nginx boundary. The package engine itself refuses to dispatch
host services when using a fixture.

On supported packages, preview with `gl-fygc-helper purge --dry-run`. The confirmation
must match the current state, either `purge --confirm-stock` or `purge --confirm-removed`.
The latter leaves the private removal record in place for local recovery. The keep lists
and boot hook are removed. Future upgrades may restore cloud components and drop that
record. Restore first if the goal is to return to stock and remove saved settings.
Raw source installs lack the generated package fingerprint and do not offer self-removal.

A registered installation uses its native package manager after checking the owning file
list. After a Keep Settings upgrade, the package record can be absent. Only the fixed FYGC
paths are then removed after checking the packaged companion files and startup link. Do
not claim live deletion support until both paths have been tested on the target.

Purge checks the package database, fixed paths and nginx configuration after deletion.
If the native manager reports failure despite complete removal, FYGC also retries the reload
when nginx is running. Check the package manager separately after such a warning. If removal
cannot be verified, preserve any `/usr/bin/gl-fygc-helper.purging` receipt. If the engine is
gone, request help before reinstalling or attempting manual cleanup.

## Recovery after a firmware change

For v1.1.0 and later, see [Switching to firmware defaults](#switching-to-firmware-defaults) first.
Resolve any interrupted operation with the version that started it before upgrading.

### Recovery on v1.0.x only

In v1.0.9, FYGC checks the firmware and live opkg lists before retiring a
record for `/etc/init.d/rtty` and its startup links. An absent script alone
is insufficient. FYGC expects the terminal binary and RPC handler to remain.
FYGC does not fetch a missing script from an older image. A modified startup
script saved as configuration is different. If the image lacks that script,
dashboard restoration stops for review. An explicit SSH restore can put the
saved code and its startup link back. Check the script before restoring.
Same-version offline registration can proceed during this review with a
verified cache and sealed record if no required source is missing
and no recovery file is pending. It
leaves the journal and review in place. Restoration and updates remain
blocked on the dashboard.

An interrupted v1.0.6 removal without a sealed record cannot establish
that the missing rtty startup script was retired. Rollback may fail. To keep
GoodCloud removed, preview `gl-fygc-helper remove --yes --dry-run` locally.
Only after a successful preview without refusals, run `gl-fygc-helper remove --yes`
and check `gl-fygc-helper verify`. Leave the original record in place.

**If the built-in updater is blocked on an older release**, do not uninstall
FYGC or use the first-install script. Back up your settings locally. If your
configured feed offers v1.0.9, use the router’s existing package
manager to upgrade FYGC in place. Stop if it proposes removal, replacement
of another package or a downgrade. If unsure, [report the issue](../docs/troubleshooting.md)
first. Verify the installed version with `gl-fygc-helper status` before continuing.

**If an older FYGC version was interrupted**, leave the recovery folder in
place. Connect locally and back up the router settings. For an interrupted
removal, preview with `gl-fygc-helper remove --yes --dry-run`. For an interrupted
restore, preview with `gl-fygc-helper restore --dry-run`. Review the plan and
stop on any refusal, conflict or incomplete preview. Only repeat the same
command without `--dry-run` if you want to finish that action. Check status
afterward. The dashboard does not resume another version’s interrupted work.
If restoration has started, finish it before removing again. Restored services
may start on reboot. Check remote access before rebooting.

**If you rebuilt the record after an incomplete restore**, the two original
startup links may be missing from the new record. No action is needed to keep
GoodCloud removed. Ordinary restoration follows the saved record. To deliberately
use the current firmware’s defaults for both services instead, use a local
connection and back up your settings first.

1. Preview with `gl-fygc-helper restore --firmware-links --dry-run`.
2. Check for both `S95gl_s2s` and `S99gl-cloud` and a successful exit.
   Stop on any refusal. Do not create links by hand.
3. Only if you want GoodCloud restored and both startup links reinstated, run
   `gl-fygc-helper restore --firmware-links`. Review remote access settings
   afterward. If interrupted, repeat the preview and retry with the same option.

This option checks the sealed removal record, matching firmware version,
package ownership, saved configuration and firmware link targets. Neither
service may already have a recorded startup link. The defaults cannot tell
you whether either service was disabled before removal. No archived record
is needed. FYGC records this choice for the duration of the restore.
Before the choice is saved, a validated temporary file does not authorize
adding links. Boot can discard it when its complete digest matches. To cancel
manually, follow [FYGC-103](../docs/troubleshooting.md#fygc-103). After the
choice is saved, retry with the same option. Do not downgrade during recovery.
With the unpublished file in place, v1.0.8 can show status but its
`reapply` refuses the temporary (exit 3). After the rename even `status`
rejects the saved choice. Do not downgrade in either case.

A short write, including an empty checkpoint, cannot establish which
operation was interrupted. Boot refuses it. For a clean removal with a
matching prefix, follow [Pending checkpoint](../docs/troubleshooting.md#pending-checkpoint).
The explicit cancellation removes only that temporary and syncs the change.
A different warning may need attention first.

**If the offline installer is missing**, v1.0.9 can run
`gl-fygc-helper refresh-cache` over SSH for the installed release.
This contacts GitHub even in Manual mode. The download can expose the installed
version and public IP address, including the WAN address when a VPN is active.
Check `gl-fygc-helper status` for `cache ready`. During recovery review this only
fills an empty cache if package registration is present, the removal is sealed
and verified and no recovery file is pending.
It cannot replace a stale cache during review, install an upgrade or clear FYGC-110.
This preserves the existing pair while the recovery record is in question.
An older pair cannot register the new version. Postpone firmware upgrades
until the review is resolved and the cache is ready.

## Switching to firmware defaults

FYGC v1.1.0 and later use the current firmware for every restore. There is no
separate switch or archive command. Finish any interrupted v1.0.x operation
before upgrading. Restore with the old version first if you need old settings.

FYGC validates an existing completed record before discarding saved settings
on reapply or restore. The removal marker is written before cleanup. After
a power loss, run `gl-fygc-helper reapply` from a local connection and check
`gl-fygc-helper status`. A preview or status check never deletes settings.
FYGC also checks for a sealed v1.0.x conflict archive. A recognized archive is
deleted during removal, reapply or restore. An unrecognized archive stays in place.
Older versions cannot read the new marker. Restore before downgrading FYGC.

During restore, FYGC checks the installed package lists against the firmware,
copies the current payload and builds disabled settings from its templates.
It uses the firmware's startup links for GoodCloud, Site-to-Site and AstroWarp
when present. It leaves remote terminal and alarm startup off and does not
rerun one-time setup scripts. The earlier duplicate and startup-link recovery
options described for v1.0.x do not apply to v1.1.0 or later.

## Interrupted operations

* If the dashboard fails after an upgrade, use SSH. The early removal hook
  leaves nginx startup to GL. Run the following check manually once boot finishes.
  `gl-fygc-helper guard-ui` checks the GL page, access handler, FYGC payload
  and nginx configuration. Exit 10 means FYGC set aside its own configuration
  as `fygc.conf.fygc-disabled` and nginx passed its configuration test without it.
  The check does not reload nginx or prove the GL page works. Check `nginx -t`
  before reloading. If that test passes after exit 10, reload a running
  server with `nginx -s reload`. If it is stopped, use `/etc/init.d/nginx start`.
  Check that you can open the GL admin page before closing SSH.
  Use the purge preview above to remove a disabled installation
  before installing a compatible build. Preserve your recovery files.
* If a manual reinstall left both the active and disabled configurations,
  run `gl-fygc-helper guard-ui` before opting back in or updating. It can clear
  a verified identical duplicate. If the files differ, stop before reloading
  nginx or rebooting. Keep SSH connected. Have the administrator verify the
  active package and both files against their original builds, preserve the
  earlier disabled file outside the nginx include directory, then rerun the
  guard and check `nginx -t`. Never overwrite an unidentified file.
* After a Keep Settings upgrade, FYGC checks for a matching retained state in
  either `/sysupgrade.tgz` or `/tmp/sysupgrade.tar` before tightening a stock
  0775 `/etc`. It refuses ambiguous archives. Once startup finishes, a verified
  completed removal can qualify for **Repair permissions and reapply** under
  [FYGC-120](../docs/troubleshooting.md#fygc-120). This requires confirmation
  and can disconnect cloud management. Recheck status after repair.
  If the first startup attempt refuses an archive, look in the system log
  for `Boot archive guard`. The fixed label identifies the failing check
  (for example `absent`, `ambiguous`, `member` or `mismatch`). A later retry
  may still succeed for these archive checks.
  `Boot archive guard temporary` means a temporary recovery file or switch
  marker blocked reapplication, even if no upgrade archive was involved.
  Startup does not retry this refusal. Follow the code shown in the dashboard.
  An interrupted removal can show FYGC-102. After a recorded removal,
  a pending recovery file usually shows FYGC-121. Other warnings can take
  priority, including FYGC-103 for a pending startup-link choice, FYGC-110
  for a recovery review and FYGC-120 for changed permissions. See
  [Pending checkpoint](../docs/troubleshooting.md#pending-checkpoint).
  Never create or edit an upgrade archive to force recovery.
* If a completed removal or sealed checkpoint recorded 0755 but startup missed the first-boot
  repair, verify your backup and the retained installation before using
  `gl-fygc-helper prepare --recover-0755` locally. This separately authorized
  step requires the exact stock 0775 condition, a verified, sealed removal record
  and no active upgrade. It tightens only the locked /etc directory. Then run
  `gl-fygc-helper reapply` to revalidate the journal and secure its directories.
  If it stops for a binding (exit 5), review the plan with
  `gl-fygc-helper remove --yes --dry-run`. Proceed with
  `gl-fygc-helper remove --yes` only after accepting the plan. Check status
  and run `gl-fygc-helper verify` after removal.
* If power failed during reapplication and another upgrade reset /etc to
  0775, a leftover switch marker or temporary checkpoint can block both
  repair paths. A single private startup-defaults temporary can pass if
  its full digest and all remaining bytes match the candidate derived from
  the verified removal record. It never grants permission to restore links
  or tighten permissions. Short or altered checkpoints still block repair. Cloud services may be active. Preserve the complete journal
  and the last good backup. Stop further upgrades and request help verifying
  the checkpoint against that backup before recovery. Do not delete markers
  or change permissions to bypass a refusal.
* If the update settings are unreadable, first check for an interrupted update
  using the package recovery steps below. Once the package is verified, run
  `gl-fygc-helper preferences manual` locally to stop checks and remove a malformed
  private record. Verify status before opting back in. If ownership, permissions,
  link count or size checks fail, preserve the file for manual inspection.
* For removals with v1.1.0 or later, connect locally and use **Resume removal** if offered. Restoration
  requires a completed removal. If restoration stops, use **Retry restoration** when offered.
  Leave unexpected files alone and follow the [dashboard warning](../docs/troubleshooting.md).
  Older releases used a private journal and could offer `restore --keep-duplicates`. Do not
  use that option with v1.1.0 or later.

* An interrupted uninstall can leave a receipt beside the engine. Repeat the preview
  and confirm the same operation only after checking the cloud state. The helper
  checks the engine, package registration, remaining files and startup link again.
  If the dashboard is gone, use the CLI. If the engine or native package records are
  missing or inconsistent, stop and inspect the package manager state. Recovery can
  require reinstalling the same build. Never edit the package database by hand.

## Preparing a signed release

Use the four RemoteToHome plugin public keys for production builds. Verify their identities independently before use.

| Build variable | Public key |
|---|---|
| `FYGC_PUBLIC` | [Release](https://remotetohome.io/keys/rth-plugin-release-2026.pub) |
| `FYGC_APK_PUBLIC` | [APK](https://remotetohome.io/keys/rth-plugin-apk-2026.pub.pem) |
| `RESERVE_PUBLIC` | [Reserve release](https://remotetohome.io/keys/rth-plugin-release-reserve-2026.pub) |
| `RESERVE_APK_PUBLIC` | [Reserve APK](https://remotetohome.io/keys/rth-plugin-apk-reserve-2026.pub.pem) |

Set `SOURCE_DATE_EPOCH`
to the same value for both builds and the signing run. Start with two new
output directories and use the same reviewed source and tools.

```sh
python3 packaging/build.py --apk "$APK" --update-key "$FYGC_PUBLIC" \
    --reserve-update-key "$RESERVE_PUBLIC" --reserve-apk-public-key "$RESERVE_APK_PUBLIC" \
    --apk-public-key "$FYGC_APK_PUBLIC" --out build/first &&
python3 packaging/build.py --apk "$APK" --update-key "$FYGC_PUBLIC" \
    --reserve-update-key "$RESERVE_PUBLIC" --reserve-apk-public-key "$RESERVE_APK_PUBLIC" \
    --apk-public-key "$FYGC_APK_PUBLIC" --out build/second &&
diff -r build/first build/second
```

Stop on any difference. These APKs are unsigned. Keep the private keys on
the signing system. The operator rebuilds from the reviewed source using
the manifest builder below with `--installer`. Compare the resulting IPK
byte for byte with the candidate. Compare the APK metadata, file hashes,
permissions and lifecycle scripts using `apk adbdump --format json` on both
packages. Verify the final APK against the independently trusted FYGC APK
public key. ECDSA signatures can differ between builds. Sign the manifest
only after verifying the final package bytes.

FYGC uses usign for the release manifest and first-install script. The APK
also carries a native signature. A package feed signs its own indexes.
Adding a feed does not authorize FYGC updates or change FYGC's pinned keys.

The default local build has no release key. Its `check-update` command refuses to connect.
The dashboard shows Update FYGC only for eligible keyed installations. Clicking it checks
the latest release and installs a verified newer version in one operation. Run this before
starting a router firmware upgrade. The engine checks
for common upgrade markers and processes but cannot lock a separate vendor firmware writer.

For production v1.0.7 and later, require all four public keys in both packages.
Pass both reserve options to the build, manifest and verification programs, `--reserve-update-key` (usign) and `--reserve-apk-public-key` (P-256).
Omitting both options selects working-only compatibility mode for signer tests.
Supplying only one fails. Use `--production` for both verification steps.
It rejects working-only builds even when both options were omitted.
Set `RESERVE_PUBLIC` and `RESERVE_APK_PUBLIC` to their paths. Release verification
checks the working signatures and both embedded reserve files. Dual-key builds
accept either pinned usign key for the manifest and either
pinned APK key for native APK installation. These checks are independent.
Older versions need a working-key update before they can trust the reserve.
After replacing a key, refresh the recovery cache before upgrading firmware.
A cached release signed by a retired key may no longer verify.

The manifest builder takes `--apk` (native apk-tools), `--out` (a new directory) and
`--update-key` (the public usign key to embed). Every release also requires `--apk-sign-key`
to sign the native APK before hashing. The builder checks the APK against the public key
embedded in the IPK. FYGC uses that key only for its APK transactions.

Starting with v1.1.0, pass the working P-256 public key to `manifest.py` with
`--apk-public-key` alongside `--apk-sign-key`. This lets the builder embed
the supplied public key and pass the signing path only to `apk mkpkg --sign-key`.
An invalid or mismatched public key stops the release. Older callers can omit
`--apk-public-key` to derive the public key from the signing key as before.
The standalone `build.py` command still accepts only one of these two options.

The optional `--published` timestamp defaults to build time in Unix seconds. It is signed
and has no expiry. Use a strictly increasing timestamp for each publication. Opted-in
routers reject a publication older than the one they have cached. An old, valid release
can conceal a newer one, but cannot install over an equal or newer version.

Sign the exact `release` file separately with usign, creating `release.sig`.
Keep private keys out of the output. Publish both files alongside the matching versioned
IPK and APK only after release review. The check uses fixed GitHub release asset URLs over
HTTPS, with a generic FYGC user agent. The destination can see the source IP.
Use `vMAJOR.MINOR.PATCH` tags for the dashboard release notes link.

The usual manifest has five lines. `--firmware-warning` adds a sixth line,
`warning firmware`. The dashboard renders fixed local wording. No remote text,
URLs or code are displayed. This warning applies to all opted-in routers and
is independent of release availability. Publish a five-line release containing
the new verifier first. Earlier verifiers reject six-line manifests, so clients
that skipped that transition would need a compatible release or manual upgrade.
To clear the warning, publish without that flag and with a newer timestamp.

`check-update` downloads only the two metadata files. The dashboard or CLI update operation
downloads the appropriate package into a private temporary directory, verifies its length
and SHA-256, simulates the transaction, verifies it again and invokes the package manager.
It checks the resulting helper version and cloud state. There is no automatic reboot or
automatic rollback. Retain a private off-device settings backup before testing a new build.

### Package manager upgrades

For APK, FYGC passes the signed file followed by the bare package name to
`apk add --upgrade`. The simulation and installation both exclude repository
indexes, cached feeds and network access. The file supplies the candidate.
The final name avoids saving an APK checksum constraint in `/etc/apk/world`.
The universal installer, self-updater and offline registration check that
the bare name and expected version are present. If APK retains a checksum
pin, FYGC attempts a single offline add by name only when the simulation
lists no package changes. A failed check stops the transaction and requires
inspection of the installed version and world entry. An older updater or a
manual file install can still write a checksum pin. With the community feed
configured, follow the [OP25 feed upgrade steps](../README.md#updating-fygc)
to clear the pin before requesting an upgrade by name.

A direct package hook checks once per second. It allows ten busy package-manager
checks and twenty busy writer-lock checks, with separate budgets. Only a confirmed lock refusal
before downloading can retry. Other `refresh-cache` failures log the exit code and a reason, then stop.
The internal `refresh-cache` command can fill a missing
cache (v1.0.8 onward), refresh a verified stale pair or replace an intact older
pair whose signature no longer verifies. The worker stages and verifies all four
files in `/etc/gl-fygc-cache.pending` before clearing an outdated pair. It rechecks
package integrity and registration before and after publishing with `mv -n` into the parent directory.
If removal raced the rename, the worker discards its own published copy.
After an interruption, a later refresh or uninstall can reclaim the private
staging directory. Unexpected contents prevent cleanup. The SSH installer refuses
any existing staging path before installation. FYGC budgets 24 KiB for rounding
and metadata and checks the 1 MiB free-space reserve again after staging.
The SSH installer and managed updater handle caching themselves. The hook skips
the worker when it confirms the parent’s lock and writes the installation receipt.
The worker uses the FYGC writer lock and the same installation and state
checks as an update. It requests only the installed tag, verifies both
formats and preserves the update mode. The [v1.2.0 repair](#recovering-an-interrupted-fygc-update)
can clear a verified installation warning before the download.
This [one-time download](../docs/offline-registration.md#fygc-integration)
also applies in Manual mode.

### APK pin recovery

If the first installer reports **APK registration pinned**, the package is
already installed. The dashboard reload and offline cache setup are still
pending. Keep the existing SSH session open. Check the installed version
with `apk --no-network list --installed gl-fygc-helper` and inspect
`grep '^gl-fygc-helper' /etc/apk/world`. Continue only if the version is the
one you selected, the only matching entry starts with `gl-fygc-helper><Q`
and `gl-fygc-helper verify-package` succeeds.

Simulate the offline change first.

```sh
apk --no-network --no-cache --repositories-file /dev/null --simulate add gl-fygc-helper
```

Proceed only if the output is a single OK summary with no package actions.
If APK proposes any change to installed packages, stop and keep the output
for support. Otherwise run the following commands.

```sh
apk --no-network --no-cache --repositories-file /dev/null add gl-fygc-helper &&
grep -qx gl-fygc-helper /etc/apk/world &&
gl-fygc-helper verify-package &&
nginx -t && nginx -s reload
```

If any step fails, stop. After success, reload the dashboard and select
**Update FYGC** to populate the recovery cache. Check the installed version
and confirm the cache warning clears.

### Universal first installation

For router installation, follow [First installation](../README.md#first-installation).
The following steps cover release preparation and verification by maintainers.

Pass `--installer` to `packaging/manifest.py` with the required arguments above. The output
includes `install-gl-fygc-helper.sh` for both package managers and a matching `.sha256` file.
The installer embeds the verifier, public keys, version and engine hash from that build.
The release manifest covers only the packages.

On the offline signing machine, first check the five files before detached signing.
Use the independently trusted public keys, the approved source epoch and publication
time, and the same warning selection as the build. For a release without a warning, run

```sh
python3 -B packaging/verify-release.py --production "$OUT" --apk "$APK" --usign "$USIGN" \
    --reserve-update-key "$RESERVE_PUBLIC" --reserve-apk-public-key "$RESERVE_APK_PUBLIC" \
    --update-key "$FYGC_PUBLIC" --apk-public-key "$FYGC_APK_PUBLIC" \
    --epoch "$SOURCE_DATE_EPOCH" --published "$PUBLISHED" --before-usign
```

This step prints the digests of the manifest and installer. It does not verify detached
signatures. Stop on any mismatch. Keep the default usign signature comments. The final
check rejects custom comments because the signature does not protect their contents.

Review the installer and sign its exact bytes separately
from the release manifest. From the output directory, with `FYGC_SECRET` set to the path
of the usign secret key outside that directory, run

```sh
"$USIGN" -S -s "$FYGC_SECRET" -m release &&
"$USIGN" -S -s "$FYGC_SECRET" -m install-gl-fygc-helper.sh
```

From the reviewed checkout, verify the completed directory against all four
public keys and the approved timestamps. Use the same source epoch and pass
`--firmware-warning` only if the warning was approved for this publication.

```sh
python3 -B packaging/verify-release.py --production "$OUT" --apk "$APK" --usign "$USIGN" \
    --reserve-update-key "$RESERVE_PUBLIC" --reserve-apk-public-key "$RESERVE_APK_PUBLIC" \
    --update-key "$FYGC_PUBLIC" --apk-public-key "$FYGC_APK_PUBLIC" \
    --epoch "$SOURCE_DATE_EPOCH" --published "$PUBLISHED"
```

This checks both detached signatures, rebuilds the IPK with the supplied public
keys, verifies the native APK signature and compares the APK metadata and
file hashes. It reconstructs the manifest, installer and checksum. Stop if
verification fails. Verify the downloaded bytes again before announcing a release.

Stage all seven files together in a draft release. Include the installer,
`install-gl-fygc-helper.sh.sig` and the checksum file with the four package
and metadata files. The updater expects a complete stable release at the
latest-release URL. If a key is suspected compromised, suspend releases,
warn users through an independent channel and establish fresh trust outside
the updater before resuming signing.

Provide the trusted RemoteToHome plugin usign public key, intended version and installer checksum through an
independently authenticated channel. A checksum obtained with a substituted script could
also have been replaced. A valid signature alone does not establish freshness.

Before first installation, create a private directory on the router with
`mkdir -m 700 /tmp/fygc-install`. If it already exists, stop and inspect it.
Transfer the script and signature over SSH into that directory and run
`cd /tmp/fygc-install` on the router.
Obtain [rth-plugin-release-2026.pub](https://remotetohome.io/keys/rth-plugin-release-2026.pub) independently as above. Stop if the key or intended version cannot be confirmed.
Check the script against the independent checksum and use the router's trusted usign binary
to verify the signature before executing any part of the script. With all three files and the
independent checksum file in that directory, first confirm that the checksum
file contains only the trusted SHA-256, two spaces and the filename
`install-gl-fygc-helper.sh`. Then run

```sh
sha256sum -c install-gl-fygc-helper.sh.sha256 &&
usign -V -p rth-plugin-release-2026.pub -m install-gl-fygc-helper.sh &&
sh install-gl-fygc-helper.sh
```

Never pipe a download into a shell. On a stock GL dashboard the script uses the current stable release
endpoint and requires a matching version. It checks both packages before
installing one, then checks native registration and the installed files.
It leaves GoodCloud installed and does not change the update preference.
Existing installations and recovery records require separate review.
If caching fails after installation, check the installed state before
attempting recovery. Repeating a first install will refuse existing files.
See [Check recovery readiness](../docs/offline-registration.md#check-recovery-readiness)
for a local retry using the signed package pair.

For managed transactions, the package script returns the expected helper digest to
the installer holding the writer lock. The installer verifies the replacement and
checks nginx before requesting a reload. If validation fails, the installer invokes
the verified helper's dashboard guard under that same lock. The guard can set aside
only the known FYGC configuration on safe directory paths. A missing or untrusted
engine requires manual review. Direct package installs handle validation in the hook.
A direct installation can succeed with the dashboard disabled when the guard returns 10.
The package hooks, installer, updater and deletion command validate the configuration
and skip reload if nginx is stopped. They leave startup to GL. During unregistered
deletion, FYGC validates the dashboard change and reloads a running nginx before
stopping update checks or clearing the offline cache. If either check fails, FYGC
keeps the update preferences and cache, restores an active include it moved during
that attempt and leaves any quarantined include in place for retry.
The startup hook never starts nginx.

Run `python3 tests/managed-hook.py APK USIGN OPKG` with native tools to test
APK and IPK upgrade hooks with scripts enabled in networkless namespaces.
The suite simulates nginx and downloads. All three tool paths are required.
It builds the previous package from the local v1.0.8 Git tag. For the separate
install-update suite, set `FYGC_TEST_LEGACY=1.0.8` or `FYGC_TEST_LEGACY=1.0.7`
or `FYGC_TEST_LEGACY=1.0.6` for the earlier single-key updater. In a separate
run, set `FYGC_TEST_CACHE_ONLY=1` to test offline cache handling and local
registration while a saved startup script requires review. The migration
suite reads tagged engines to generate real interrupted journals. Run
`tests/rtty-migration.sh` with the same sandbox and shells for the Flint 3 transition.
It checks both direct hooks with working, promoted and mixed signers. Run `tests/router-lint.sh` on the target to check the lock handoff primitives.

Run `tests/installer.py APK USIGN OPKG` with absolute paths to native tools in
a networkless bwrap PID namespace with a private /tmp. The test redirects
downloads and device paths, exercises both native package managers with
offline roots and checks the input pair at the cache handoff. The updater
integration suite exercises the actual cache writer and registration logic.

### Offline package registration

After installing a newer version, FYGC tries to download the companion package
format for local recovery. The four retained files allow a same-version install
after Keep Settings drops the package record. See the [installer contract and
boot behavior](../docs/offline-registration.md). Local registration recovery
is independent of daily update checks. Verify on hardware before release.

### Optional daily checks

Use `gl-fygc-helper preferences notify`, `gl-fygc-helper preferences automatic` or
`gl-fygc-helper preferences manual`. The administrator RPC accepts only these fixed
choices. The dashboard reads the cached result. Manual normally has no preference file and never schedules online checks.

The opt-in and last successful signed check share a private, atomically replaced
`/etc/gl-fygc-updates` file outside the recovery journal. Keep Settings includes it
when present. Once the boot removal check and any bounded retries finish, the S11
hook starts a background registration attempt for the dedicated `fygc-updates`
procd service. If procd is unavailable or another writer owns the lock,
registration retries after 2, 5, 10, 20 and 30 seconds. Each attempt checks
the opt-in under the writer lock. After a two-minute delay, the worker checks locally each hour whether a day
has passed. A download failure backs off for a day. A busy writer or pending upgrade
defers the check. Notify downloads metadata only and skips the uninstall simulation. Package
integrity, writer locking, stable removal phase and upgrade checks still apply. Automatic uses the same signed
package, native package manager simulation and post-install checks as the button.
Neither mode edits shared cron files. Switching to Manual or deleting through
FYGC checks that procd has dropped the service and clears the preference. Direct
package removal has a separate post-removal hook that clears a recognized private
opt-in preference and requests worker shutdown if the engine is gone. A repair marker
in any mode is retained as evidence of an interrupted update and blocks a fresh install.
If the engine is already gone, preserve the marker and request help before reinstalling. This fallback
depends on the package manager running its scripts. Use the dashboard or CLI purge
for verified cleanup.

All modes record a repair flag before invoking the package manager. Manual
uses the preference file only for the transaction and removes it after a
verified install. The flag cannot authorize a background check. If completion
is uncertain, retries and dashboard writes stop across browser sessions. Verify the installation using the procedure
below before clearing the flag with `gl-fygc-helper preferences manual` and opting
back in. Changing modes does not repair a damaged installation.

## Recovering an interrupted FYGC update

On opkg, an update to v1.2.0 could register FYGC without installing its four
repository setup files. Installing the corrected v1.2.1 IPK directly over the
failed update lets the post-install worker check for this case. It requires the
v1.2.0 release's repair record and an exact match between the quarantined nginx
file and the verified active copy. It checks package ownership, version, cloud
state and nginx before removing the duplicate and clearing the warning. The
same checks run on an explicit `refresh-cache`. This repair works even if the
subsequent download fails. Check the cache separately before upgrading firmware.

If FYGC-304 remains, leave the files in place and follow the checks below.

If the update stopped before installation, check release access, temporary space and package
manager availability. Wait for any firmware upgrade to finish. If restore cleanup is pending,
preserve the recovery data and review the interrupted operations section above.

For a package integrity warning, a lost reply or an unconfirmed installation:

1. Keep the backup and recovery journal. Do not repeat **Update FYGC**, use **Delete plugin**
   or start a firmware upgrade. Wait for any active operation to finish.
2. Check the engine version and cloud state with `gl-fygc-helper status`. Compare with the
   package manager's installed version and run `gl-fygc-helper verify-package`. A version
   number alone cannot confirm a complete install. If the version is missing or ambiguous,
   stop and ask the maintainer for help. Report the versions, state and error only. Keep
   configuration files, journals and backups private.
3. If files need repair, obtain the exact same build's package, `release` and `release.sig`
   from the project's official release for that version. Verify the manifest signature with
   the independently trusted RemoteToHome plugin usign public key. Match the signed version, package type,
   byte count and SHA-256 against the downloaded file. Stop if any check fails.
4. For a registered IPK, have the administrator check the local opkg reinstall option and
   preview the transaction before a manual same-version reinstall with `--force-reinstall`.
   For APK or missing registration, request a target-specific procedure from the maintainer.
   Never bypass signature checks, add a global trust key or edit the package database.
5. Recheck the package files, registration, version and original cloud state. For removed
   systems also run `gl-fygc-helper verify`. Check `nginx -t` before reloading the dashboard.
   If any result is unexpected, stop and report it.

### OP25 recovery after a failed APK script

On the MT3000 running 4.11.2-op25 beta1 with APK 3.0.5, a failed post-upgrade
script left FYGC marked broken. Even after the files and nginx configuration
passed verification, APK printed a plausible transaction and returned an error
for both simulated removal and simulated upgrade. FYGC refused the update.
Clearing the FYGC update preference does not repair APK registration.

In this controlled test, the administrator verified the cause of the failed
script and installed a newer signed FYGC APK from a local file with networking
disabled and a temporary key directory. The replacement passed its post-upgrade
script. APK then returned success for simulated removal and FYGC could update
again. This covers a known script failure on that build. For other failures,
preserve the evidence and request help before attempting a repair.
