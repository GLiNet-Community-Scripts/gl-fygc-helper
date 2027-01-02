# FYGC troubleshooting

Select the **Troubleshooting** link next to your error code in FYGC Helper to jump to the matching code below.
If you see **Manage GoodCloud**, select it to open the full controls. Connect to the router by Wi-Fi or Ethernet
before changing cloud services. **Check status** reads the current state without repeating an action.

You can also [get step-by-step help with ChatGPT or Claude](troubleshooting.md#step-by-step-help-with-chatgpt-or-claude).

## Getting help from RemoteToHome

For help from the FYGC maintainers, use the [GitHub support form][report].
A GitHub issue is a public support request. You can submit one without using SSH.

1. In FYGC Helper, expand **Need help with FYGC?** and select **Copy diagnostic details** if available.
   If you see **Copy manually**, select and copy the text in the box. If you cannot open FYGC, skip this step.
2. [Open the support form][report] and sign in to GitHub or create a free account.
   If you see a list of forms, choose **FYGC Helper support**.
3. Enter a short title, router model, firmware version, FYGC version and error code.
   Describe what happened and paste the reviewed text into **Dashboard details**.
4. Remove any private information, check the privacy box and submit the issue. Return to that page for replies.

Never post passwords, keys, configuration files or recovery archives. Nothing is sent automatically.

[report]: https://github.com/RemoteToHome-io/gl-fygc-helper/issues/new?template=fygc-help.yml

## Step-by-step help with ChatGPT or Claude

This is optional. Copy the prompt below into a new chat. Add your error code, what you were
trying to do and the buttons you see. If the assistant cannot open this guide, paste just the
section for your code. Leave out passwords, keys, network addresses, serial numbers and backups.

<details>
<summary>Show the prompt</summary>

```text
Help me use FYGC Helper in my GL.iNet router’s admin panel.
I want to use the dashboard only. Please guide me one step at a time.

Use the section for my exact error code in the FYGC troubleshooting guide.
https://github.com/RemoteToHome-io/gl-fygc-helper/blob/main/docs/troubleshooting.md
If you cannot read it, ask me to paste that section. Ask for my code,
goal, message and visible buttons if I left anything out.

Explain in plain language what FYGC confirmed and what is still unknown.
Tell me what to click and what to expect, then wait for my reply.
If I have a choice, explain what each option changes before I confirm.
If a button is missing or the code changes, stop and check the guide again.
Do not assume removal, restoration or an update succeeded.

Do not run commands, change my router, suggest workarounds or ask for secrets.
If the guide says to get help or there is no documented next step, stop.
Help me draft a public report for the FYGC maintainers using the form below.
Ask for the model, firmware and FYGC version if known. Include the error code,
what I tried and what happened. Leave out personal details. I will submit it.
https://github.com/RemoteToHome-io/gl-fygc-helper/issues/new?template=fygc-help.yml
```

</details>

For example, “I was removing GoodCloud. I see FYGC-102 and only **Check status**.
I still want to remove GoodCloud. What should I do first?”

If the advice conflicts with the dashboard or this guide, pause and [ask the FYGC maintainers][report].

## Restoring startup defaults

If you want GoodCloud to stay removed, cancel the restore. You don't need
to add startup links. If a command-line restore stopped, see [FYGC-103](#fygc-103).

**v1.1.0 and later** use the current firmware’s verified startup links when available. Remote access
stays off. If FYGC cannot verify the links, leave it installed and [ask for help][report].

**v1.0.9 only** — If the dashboard says both startup links are missing, **Restore GoodCloud**
puts the files back without setting GoodCloud and Site-to-Site to start at boot.
FYGC cannot tell whether you previously disabled either service.

To use both firmware defaults instead, cancel and [open a GitHub issue][report].
Mention the missing startup links and your firmware version. You don't need
to use SSH or recreate links yourself.

## Pending checkpoint

FYGC found a temporary recovery file. An interrupted change can leave one
behind. Automatic removal may have stopped, and GoodCloud may be back after
a firmware upgrade. Leave FYGC installed and postpone further upgrades.
Do not delete files or change permissions yourself.

While this file is pending, FYGC blocks updates, turning on daily checks,
offline cache repair and package registration repair. Existing Notify checks
can still contact GitHub. To switch to Manual, select **Stop daily checks**
when offered or use `gl-fygc-helper preferences manual` over SSH.

After resolving this warning, select **Check status**. If [FYGC-306](#fygc-306)
remains on an APK router, registration can retry at the next reboot if the
offline installer is ready.

If you also see [FYGC-120](#fygc-120), follow that guide first and check
status again. If another warning appears, GoodCloud files are present again
or FYGC cannot confirm their status, [ask for help][report]. Include the
warnings and your firmware versions before and after the upgrade. File
presence alone does not mean remote access is enabled.

Only continue if FYGC says GoodCloud files appear to be removed and there
are no other warnings. If you are uncomfortable using SSH, [ask for help][report].
Otherwise connect locally and preview with `gl-fygc-helper remove --yes --dry-run`. Only if the
preview says `WOULD discard unpublished checkpoint`, reports a clean verification
and shows no refusals, run `gl-fygc-helper remove --yes`. Then select **Check status**.
Otherwise [open a GitHub issue][report] with the warnings you see.

## FYGC-101

**GoodCloud state needs review**

FYGC could not confirm whether all cloud components are installed or removed. This can happen after
an interrupted change or a firmware upgrade.

1. Select **Check status**.
2. If FYGC offers a recovery action, review it and follow the on-screen instructions.
3. If the warning remains and no recovery action appears, [submit a GitHub issue to the FYGC maintainers][report].
   [How to submit a report](troubleshooting.md#getting-help-from-remotetohome)

Leave FYGC installed. Uninstalling or reinstalling it could interfere with recovery.

## FYGC-102

**GoodCloud removal did not finish**

For new removals using firmware defaults (v1.1.0 and later), select **Resume removal**
if offered. You must finish removal before you can restore disabled defaults.
FYGC may resume removal at startup. Only earlier versions can offer
**Restore GoodCloud** during removal.

Some cloud services may still be installed. If FYGC names the network interface
`wg1` or `mptun0`, another service may be using it. Do not delete or rename it.
Wait a moment and select **Check status**. If **Resume removal** is still missing,
[open a GitHub issue][report] and include the interface name.

Before using a recovery button, connect directly to the router by Wi-Fi or Ethernet.

- **Resume removal** continues removing GoodCloud.
- **On v1.0.x**, **Restore GoodCloud** puts the saved components back and stops automatic removal.
  A separately disabled AstroWarp scan stays disabled.

Review the confirmation before proceeding. If a different FYGC version started the
removal, the dashboard cannot safely offer either button. [Open a GitHub issue][report] and include
the **Recorded FYGC** version from the dashboard details and your previous firmware version if known. Do not uninstall or move any files.

Otherwise, if neither option appears, select **Check status**.
If still blocked, [open a GitHub issue][report]. Leave FYGC installed and postpone firmware upgrades
until recovery finishes. An unfinished removal from v1.0.6 may lack a verified
record of the old startup files. If the firmware dropped the remote terminal
script, you may need help finishing removal before you can restore.

## FYGC-103

**GoodCloud restoration did not finish**

Some cloud components may still be missing. Connect by Wi-Fi or Ethernet and select **Retry restoration** if
offered. After restoration, review remote access settings before enabling any services.

If a different FYGC version started the restoration, the dashboard cannot safely
retry it. Leave FYGC installed and [open a GitHub issue][report] with the **Recorded FYGC**
version from the dashboard details. If no button appears, select **Check status**.

**v1.0.9 only** — If you chose firmware startup defaults over SSH, stay connected locally.

- **Stopped before saving your choice** and want GoodCloud to stay removed?
  Follow [Pending checkpoint](#pending-checkpoint).
- **Want to finish restoring?** Preview with `gl-fygc-helper restore --firmware-links --dry-run`.
  Only if the preview succeeds and you want both startup links, run
  `gl-fygc-helper restore --firmware-links`. Once FYGC saves your choice, use
  that same option to finish. Review remote access afterward.

Do not downgrade during recovery. Even when v1.0.8 can still display status,
it can refuse automatic removal at boot. It cannot read a saved startup choice.
If unsure or still blocked, [open a GitHub issue][report] before upgrading firmware.

## FYGC-104

**Files for review**

FYGC removed the other cloud components and left the listed files alone. A previous firmware
upgrade or other software could have left them behind. This warning alone does not establish malware.

Leave FYGC installed and postpone firmware upgrades until the warning clears.
The usual removal confirmation, crossed-out cloud icon and controls
for restoring, updating or deleting FYGC may be missing while files need review.

Do not run or delete unfamiliar files. Open **Need help with FYGC?** and share the listed paths
and available SHA-256 checksums in a [GitHub issue][report]. You do not need to upload the files.

## FYGC-105

**Unrecognized program running**

An unrecognized program is running at `/usr/bin/mptun`. **Stopping it can disconnect a tunnel.**
Connect directly to the router by Wi-Fi or Ethernet first. FYGC only shows options it can verify.

- **Stop program** stops the current process and leaves startup unchanged.
- **Stop and disable startup** also saves and removes the verified startup link.

Both leave the executable in place. Another service could start it again. If no stop option appears
or you rely on the tunnel, [open a GitHub issue][report] before proceeding. If the program stopped but
its startup link remains, see [FYGC-106](troubleshooting.md#fygc-106).

## FYGC-106

**Unrecognized startup or shutdown link**

A startup or shutdown link points to an unrecognized service. This alone does not mean it is running.

If offered, **Finish disabling startup** removes the startup link that matches the backup FYGC made
when stopping the program. It leaves the program itself in place. If you do not recognize the link,
[open a GitHub issue][report] before restarting or shutting down. Do not run the linked script to test it.

## FYGC-107

**AstroWarp schedule needs review**

FYGC could not verify the AstroWarp scan schedule. Select **Check status**. Leave scheduled tasks
unchanged. If FYGC offers **Disable task and continue**, review [FYGC-108](troubleshooting.md#fygc-108).

After updating an older FYGC installation, a previous scan can remain on the router. A restart
can clear a known leftover, but only in specific cases. If you use SSH, check the
[When to restart after an AstroWarp scan warning (SSH)](../README.md#retained-scan) first. Otherwise [open a GitHub issue][report]
before restarting. Include your previous and current firmware versions. Do not share the backup.

## FYGC-108

**AstroWarp scheduled task detected**

FYGC found an AstroWarp scan (`aw_arp_scan`) it cannot match to the current firmware or packages.
A previous attempt may already have disabled it.

- **Cancel** leaves the current state unchanged.
- **Disable task and continue** opens a confirmation. If you select **Confirm action**, FYGC saves
  a private copy, disables future scheduled runs and continues removing GoodCloud.

If removal finishes and FYGC asks you to reload without showing a button, refresh the browser tab.

A scan already running may finish. Restoring GoodCloud will not restart this schedule.
Deleting FYGC leaves the private copy on the router. If unsure, select **Cancel** and [open a GitHub issue][report].

## FYGC-109

**Restore needs your confirmation**

**On v1.0.x**, no files were restored. FYGC now needs to save a separate copy of the old settings to avoid
overwriting your current tunnel settings. Select **Check status**, then **Restore GoodCloud** if
available. Read the new confirmation. If the choice is unclear, cancel and [open a GitHub issue][report].

## FYGC-110

**Recovery files need review**

If FYGC also mentions an unfinished recovery file, follow [Pending checkpoint](#pending-checkpoint) first.

Some original files may be missing from this firmware, or saved settings may conflict.

**v1.1.0 and later** — Restore GoodCloud uses the current firmware. There is
no need to move or delete recovery files. If the old record cannot be checked,
[open a GitHub issue][report] and include the error code and firmware version.

Select **Check status** if available. If this warning remains, leave FYGC installed and
[open a GitHub issue][report] before restoring, reinstalling or upgrading firmware.
Do not upload saved settings.

**On v1.0.x**, some firmware upgrades removed the startup script for the remote
terminal. In v1.0.9, FYGC can recognize this change from the router's package
lists and firmware files. If FYGC saved a startup script and the new
firmware lacks it, FYGC blocks dashboard restoration for review. Restoring
FYGC’s package registration from its local cache does not run that script
or clear the warning. If you already moved your old recovery folder aside, keep
it private. Tell us in the issue before you restore GoodCloud. A new removal may have
missed startup settings from the previous installation. If you already deleted the old
record, there is no need to recreate it to keep GoodCloud removed. Firmware defaults
may differ from your old settings. Ask for help before restoring them.

**Update FYGC** may be unavailable during review. See [FYGC-305](#fygc-305) if the
offline installer is also missing.

## FYGC-111

**FYGC stopped the requested change**

FYGC stopped the action. Some steps may already have finished. Select **Check status**.
If FYGC offers recovery, follow that prompt before trying another change.

**v1.1.0 and later** — If cleanup was interrupted, restart the router once
and select **Check status**. If the warning remains, [open a GitHub issue][report].
Do not post saved settings or router backups.

If you selected **Restore GoodCloud** and FYGC could not verify which services
should start, GoodCloud is still removed. FYGC stopped before restoring files.
Leave FYGC installed and [open a GitHub issue][report] with your router model
and firmware version. Do not create startup links yourself.

If FYGC could not verify the cloud files or startup links against the firmware,
leave the files in place. If it found an existing recovery folder, do not delete it.
If **Check status** offers no recovery action, [open a GitHub issue][report] with
the router model, firmware version and how you last upgraded.

If FYGC names the network interface `wg1` or `mptun0`, another service may be using it.
Do not delete or rename it. Wait a moment and select **Check status**. If removal
stops again, [open a GitHub issue][report] and include the interface name.

Only change a setting if FYGC names it as the reason it stopped. If FYGC says GoodPAS
(AstroWarp) or Site-to-Site is on, turn off that service only if you no longer need it.
If FYGC says the hardware switch is assigned to GoodPAS, reassign it only if you no
longer need that shortcut. Otherwise leave the settings alone.

If the reason is unclear or you need the service, [open a GitHub issue][report] with the
action you selected. In FYGC 1.0.6, “refused the operation” can appear with
[FYGC-204](troubleshooting.md#fygc-204).

## FYGC-112

**GoodCloud account link needs review**

Connect directly by Wi-Fi or Ethernet. If this happened after a firmware upgrade,
cloud services may be running again. Select **Check status**. If you now see
[FYGC-101](troubleshooting.md#fygc-101), follow that guide even if removal is unavailable.

**FYGC 1.0.6 and earlier** can pause for mesh alone. If you use mesh without an account
link, leave mesh enabled. If **Update FYGC** is available, use it to check for an update.
Once you have 1.0.7 or later, reload the admin page and review **Remove GoodCloud** if
offered. If you cannot update or the warning remains, [report the issue][report].

**On v1.0.x**, FYGC checks for a saved account link on the router. If you own the
account and no longer need GoodCloud remote access, you can unlink the router in GoodCloud.
This ends that access and may clear the saved link. Reopen FYGC and select **Check status**
if offered. Only review removal again if **Remove GoodCloud** appears.

If you need remote access, cannot confirm ownership, or still see the warning,
[open a GitHub issue][report]. Do not post account details.

## FYGC-113

**Prepare permissions first**

Select **Check status**, then **Prepare permissions** if offered. Review the prompt before confirming.
This restricts who can change the router’s configuration directory without changing permissions on
the files inside. It stays in effect after restoration. You must confirm removal separately.
If the button is missing or the warning returns, [open a GitHub issue][report].

## FYGC-114

**Router state changed**

The router’s state changed after you reviewed the action. Select **Check status** and review
the new choices. If the option you wanted has disappeared, [open a GitHub issue][report] before proceeding.

## FYGC-115

**FYGC could not confirm the result**

The change may already have happened. Select **Check status** before repeating it.
If the result still does not match what you expected, leave FYGC installed and [open a GitHub issue][report]. Include
what you selected and what the dashboard now shows.

## FYGC-116

**No supported cloud packages found**

FYGC did not find supported cloud packages. That alone does not confirm removal.
Select **Check status**. If the message remains, report your model, firmware and any previous
cloud removal in a [GitHub issue][report] before trying another installation.

## FYGC-117

**Unrecognized executable found**

FYGC cannot match the listed file to the cloud packages on this router. It leaves it in place.
Do not run or manually delete it. Open **Need help with FYGC?** and share the path and available
checksum in a [GitHub issue][report]. Report any [running program](troubleshooting.md#fygc-105) or [startup warning](troubleshooting.md#fygc-106) too.

## FYGC-118

**Private recovery files retained**

**v1.1.0 and later** — FYGC found older recovery files it could not safely clear.
Leave them in place and [open a GitHub issue][report]. Include your router model,
firmware version and FYGC-118. Never attach the files.

**Through v1.0.9** — FYGC saved a copy of older settings. You can leave it alone while using this firmware.
The archive may contain credentials and stays on the router after FYGC is deleted. Do not share it.
A firmware upgrade can erase it even with **Keep Settings** enabled. If you need those settings
or are unsure, [open a GitHub issue][report] before upgrading. If a restore is blocked, cancel and
ask for help using the same form.

## FYGC-119

**Scan disabled, removal unconfirmed**

FYGC saved a private copy and disabled the AstroWarp scan. GoodCloud removal may still be unfinished.
Connect by Wi-Fi or Ethernet and select **Check status**. If offered, choose **Resume removal** to finish or **Restore GoodCloud**
to undo the removal. Neither choice reactivates the scan. If removal remains unfinished with no
recovery options, leave FYGC installed and [open a GitHub issue][report].

## FYGC-120

**Recovery permissions changed**

After a firmware upgrade, the router may have changed who can access FYGC’s recovery
folders. Automatic removal may have stopped, so GoodCloud may be back.

1. Connect locally by Wi-Fi or Ethernet. Wait for the upgrade to finish and back up
   your router settings. Do not uninstall FYGC.
2. If you want GoodCloud removed, select **Repair permissions and reapply** when
   offered. Read the confirmation before continuing. FYGC makes its recovery folders
   private, removes group write access from `/etc` if needed and retries removal.
   This can disconnect cloud management. Restoring GoodCloud later leaves `/etc` at 0755.
   If APK registration is missing, FYGC can also try once to register the installed
   version from a verified local installer. This step does not download an update.
3. Select **Check status** and look for **GoodCloud removed**. Follow any separate
   installer or registration warning before upgrading firmware again.

If FYGC says the status changed, select **Check status** and review the new prompt.
If [FYGC-306](#fygc-306) remains, follow its instructions before upgrading.
If the button is missing or repair fails, [open a GitHub issue][report].
Include your firmware versions before and after the upgrade. Do not upload your backup.

## FYGC-121

**Recovery file pending**

FYGC found an unfinished recovery file. Follow [Pending checkpoint](#pending-checkpoint)
before upgrading firmware or trying to restore GoodCloud. If you are unsure whether
GoodCloud is still removed, [open a GitHub issue][report].

## FYGC-122

**Recovery record missing**

FYGC found its recovery folder but cannot tell which changes finished.
Leave FYGC installed and postpone firmware upgrades. Select **Check status**.
If the warning returns, [open a GitHub issue][report] with your router model,
firmware version and the last action you tried. Do not delete or share the folder.

## FYGC-201

**FYGC is busy**

If you just installed or upgraded FYGC, it may still be saving recovery files.
Give it up to two minutes, then select **Check status**. If another operation such as a firmware
upgrade is running, wait until it finishes first.
If FYGC stays busy after other operations finish, [open a GitHub issue][report]. Do not start another update.

## FYGC-202

**Sign in as administrator**

The router could not authorize your request. Sign back in to the admin panel as the router
administrator and reopen FYGC Helper. Check the current state before repeating the action.

**Flint 3 (GL-BE9300) on 4.11.0 beta 3** changed how the router identifies an
administrator. FYGC v1.0.7 can show this message even after a successful sign-in.
This build uses opkg (IPK). Reinstalling the same version won't help.
Choose one way to update to v1.0.8 or later in place.
Don't uninstall FYGC or rerun the first-time SSH installer.

- **Installed through gl-open-repo** — Open **Applications → Plug-ins** in the
  GL.iNet admin panel, refresh the package list and select **Update** for
  `gl-fygc-helper` if the feed offers v1.0.8 or later.
- **Installed through LuCI or SSH** — Follow the [LuCI IPK instructions](../README.md#install-ipk)
  to download the newer package, verify its checksum and upload it in LuCI.

Reload the admin page, open FYGC Helper and confirm it shows v1.0.8 or later.

If the message persists, [open a GitHub issue][report] and include the exact
firmware build and FYGC version. Don't post session IDs or browser cookies.

## FYGC-203

**No complete response from the router**

The router did not send a complete reply. Check your local connection and sign back in if needed.
Recovery checks can take time. Wait a moment, then select **Check status** or reopen FYGC Helper.
If you were deleting FYGC, follow the [deletion checks below](troubleshooting.md#fygc-204).
If there is still no reply, [open a GitHub issue][report] before repeating the action.

## FYGC-204

**Waiting for confirmation**

FYGC cannot confirm how far a change got. Wait for the router to finish, then select
**Check status**. This does not repeat the change. If you see “refused the operation” or a safety check message,
see [FYGC-111](troubleshooting.md#fygc-111). If the result is still unclear, [open a GitHub issue][report]
before retrying.

**Were you deleting FYGC?** Wait a few minutes and reload the admin page. If FYGC is
still visible, select **Check status**. If it disappears and you already have LuCI,
open **System → Advanced Settings → Go To LuCI** in the GL.iNet admin panel.
In LuCI, open **System → Software → Installed** and search for `gl-fygc-helper`.
A missing icon or an empty search in GL Plug-ins alone cannot confirm deletion.
If the package remains, you do not have LuCI or you are unsure, [report the result][report]
before trying again.

## FYGC-205

**Service status could not be verified**

FYGC could not tell which services are running. Wait for the router to finish starting up,
then select **Check status**. If this persists, leave FYGC installed and [open a GitHub issue][report].

## FYGC-206

**Could not check services before making changes**

FYGC stopped before changing anything because it could not check service activity.
Wait for startup and other operations to finish. Select **Check status**. Retry only once
the dashboard shows a clear state and offers the action again. If still blocked, [open a GitHub issue][report].

## FYGC-207

**FYGC could not complete the request**

FYGC received an error without a specific cause. Select **Check status**. If the error repeats,
[open a GitHub issue][report]. Describe what you selected immediately before it appeared.

## FYGC-208

**Dashboard request rejected**

The router rejected the request. Reload the admin page and reopen FYGC Helper to load the
current controls. If the request is rejected again, report the action and FYGC version in a [GitHub issue][report].

## FYGC-209

**Action unavailable on this version**

The installed helper does not support that action. Reload the admin page and reopen FYGC Helper.
If the option still fails, [open a GitHub issue][report]. Include which option you selected and the version shown.

## FYGC-301

**Update settings need review**

FYGC cannot read its update settings reliably. Dashboard changes are blocked.
Select **Check status**. If this code returns, [open a GitHub issue][report].
Daily checks may have stopped. If you already use SSH, see
[optional recovery for update settings](../README.md#manual-settings-recovery).
Skip that procedure if an update may have been interrupted.

## FYGC-302

**Update checks did not pass**

No update was installed. Check **Internet** in the admin panel and wait for any other installs
to finish. Select **Check status**. If the connection is back and FYGC shows no other warning,
try **Update FYGC** once if offered.

If it fails again, [open a GitHub issue][report]. Include any download, storage or verification
message you saw. Do not delete other packages or turn off signature checks.

## FYGC-303

**Update result unknown**

FYGC could not confirm the update result. The router may still be installing FYGC.

1. Wait a few minutes. Select **Check status**, reload the admin page and reopen FYGC Helper.
2. Select **Manage GoodCloud** if shown. Compare the installed FYGC version with the
   [latest stable release](https://github.com/RemoteToHome-io/gl-fygc-helper/releases/latest).
   Check whether GoodCloud is in the same state and **Update FYGC** is available again.
3. If you see [FYGC-304](troubleshooting.md#fygc-304), follow its repair guidance.
   A version number alone cannot confirm that every file installed correctly.

If the version differs, any warning remains or you are unsure, [open a GitHub issue][report].
Include the version shown. Wait for help before retrying, deleting FYGC or upgrading firmware.

## FYGC-304

**FYGC installation needs repair**

FYGC could not verify the installation. Leave FYGC installed and postpone firmware
upgrades. Select **Check status** if available.

**Did this happen after updating to v1.2.0 on an opkg router?** The router may have
registered FYGC without installing four files. The FYGC panel may also disappear.
For this specific failure, you can follow the steps below even if the old dashboard
asks you to report the issue first.

1. Connect to the router locally over Wi-Fi or Ethernet and back up its settings.
2. [Check which package manager your router uses](../README.md#install-luci).
   If you see **Configure apk** or are unsure, skip this repair and report the problem below.
3. If you see **Configure opkg**, follow the [LuCI IPK instructions](../README.md#install-ipk)
   to verify and upload the corrected package over v1.2.0. **Do not uninstall FYGC first.**
   If LuCI refuses the upgrade, stop and report the error.
4. Wait up to two minutes, reload the admin page and reopen FYGC Helper. Check the version
   and GoodCloud status. If only [FYGC-305](#fygc-305) remains, follow its steps to
   finish setting up offline recovery before upgrading firmware.

**For other versions, or if the panel is still missing or FYGC-304 remains**, [open a GitHub issue][report].
Include your router model, firmware version, FYGC version if known and how you updated.
Wait for help before retrying or deleting FYGC.

## FYGC-305

**Offline recovery files need attention**

If FYGC also mentions an unfinished recovery file, follow [Pending checkpoint](#pending-checkpoint) first.

FYGC needs a valid offline installer to restore package registration after a firmware upgrade.
Postpone the firmware upgrade. If you just installed v1.0.8 or later through LuCI,
gl-open-repo or a direct package command, wait up to two minutes and reopen FYGC Helper. Even in **Manual only** mode,
FYGC can make one attempt to download missing recovery files from GitHub.
If FYGC reports a partial removal, resolve that warning before trying to update.
If prompted, select **Reload admin page** and reopen FYGC Helper.

If you also see [FYGC-110](#fygc-110), leave GoodCloud removed. Starting with v1.0.9,
the installer can fill an empty cache during review if FYGC verifies the completed
removal and package registration. If **Update FYGC** is unavailable and you use SSH,
run `gl-fygc-helper refresh-cache` once, then `gl-fygc-helper status` and look for
`cache ready`. This contacts GitHub even in Manual mode and can expose your installed
version and public IP address. It cannot replace an outdated cache during review. Wait until the review is resolved
before upgrading firmware because an old installer cannot register the new version. A ready cache does not clear a separate restore warning.
If either warning persists, [open a GitHub issue][report] before upgrading firmware.

If you also see [FYGC-306](#fygc-306), follow that guidance first, even if **Update FYGC** appears.
Otherwise, if FYGC says the cache is missing or outdated and offers **Update FYGC**, select it even if
your version is current. This can also install a newer release. Reopen FYGC to check the warning.
If verification failed, the button is unavailable or the warning remains, [open a GitHub issue][report].

## FYGC-306

**Package registration needs attention**

The router’s package manager does not list FYGC correctly. Wait before selecting **Update FYGC**,
even if the dashboard suggests it for the offline installer. After a reboot, wait a few minutes
and reopen FYGC Helper. If the warning remains, leave FYGC installed and [open a GitHub issue][report]
before updating, deleting or reinstalling it. Include any warning about the offline installer if you see one.

## FYGC-307

**Update stopped before installation**

FYGC stopped before installing the update. Select **Check status** and resolve any warnings.
If FYGC refuses the update again, leave it installed and [open a GitHub issue][report].
