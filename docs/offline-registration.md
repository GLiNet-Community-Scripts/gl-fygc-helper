# Offline package registration after Keep Settings

A firmware upgrade can preserve a plug-in's files and discard its entry in the
native package database. The plug-in can still work while it is missing from
the package list. This design uses a local same-version installation to restore
that entry. FYGC is the first implementation. Each plug-in needs its own keys,
cache directory, file checks, state checks and uninstall hooks.

## Shared contract

1. Publish an IPK and an APK for the same stable version. Bind both lengths
   and SHA-256 hashes in one signed release manifest. Verify against a pinned
   public key. Keep the APK signing key scoped to the installation transaction.
   Never replace a published pair in place. Assign a new version to every rebuild,
   including a signing-key change. The cache check compares the signed version
   with the installed version. It cannot distinguish two builds with the same number.
2. Have the installer retain the signed manifest, signature and both packages
   outside the managed package files. The cache belongs to the plug-in. Include
   it in the native Keep Settings list. Keep code, preferences and recovery
   data independently verifiable. Never save or restore the package database.
3. After startup, check the current package manager and registration. An
   existing registration ends the check. An ambiguous manager, incomplete
   installation, active upgrade, conflicting operation or invalid recovery
   record must prevent installation.
4. Verify the selected local package against the trusted manifest and require
   the exact installed version. Use the native package manager's simulation
   and local install. Verify the new registration, payload and original state.
   Never fetch a replacement as part of registration. Respect an administrator's update
   choice independently of this repair.
5. Remove the cache on deletion, including when the package manager already
   lost its record. A cache by itself must never start an installation.

## FYGC integration

The [universal installer](../packaging/README.md#universal-first-installation)
selects the native format from the package database layout. It verifies both
formats, installs the native package, checks registration and calls
`gl-fygc-helper cache-release` from a private, root-owned 0700 staging
directory containing these four files. The command takes no arguments and
reads its working directory.

| Local name | Input |
| --- | --- |
| `release` | Stable manifest |
| `release.sig` | Detached usign signature |
| `payload.ipk` | IPK named by the release version |
| `payload.apk` | APK named by the release version |

This command does not contact a server. A direct package install supplies only one
format. Starting with v1.0.8, its install hook can fetch the pair as described
below. A successful version update also tries to fetch the companion format
and refresh the pair. Notification checks only fetch metadata.

The version that starts a managed upgrade determines how FYGC downloads the
companion package.

- **From 1.0.0 through 1.0.6**, FYGC tries once using the latest release.
  This includes the upgrade from 1.0.6 to 1.0.7.
- **From 1.0.7 or later**, FYGC uses the exact release tag of the version
  just installed. If the download fails and the new verifier cannot authenticate
  an intact older cache, FYGC retries once using that same tag. A missing cache
  or a still-trusted older cache does not trigger a retry.

The cache is optional. FYGC logs a failed refresh without marking a successful
installation as failed.

A direct package install or upgrade (gl-open-repo, LuCI, `opkg install` or `apk add`) can trigger
one background download attempt in **every mode, including Manual**.

- Starting with v1.0.8, a missing cache directory qualifies, including on first install.
  An existing empty directory counts as incomplete. FYGC leaves it alone.
- A verified cache for a different release qualifies for refresh. Starting with
  v1.0.7, an intact older pair whose signature no longer verifies after a key change
  can also trigger a fresh download. Both files must still match the recorded sizes
  and hashes. FYGC never installs from that unverified cache.
- A current cache needs no download. Incomplete or unsafe caches do not qualify.

Once the package manager finishes, FYGC checks registration and installation integrity.
It requires a verified stock or FYGC-removed state. Partial removal blocks the download.
Starting with v1.0.9, FYGC can fill a missing cache during a recovery review
if it verifies the completed removal and package registration. It cannot replace
a stale cache during review. A [pending recovery file](troubleshooting.md#pending-checkpoint)
blocks both cache repair and registration repair.
It requests the manifest, signature, IPK and APK from the installed version’s GitHub tag.
GitHub and its download providers can see the version and public source IP. The worker
verifies both packages before saving them. It never installs software, changes the
update mode or records an update check. A busy router or failed download can leave the
cache unavailable. Before downloading, the worker can wait for a short dashboard
operation to finish. There is no scheduled retry or download during boot registration.
The FYGC SSH installer downloads both formats itself and skips this background attempt.

The system log records a short reason when a background refresh fails.
For example, `partial` means removal is incomplete, `space` means FYGC could
not confirm enough free space, and `native` means the download or verification
failed for the manifest, its signature or the router’s package. The reason
`companion` indicates failure while fetching or verifying the other package. A skipped `invalid-cache`
means FYGC left an existing cache untouched. The reason `none` means no target
packages were found, `uninstalling` indicates a pending uninstall and `lock`
means the worker could not verify its lock. With `unconfirmed`, the files were
saved but FYGC could not confirm the installation afterward. Check status
again once package operations have finished.

If the warning remains, [check recovery readiness](#check-recovery-readiness)
before updating FYGC or upgrading firmware.

FYGC uses `/etc/gl-fygc-cache/` with private files. It checks for space for
both packages plus a 1 MiB reserve before replacement. Starting with v1.0.8,
FYGC stages and verifies both packages in a private sibling directory before
clearing the previous cache and renaming the staged directory. An interruption
between clearing and renaming can still leave no usable cache. Signature, exact version, size and digest are always checked
again before installation. If space drops below the reserve, repair stops.
If only the empty staging directory remains after a successful rename, FYGC
logs the cleanup delay and retries cleanup on the next cache write.

The early removal hook does not wait for package recovery. If the signature
exists, a background process waits 120 seconds before invoking
`gl-fygc-helper register-local`. It can retry a busy check after 30 and 60
seconds. Recovery waits for nginx and avoids active package managers. It
shares the writer lock, maintenance checks and interrupted installation
marker with the updater. An installation error requires review. See the
[package recovery procedure](../packaging/README.md#recovering-an-interrupted-fygc-update).

### Check recovery readiness

Before upgrading firmware, run `gl-fygc-helper status` while FYGC is idle. On a signed
installation, `cache ready` means both packages match the signed manifest for the installed
version. It does not predict compatibility with future firmware. An older or different
signed pair reports `stale`. A missing directory reports `missing`, and an incomplete,
unsafe or unverifiable pair reports `invalid`. Check `registration` separately. A record in
the native database does not guarantee that the GL Plug-ins catalog lists FYGC.
If status reports `registration broken`, stop before updating or deleting FYGC.
FYGC found duplicate records, an incomplete or unrecognized opkg installation status,
or an APK error flag for files, scripts or extended attributes. You can still stop daily
checks. See [package recovery](../packaging/README.md#recovering-an-interrupted-fygc-update).

- If registration is missing or broken, follow [FYGC-306](troubleshooting.md#fygc-306)
  first, even if the dashboard suggests **Update FYGC**.
- If the cache is `invalid`, stop and follow [FYGC-305](troubleshooting.md#fygc-305).
- If registration is present and the only issue is a `missing` or `stale` cache,
  select **Update FYGC** if offered (v1.0.1 or later). This can install a newer stable release.
  If FYGC is already current, it downloads and verifies both packages without changing
  GoodCloud. Scheduled checks skip this repair.

Postpone firmware upgrades until `gl-fygc-helper status` reports both
`registration present` and `cache ready`.
If the warning persists, follow the [troubleshooting guide](troubleshooting.md).

For v1.0.0 or a manual offline refresh, obtain the exact installed release and its detached manifest
signature from a trusted source. In a new private root-owned directory with mode 0700,
use the four local names in the table above. Run `gl-fygc-helper cache-release` there and
check status again. If the command refuses, resolve any partial installation, permission
or recovery problem first. Keep your backups and avoid overwriting the installed files.

If registration is still absent after the startup retries, review the system log. After
resolving the cause, run `gl-fygc-helper register-local` and check status again. This
retries local registration without rebooting. Confirm that status reports
`registration present` before updating. APK can keep the old configuration and
write a separate `.apk-new` file if ownership is missing, so FYGC blocks online
installation of a newer APK until registration returns. If the matching signed
cache is unavailable, seek support before reinstalling. Opted-in update checks
can separately contact GitHub after startup.

### Conflicting settings after migration

Starting with v1.1.0, a completed removal uses the current firmware for restoration.
The signed installer cache is separate from the removal marker. Reapplying removal
or restoring GoodCloud discards verified older settings. If you need those settings,
restore them with your earlier FYGC version before upgrading.

**Through v1.0.9** — The new firmware can generate a second configuration while FYGC retains the
original. For a completed removal with a verified journal, offline registration
can proceed if all recovery sources are accounted for and no recovery file is pending. FYGC checks the full
archive, including the duplicate files, modes and hashes. The cache must still
match the installed version. This exception applies only when native
registration is absent. It does not authorize a remote update or deletion.

The manual MT3000 switch from stable 4.11.4 to 4.11.2-op25 beta1 is a separate
compatibility test. A reinstall within either branch can also lose registration.
The branch switch can retire the old GoodPAS switch action. FYGC checks
the exact file record, its absence from both filesystems, matching live and ROM
`aw-s2s` package lists and the retained mptun service and configuration records.
Unknown missing sources still block registration. A duplicate configuration
remains available for [explicit recovery](../README.md) even after the package
manager reports FYGC installed.

## Verification before rollout to other plug-ins

Test stock and removed states, manual and opted-in preferences, both package
formats, a firmware change between managers, repeated boot and both deletion
paths. Confirm native registration and ownership in addition to served UI.
Verify that registration makes no network requests and that a missing, corrupt, stale or
unsafe cache cannot authorize an installation. Test the plug-in's own settings
and service behavior through its native installation hooks. A VPN plug-in
must separately verify routing and traffic protection across this operation.
