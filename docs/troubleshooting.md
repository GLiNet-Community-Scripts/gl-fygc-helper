# FYGC troubleshooting

Select the code in FYGC Helper to open its explanation. Connect locally before changing cloud services. If a change might still be running, wait and select **Check status** before repeating it.

For help from RemoteToHome, open **Need help with FYGC?**, review the details and use [FYGC issues on GitHub](https://github.com/RemoteToHome-io/gl-fygc-helper/issues). Include what you selected and any recent firmware changes. GitHub issues are public. Keep passwords, keys, configuration files and recovery archives private. FYGC does not submit reports automatically.

## FYGC-101

**GoodCloud state needs review**

FYGC found a mix of installed and missing cloud components. Keep your recovery files. Select **Check status**. If no recovery option appears, run `gl-fygc-helper status` over SSH and ask the FYGC maintainers to review the result before reinstalling.

## FYGC-102

**GoodCloud removal did not finish**

Removal started but FYGC has no record of it finishing. Some services may still be present. From a local connection, choose **Resume removal** to finish or **Restore GoodCloud** to put the saved files back. FYGC only offers actions it can verify. If neither appears, keep the backup and follow [interrupted operations](../packaging/README.md#interrupted-operations).

## FYGC-103

**GoodCloud restoration did not finish**

FYGC started restoring cloud files but could not confirm completion. Use **Retry restoration** if offered, then check remote access settings. Otherwise keep the recovery files and follow [interrupted operations](../packaging/README.md#interrupted-operations) before changing firmware.

## FYGC-104

**Files for review**

FYGC verified removal of the other components and left the listed files in place. Compare their SHA-256 values with trusted firmware for your model. A mismatch can come from an older installation or another modification. It does not establish malware. Avoid running unknown files.

## FYGC-105

**Unrecognized program running**

FYGC detected an active program at `/usr/bin/mptun`. Stopping it can disconnect a tunnel. Connect locally first. **Stop program** leaves the file and future startup unchanged. **Stop and disable startup** also backs up the verified startup link information under `/etc/gl-fygc-disabled/` and removes that link. Other mechanisms may restart the program. If the service stopped but its startup link remains, **Finish disabling startup** can remove the link after checking it against FYGC’s backup. These options may be unavailable on your firmware if FYGC cannot verify the service or link. Record the path and checksum for review.

## FYGC-106

**Unrecognized startup or shutdown link**

A startup or shutdown link points to an unrecognized service. A link alone does not show that the program is running. If FYGC previously stopped the program and the link still matches its backup, **Finish disabling startup** removes just that link. Keep the files for review. Avoid running the linked script to test it. Share the paths and checksums with the FYGC maintainers.

## FYGC-107

**AstroWarp schedule needs review**

FYGC could not verify the AstroWarp scan schedule. Leave the scheduled tasks intact. Check status and record the previous and current firmware versions. If this persists, ask the FYGC maintainers to review the schedule. Do not clear the router’s scheduler.

If the original task remains and **Remove GoodCloud** is unavailable, or FYGC refuses a backup from an earlier firmware version, leave both the task and `/etc/gl-fygc-scan/` intact. A `.part` file can indicate an interrupted copy. Do not rename it or run it. Tell the FYGC maintainers which firmware versions were involved and whether the dashboard reports a retained backup. Keep the backup contents private.

## FYGC-108

**AstroWarp scheduled task detected**

FYGC found an unrecognized `aw_arp_scan` outside the current firmware and package lists. **Cancel** leaves it alone. **Disable task and continue** saves a private copy under `/etc/gl-fygc-scan/`, disables future scheduled runs and continues removal. A run already in progress may finish. Restoring GoodCloud will not reactivate this job. Deleting FYGC leaves the backup in place.

## FYGC-109

**Restore needs your confirmation**

The restore plan changed and now needs a private archive. No files were restored by this request. Check status and review the new confirmation before continuing.

## FYGC-110

**Recovery files need review**

FYGC cannot use the saved recovery files automatically. Keep them private. Preview `gl-fygc-helper restore --dry-run` over SSH. If the plan is unclear, ask for help before restoring or deleting anything.

## FYGC-111

**FYGC stopped the requested change**

A safety check blocked the requested change. Check status first. Review the relevant command-line preview in [Changing the setting](../README.md#changing-the-setting). Keep the recovery files in place.

## FYGC-112

**Cloud binding or mesh needs review**

The router has a cloud binding or active mesh. Removing cloud services may disconnect devices. Connect locally and preview `gl-fygc-helper remove --yes --dry-run`. Keep `--dry-run` in the command.

## FYGC-113

**Prepare permissions first**

The router allows group writes to `/etc`. Review the permissions prompt. Preparing the directory restricts writes to its owner and leaves child permissions alone. Removal requires a separate confirmation.

## FYGC-114

**Router state changed**

The current state no longer matches the confirmation. Check status and review the new choices. A previously offered action may disappear if the files or service changed.

## FYGC-115

**FYGC could not confirm the result**

The final check did not confirm the expected result. Check status before retrying. If the state is unclear, keep your backup and run `gl-fygc-helper status` over SSH.

## FYGC-116

**No supported cloud packages found**

FYGC did not identify supported cloud packages. Check the router model, firmware and package registration. A missing package list alone cannot confirm removal.

## FYGC-117

**Unrecognized executable found**

FYGC found a file outside its recognized set. Save the path and SHA-256 for comparison with trusted firmware. FYGC leaves the file in place. Check whether a running program or startup link is also reported.

## FYGC-118

**Private recovery files retained**

FYGC found a private archive under `/etc/gl-fygc-conflicts/`. It may contain credentials. Keep it secure and out of public reports. Deleting FYGC leaves this archive in place.

## FYGC-119

**Scan disabled, removal unconfirmed**

FYGC disabled the AstroWarp scan and saved a private copy under `/etc/gl-fygc-scan/`. It could not confirm that GoodCloud removal finished. Select **Check status**. If offered, resume removal or restore GoodCloud. Restoring GoodCloud leaves the scan disabled.

## FYGC-201

**FYGC is busy**

Another operation holds the router lock. Let it finish, then select **Check status**. Leave lock files alone.

## FYGC-202

**Sign in as administrator**

Your session could not authorize the request. Sign in again as the router administrator and check status.

## FYGC-203

**No complete response from the router**

The dashboard did not receive a complete reply. Recovery checks can take longer on some routers. Check the local connection and sign in again if needed. Select **Check status** to read the current state.

## FYGC-204

**Waiting for confirmation**

The dashboard lost confirmation of a change. The router may still be working. Wait, then select **Check status** if needed. A status check never repeats the change.

## FYGC-205

**Service status could not be verified**

FYGC could not verify which services are active. Wait for the router to settle and check status again. Keep your recovery files if the warning persists.

## FYGC-206

**Could not check services before making changes**

FYGC could not check service activity before starting this operation. Wait for startup or other operations to finish and check status before retrying.

## FYGC-207

**FYGC could not complete the request**

The helper returned an error without a more specific result. Check status. If it repeats, run `gl-fygc-helper status` over SSH and record the last action.

## FYGC-208

**Dashboard request rejected**

The router rejected the dashboard request. Reload the admin page. Check that the dashboard and installed helper versions match before retrying.

## FYGC-209

**Action unavailable on this version**

The installed helper cannot perform this action. Reload the admin page and check the installed version and available options.

## FYGC-301

**Update settings need review**

FYGC could not validate its update settings. Keep your backup and check the installed package before following the [update settings instructions](../README.md#updating-fygc).

## FYGC-302

**Update checks did not pass**

An update check failed before installation. Check internet access, free space and package manager availability. Retry once those checks pass. Keep signature verification enabled.

## FYGC-303

**Update result unknown**

The dashboard did not receive a confirmed update result. Wait for the update to finish, then run `gl-fygc-helper status` over SSH. Follow [update recovery](../packaging/README.md#recovering-an-interrupted-fygc-update) before repeating the update.

## FYGC-304

**FYGC installation needs repair**

FYGC flagged a package repair. Keep your backup and avoid **Update FYGC** and **Delete plugin**. Check the installed version and follow [update recovery](../packaging/README.md#recovering-an-interrupted-fygc-update).

## FYGC-305

**Offline recovery files need attention**

The offline installer files are missing, outdated or could not be verified. [Check recovery readiness](offline-registration.md#check-recovery-readiness) before upgrading firmware.

## FYGC-306

**Package registration needs attention**

The package manager registration needs attention. Keep your recovery files and follow [offline registration](offline-registration.md) before attempting a fresh installation.

## FYGC-307

**Update stopped before installation**

FYGC refused the update before installation. Check status and the installed package. Review [update recovery](../packaging/README.md#recovering-an-interrupted-fygc-update) if the refusal persists.

