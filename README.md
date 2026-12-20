<h1 align="center">FYGC Helper for GL.iNet Routers</h1>

<p align="center"><strong>Persistently remove or restore GoodCloud from your router’s admin panel.</strong></p>

<p align="center">
  <a href="https://github.com/RemoteToHome-io/gl-fygc-helper/releases/tag/v1.0.0"><img src="docs/images/badge-release.svg" alt="Release v1.0.0"></a>
  <a href="#hardware-testing"><img src="docs/images/badge-packages.svg" alt="Packages: IPK and APK"></a>
  <a href="LICENSE"><img src="docs/images/badge-license.svg" alt="License: GPL-3.0-or-later"></a>
</p>

FYGC Helper is an independent security add-on for GL.iNet routers. Once you remove GoodCloud,
it stays removed across reboots. After a supported firmware upgrade with **Keep Settings**
enabled, FYGC checks whether cloud services have returned and removes them again if safety
checks pass. Check the dashboard after upgrading. A factory reset clears this protection.

## Why FYGC exists

We believe you should decide which cloud services run on your own hardware.

Our [December 2026 firmware review](https://github.com/RemoteToHome-io/gl-security-incident-2026#9-december-2026-what-the-fix-closed-and-the-trust-in-goodcloud-that-it-leaves-in-place)
found that when GoodCloud is enabled and connected, the router trusts commands delivered
through that connection. On the GL-MT3000 and GL-MT6000 firmware we reviewed (4.11.4 and
4.11.5), the router can carry out commands with root privileges without verifying the
sender’s signature or checking whether the owner authorized the action.

If you want to remove the cloud software from your router, FYGC gives you that choice.
We’ll keep offering FYGC for routers that ship with these components by default.

## Update FYGC before upgrading your firmware

FYGC includes a [self-updater](#updating-fygc). If GL.iNet changes which files its firmware
upgrades remove, we plan to release compatibility fixes to help keep FYGC installed.
Those fixes need to be on your router **before** the firmware upgrade starts.

In the full FYGC management panel, select **Update FYGC** if available. Once FYGC is up
to date, upgrade your firmware with **Keep Settings** enabled. Check the dashboard
afterward, since an unexpected firmware change can still remove FYGC.

## Finding FYGC in the admin panel

If you received a router with a crossed-out cloud in the admin panel,
a previous administrator may have used FYGC to remove cloud
management. Open **Cloud Services** or **Applications → GoodCloud** to check the current status.

![GL-MT3000 on firmware 4.11.4 after removal, with crossed-out clouds beside Cloud Services and in the header](docs/images/mt3000-4.11.4-dashboard.svg)

These screenshots show the GL-MT3000 on firmware 4.11.4. After removal, select
**Cloud Services** in the sidebar to open the full panel. The crossed-out cloud in the
header opens a shorter status view.

| Before removal | After removal |
| --- | --- |
| ![GoodCloud installed, with Remove GoodCloud available](docs/images/mt3000-4.11.4-installed.jpg) | ![GoodCloud removed, with Restore GoodCloud available](docs/images/mt3000-4.11.4-removed.jpg) |

The screenshots show FYGC 1.0.0 with signed updates enabled. Update controls
appear only in builds configured with a release verification key.

## First installation

**Installing FYGC leaves GoodCloud installed.** Connect locally and back up your settings first.
If you already have FYGC, see [Updating FYGC](#updating-fygc).

### Install through LuCI (pre-OP25 routers, IPK)

On **OP25 (APK)** or unsure which package to use? Skip to [Install over SSH](#install-over-ssh-ipk-or-apk).

1. [Download the v1.0.0 IPK](https://github.com/RemoteToHome-io/gl-fygc-helper/releases/download/v1.0.0/gl-fygc-helper_1.0.0-1_all.ipk) to your computer.
2. In the GL.iNet admin panel, open **System → Advanced Settings → Go To LuCI**.
3. In LuCI, open **System → Software → Upload Package**, select the IPK and confirm installation.

### Install over SSH (IPK or APK)

The router needs internet access to GitHub. Sign in as root over SSH and paste this block once.

```sh
(
  f=$(mktemp /tmp/fygc.XXXXXX) || exit 1
  trap 'rm -f "$f"' EXIT
  curl -fsSL https://github.com/RemoteToHome-io/gl-fygc-helper/releases/download/v1.0.0/install-gl-fygc-helper.sh -o "$f" &&
  echo "9e2ad3c021b29f880787124ac3777e47d00f9cee150d482aa58636ff52f73556  $f" | sha256sum -c - &&
  sh "$f"
)
```

This checks the installer checksum. The installer verifies the signed release,
selects the right package and saves both formats for
[offline package registration](docs/offline-registration.md). Installing just the IPK
with opkg on our GL-MT3000 running 4.11.4 created no cache.

### After installation

Reload the GL.iNet admin panel and open **FYGC Helper** to review the removal plan.

<details>
<summary>Verify the IPK or installer manually</summary>

For LuCI, compare the downloaded IPK’s SHA-256 with the value below before uploading.
We tested the IPK with opkg. We haven’t tested the LuCI upload screen.

```text
eec728d78f6d20a1f032dd92b9387041e0183b32f35dcee1b7643c455026de85
```

For the SSH installer, you can also verify its signature yourself.

1. Download `install-gl-fygc-helper.sh` and `install-gl-fygc-helper.sh.sig` from the
   [latest stable release](https://github.com/RemoteToHome-io/gl-fygc-helper/releases/latest).
2. Open [RemoteToHome’s FYGC verification page](https://remotetohome.io/tools/fygc/).
   Confirm the release version, download [fygc.pub](https://remotetohome.io/fygc/fygc.pub)
   and copy the **installer** SHA-256 from that page.
3. On the router, run `mkdir -m 700 /tmp/fygc-install`. If it fails, stop and inspect the
   directory. Transfer all three files there over SSH.
4. On the router, replace `PASTE_INSTALLER_SHA256_HERE` with the installer checksum from
   step 2 and run the following commands. The installer runs only if both checks succeed.

```sh
cd /tmp/fygc-install &&
printf '%s  %s\n' 'PASTE_INSTALLER_SHA256_HERE' install-gl-fygc-helper.sh | sha256sum -c - &&
usign -V -p fygc.pub -m install-gl-fygc-helper.sh &&
sh install-gl-fygc-helper.sh
```

If verification fails, stop and check the files and release version.

</details>

## What changes

The helper manages GL.iNet Account, GoodCloud, the remote terminal, Site-to-Site and GoodPAS
(formerly AstroWarp) as a group. Available components depend on the firmware.

- **GoodCloud removed** means the helper verified removal. You can still manage the router locally.
  The helper can repeat removal after a supported firmware upgrade with Keep Settings enabled.
- **GoodCloud installed** means the files are present. Individual services may be disabled.
- **Status unavailable** means FYGC could not verify the current state. Follow the message in the
  popup. If a change is interrupted, wait and select **Check status** before trying again.

<details>
<summary>Which files does FYGC remove?</summary>

FYGC uses the package lists on your router. This list combines paths from multiple firmware
versions, so your router may have different files or startup link numbers.
FYGC includes files from `v2ray-core` only when that package lists `/usr/bin/mptun`.

To preview your router’s list over SSH before removal, run
`gl-fygc-helper remove --yes --dry-run`. **Keep `--dry-run` in the command.**

**Programs and scripts**

```text
/lib/functions/mptun.sh
/usr/bin/alarm_event_report
/usr/bin/echo_server
/usr/bin/get_mplinkip.sh
/usr/bin/get_mpsrv_delay.sh
/usr/bin/gl-cloud
/usr/bin/gl-p2p-daemon
/usr/bin/mptcp-proxy.nft
/usr/bin/mptun
/usr/bin/mptun_tools
/usr/bin/proxy-route.sh
/usr/sbin/rtty
```

**Configuration, startup links and system hooks**

```text
/etc/config/gl-cloud
/etc/config/gl_s2s
/etc/config/mptun
/etc/config/rtty
/etc/dnsmasq.conf.mptun
/etc/gl-switch.d/GoodPAS.sh
/etc/gl_crontabs/crontabs.d/aw_arp_scan
/etc/hotplug.d/iface/19-gl-s2s-iface
/etc/hotplug.d/iface/99-gl-cloud
/etc/hotplug.d/wireguard/mptun_wg_if_event.sh
/etc/init.d/gl-alarm
/etc/init.d/gl-cloud
/etc/init.d/gl_s2s
/etc/init.d/mptun
/etc/init.d/rtty
/etc/mptun/basic.json
/etc/mptun/config.json
/etc/rc.d/S89mptun
/etc/rc.d/S95gl_s2s
/etc/rc.d/S99gl-alarm
/etc/rc.d/S99gl-cloud
/etc/rc.d/S99rtty
/etc/uci-defaults/50_rtty
/etc/uci-defaults/51-aw_upgrade_compat.sh
/etc/uci-defaults/gl-cloud
/etc/uci-defaults/gl-s2s.defaults
```

**Router API and web services**

```text
/usr/lib/oui-httpd/rpc/cloud
/usr/lib/oui-httpd/rpc/mptun
/usr/lib/oui-httpd/rpc/rtty
/usr/lib/oui-httpd/rpc/s2s.so
/usr/share/gl-ngx/websocket/cloud.lua
/usr/share/gl-ngx/websocket/mptun.lua
/usr/share/gl-validator.d/cloud.lua
/usr/share/gl-validator.d/mptun.lua
/usr/share/gl-validator.d/s2s.lua
```

**Lua 5.3 modules**

```text
/usr/local/lib/lua/5.3/cloud/astrowarp.lua
/usr/local/lib/lua/5.3/cloud/base.lua
/usr/local/lib/lua/5.3/cloud/bluetooth.lua
/usr/local/lib/lua/5.3/cloud/brands.lua
/usr/local/lib/lua/5.3/cloud/clients.lua
/usr/local/lib/lua/5.3/cloud/ethernet1.lua
/usr/local/lib/lua/5.3/cloud/ethernet2.lua
/usr/local/lib/lua/5.3/cloud/firewall.lua
/usr/local/lib/lua/5.3/cloud/goodcloud.lua
/usr/local/lib/lua/5.3/cloud/iot.lua
/usr/local/lib/lua/5.3/cloud/lan.lua
/usr/local/lib/lua/5.3/cloud/light.lua
/usr/local/lib/lua/5.3/cloud/mcu.lua
/usr/local/lib/lua/5.3/cloud/modem.lua
/usr/local/lib/lua/5.3/cloud/ota.lua
/usr/local/lib/lua/5.3/cloud/ovpn_client.lua
/usr/local/lib/lua/5.3/cloud/ovpn_server.lua
/usr/local/lib/lua/5.3/cloud/port_forward.lua
/usr/local/lib/lua/5.3/cloud/repeater.lua
/usr/local/lib/lua/5.3/cloud/router.lua
/usr/local/lib/lua/5.3/cloud/security.lua
/usr/local/lib/lua/5.3/cloud/system.lua
/usr/local/lib/lua/5.3/cloud/tethering.lua
/usr/local/lib/lua/5.3/cloud/thread.lua
/usr/local/lib/lua/5.3/cloud/thread_utils.lua
/usr/local/lib/lua/5.3/cloud/utils.lua
/usr/local/lib/lua/5.3/cloud/vpn_policy.lua
/usr/local/lib/lua/5.3/cloud/wg_client.lua
/usr/local/lib/lua/5.3/cloud/wg_server.lua
/usr/local/lib/lua/5.3/cloud/wifi.lua
/usr/local/lib/lua/5.3/eco/mqtt.lua
/usr/local/lib/lua/5.3/gl/astrowarp.lua
/usr/local/lib/lua/5.3/gl/cloud.so
```

**Lua 5.4 modules**

```text
/usr/local/lib/lua/5.4/cloud/astrowarp.lua
/usr/local/lib/lua/5.4/cloud/base.lua
/usr/local/lib/lua/5.4/cloud/bluetooth.lua
/usr/local/lib/lua/5.4/cloud/brands.lua
/usr/local/lib/lua/5.4/cloud/cable.lua
/usr/local/lib/lua/5.4/cloud/cellular.lua
/usr/local/lib/lua/5.4/cloud/clients.lua
/usr/local/lib/lua/5.4/cloud/ddns.lua
/usr/local/lib/lua/5.4/cloud/dpi.lua
/usr/local/lib/lua/5.4/cloud/ethernet1.lua
/usr/local/lib/lua/5.4/cloud/ethernet2.lua
/usr/local/lib/lua/5.4/cloud/ethernet_usb.lua
/usr/local/lib/lua/5.4/cloud/firewall.lua
/usr/local/lib/lua/5.4/cloud/goodcloud.lua
/usr/local/lib/lua/5.4/cloud/iot.lua
/usr/local/lib/lua/5.4/cloud/ipv6.lua
/usr/local/lib/lua/5.4/cloud/kmwan.lua
/usr/local/lib/lua/5.4/cloud/lan.lua
/usr/local/lib/lua/5.4/cloud/light.lua
/usr/local/lib/lua/5.4/cloud/mcu.lua
/usr/local/lib/lua/5.4/cloud/mesh.lua
/usr/local/lib/lua/5.4/cloud/modem.lua
/usr/local/lib/lua/5.4/cloud/netifyd.lua
/usr/local/lib/lua/5.4/cloud/ota.lua
/usr/local/lib/lua/5.4/cloud/ovpn_client.lua
/usr/local/lib/lua/5.4/cloud/ovpn_server.lua
/usr/local/lib/lua/5.4/cloud/port_forward.lua
/usr/local/lib/lua/5.4/cloud/repeater.lua
/usr/local/lib/lua/5.4/cloud/router.lua
/usr/local/lib/lua/5.4/cloud/safe.lua
/usr/local/lib/lua/5.4/cloud/security.lua
/usr/local/lib/lua/5.4/cloud/system.lua
/usr/local/lib/lua/5.4/cloud/tethering.lua
/usr/local/lib/lua/5.4/cloud/thread.lua
/usr/local/lib/lua/5.4/cloud/thread_utils.lua
/usr/local/lib/lua/5.4/cloud/utils.lua
/usr/local/lib/lua/5.4/cloud/vlan_subnet.lua
/usr/local/lib/lua/5.4/cloud/vpn_policy.lua
/usr/local/lib/lua/5.4/cloud/wg_client.lua
/usr/local/lib/lua/5.4/cloud/wg_server.lua
/usr/local/lib/lua/5.4/cloud/wifi.lua
/usr/local/lib/lua/5.4/eco/mqtt.lua
/usr/local/lib/lua/5.4/gl/cloud.so
```

**Dashboard menus, pages and translations**

```text
/usr/share/oui/menu.d/account.json
/usr/share/oui/menu.d/astrowarp.json
/usr/share/oui/menu.d/cloud.json
/usr/share/oui/menu.d/goodpas.json
/www/i18n/gl-sdk4-ui-astrowarp.de.json
/www/i18n/gl-sdk4-ui-astrowarp.en.json
/www/i18n/gl-sdk4-ui-astrowarp.es.json
/www/i18n/gl-sdk4-ui-astrowarp.it.json
/www/i18n/gl-sdk4-ui-astrowarp.ja.json
/www/i18n/gl-sdk4-ui-astrowarp.zh-cn.json
/www/i18n/gl-sdk4-ui-astrowarp.zh-tw.json
/www/i18n/gl-sdk4-ui-cloud.de.json
/www/i18n/gl-sdk4-ui-cloud.en.json
/www/i18n/gl-sdk4-ui-cloud.es.json
/www/i18n/gl-sdk4-ui-cloud.it.json
/www/i18n/gl-sdk4-ui-cloud.ja.json
/www/i18n/gl-sdk4-ui-cloud.zh-cn.json
/www/i18n/gl-sdk4-ui-cloud.zh-tw.json
/www/i18n/gl-sdk4-ui-goodpas.de.json
/www/i18n/gl-sdk4-ui-goodpas.en.json
/www/i18n/gl-sdk4-ui-goodpas.es.json
/www/i18n/gl-sdk4-ui-goodpas.it.json
/www/i18n/gl-sdk4-ui-goodpas.ja.json
/www/i18n/gl-sdk4-ui-goodpas.zh-cn.json
/www/i18n/gl-sdk4-ui-goodpas.zh-tw.json
/www/views/gl-sdk4-ui-account.common.js.gz
/www/views/gl-sdk4-ui-astrowarp.common.js.gz
/www/views/gl-sdk4-ui-cloud.common.js.gz
/www/views/gl-sdk4-ui-goodpas.common.js.gz
```

**Generated files, when present**

```text
/etc/mp_connection_info
/etc/mp_ip_mapping_info
/etc/mp_scan_ip_mac_info
/etc/mpcon_hosts
/etc/mphosts
/etc/mptun/debugip
/etc/mptun/mp_token
/etc/mptun/mpnet.json
/etc/mptun/mpnet_conf
/etc/mptun/policy.json
/etc/mptun/server_delay
```

**Scheduled job**

FYGC moves the active `/tmp/gl_crontabs/crontabs.d/aw_arp_scan` file aside and removes
its entry from `/tmp/gl_crontabs/root`. If the file was already moved during an interrupted
removal, FYGC can finish updating the schedule.

</details>

## Changing the setting

Connect locally and keep a current backup. Removing cloud services can disconnect anyone using them.

<details>
<summary>What does the original Cloud Services menu look like?</summary>

On GL-MT3000 firmware 4.11.4, the stock menu contains GL.iNet Account, GoodCloud and
GoodPAS. Other firmware versions may group these services differently.

![Stock Cloud Services menu on the GL-MT3000 with firmware 4.11.4](docs/images/mt3000-4.11.4-stock.jpg)

</details>

- **Applications menu** — Choose **FYGC Helper** just below GoodCloud. After removal and a
  reload, choose **GoodCloud** with the crossed-out cloud in the same submenu.
- **Cloud Services menu** — Choose **FYGC Helper** or the **FYGC** header button when GL’s
  controls are present. After removal and a reload, choose **Cloud Services** in the sidebar
  or use the crossed-out cloud icon and choose **Manage GoodCloud**.

If you see **Prepare permissions**, review this separate step before removing GoodCloud.
It removes group write access from the `/etc` directory itself (0775 to 0755). Permissions on
the files and directories inside it stay unchanged. Restoring GoodCloud leaves this change
in place. While GoodCloud is removed, FYGC may repeat this change if a supported upgrade
with Keep Settings enabled returns `/etc` to 0775. Preparation leaves GoodCloud installed.
Removal requires its own confirmation.

**Before removal**, turn off GoodPAS (AstroWarp) and Site-to-Site if enabled.
If the hardware switch is assigned to GoodPAS, change that assignment first.
FYGC refuses removal in these cases, even with `--yes`.

**Using mesh or a cloud binding?** Removal disables GoodCloud remote access.
FYGC leaves the local mesh switch unchanged. We have not
verified local mesh operation with these services removed. Connect locally and
preview the full plan with `gl-fygc-helper remove --yes --dry-run`. Keep
`--dry-run` in the preview command. Only run `gl-fygc-helper remove --yes`
if you accept the plan and have a backup.

After a firmware upgrade, an active mesh or cloud binding can pause automatic
removal. **Cloud services may be installed and running again.** Check the
dashboard. If permissions block the preview, follow the
[recovery steps](packaging/README.md#interrupted-operations) first. Your
previous confirmation applied only to the original removal.

The panel lists the main services. Removal also covers supporting files. For the full list,
preview the plan over SSH as described above. Read the confirmation and keep the tab open
until the change finishes.

**Restore GoodCloud** puts back the firmware files and stops automatic removal. Switches disabled by
FYGC stay off. If you inherited the router, review account ownership and remote access settings
before enabling services. Reload the dashboard to refresh the vendor menus.

On firmware with the GoodPAS `aw_arp_scan` job, Restore also puts the job back
in GL’s live schedule, including after a reboot. FYGC checks that the schedule matches
its source files before changing it. If GL skipped starting its enabled timer
because the schedule was empty, FYGC starts it for the restored job. It leaves
disabled timers off. If the schedule check fails, keep the recovery record
and inspect the schedule before retrying Restore.

FYGC recognizes the three Lua 5.3 files seen on MT3000 firmware 4.6.8. When moving
to Lua 5.4, it checks the saved removal record and the package lists in both
the running system and the firmware image (`/rom`). If all three replacements match, the restore preview marks the old
paths as `retired`. Restore uses the new modules and leaves the old paths absent.
Other layouts, including the larger Lua 5.3 file set on GL-MT2500 firmware 4.7.15,
can require manual recovery. Restore GoodCloud before upgrading from those layouts.

Some APK firmware no longer includes `/etc/gl-switch.d/GoodPAS.sh`. When the
saved removal record and the current firmware's package lists confirm that
transition, the restore preview marks this switch action as `retired`.
FYGC leaves the obsolete file absent.

After Keep Settings, FYGC can use its [signed offline cache](docs/offline-registration.md)
to register the same version with the new package manager. Registration can
succeed while two saved configurations still need review. It leaves both
copies intact. The dashboard continues to withhold Restore, updates and
deletion until the conflict is resolved. If you previously opted in, **Stop daily checks**
lets you turn them off during review. A package repair warning takes priority and blocks
dashboard changes until you verify the installation.

If FYGC reports missing files or conflicting saved settings after an upgrade, the dashboard
withholds Restore. Keep the recovery data and inspect `gl-fygc-helper restore --dry-run`.
Running the command without `--dry-run` can restore only part of the installation.

If the preview reports `additional-copy`, FYGC saved more than one version of a
configuration. Back up `/etc/gl-fygc-helper/` privately before proceeding. To restore
the original and keep the other versions for comparison, preview
`gl-fygc-helper restore --keep-duplicates --dry-run`. If the plan is correct, run
`gl-fygc-helper restore --keep-duplicates` over SSH. The dashboard leaves this
decision to you.

After a successful `restore --keep-duplicates`, the full recovery record moves to
`/etc/gl-fygc-conflicts/`. The extra copies have a `.fygc-N` suffix under
`saved/`. This directory can contain credentials. Save it securely off the router
before changing firmware. FYGC refuses to overwrite an existing conflict archive.

If an upgrade interrupts automatic removal, FYGC can resume from a verified checkpoint
on the next boot. If the recovery record is incomplete, FYGC stops. Check the dashboard
after upgrading and keep your backup until you have verified the result.

GL starts nginx normally. FYGC’s early removal check does not start or test nginx. If the package
record is missing, the later registration check waits for nginx to be running. It checks
the dashboard configuration and skips the reload when the installed files are identical.
If the dashboard disappears after an upgrade, connect over SSH. Running
`gl-fygc-helper guard-ui` can disable FYGC’s dashboard integration when required GL files are missing or
its configuration prevents nginx from passing validation. This does not
restore GoodCloud or reload nginx. Keep SSH open and follow the
[recovery instructions](packaging/README.md#interrupted-operations).

## Updating FYGC

**Update FYGC before starting a GL.iNet firmware upgrade.** Wait for FYGC to finish,
reload the admin page and check the status before proceeding. An update cannot help
if a firmware installation has already removed FYGC.

An FYGC update can succeed even if the other package format fails to download. If the
dashboard warns about the offline installer cache, [check recovery readiness](docs/offline-registration.md#check-recovery-readiness)
before upgrading firmware. This cache restores the package manager entry. Your saved
GoodCloud settings are stored separately.

In the full management panel, choose an update mode and select **Save**.
Automatic installation lets the release signer deliver code that runs as root
on your router. FYGC has no automatic rollback. If you suspect a signing key
has been compromised, stop daily checks, avoid manual updates and verify
recovery instructions independently before installing another build.

| Mode | When FYGC contacts GitHub | What happens when a newer stable release is available |
| --- | --- | --- |
| Manual only (default) | When you select **Update FYGC** | Checks and installs in one step. |
| Check daily and notify | Daily | An amber dot appears on FYGC controls. Review the versions and release notes, then select **Update FYGC** to install. |
| Check and install daily | Daily | FYGC verifies and installs the update automatically. It does not reboot the router. |

Both daily modes can show a signed firmware compatibility warning the next time
you open the admin page. A warning can appear even when FYGC is current. Check
the release guidance before upgrading router firmware. The browser remembers
which warnings it has shown. Select **Manual only** and save to stop background
checks and clear the cached result. The first background check normally starts
about two minutes after you opt in. If a check is already cached, FYGC waits
until the next check is due. If the last successful check was more than 48 hours
ago, the panel shows an overdue warning. Check connectivity and save the mode
again to restart checks. Use **Update FYGC** for an immediate check and install.

If FYGC cannot verify its update settings, keep your backup and check the installed
package before resetting anything. Follow the [recovery instructions](packaging/README.md#interrupted-operations)
before running `gl-fygc-helper preferences manual` over SSH.

<details>
<summary>What does a firmware warning look like?</summary>

This screenshot shows a signed test warning on an MT3000 running 4.11.4.
The 1.0.1 update and firmware warning were simulated for this example.

![FYGC showing a test firmware warning and an available update with GoodCloud removed](docs/images/mt3000-4.11.4-warning.jpg)

</details>

Opening the panel reads the router's local status. The update check sends no router
identifier, model, configuration or installed version. GitHub and its download
providers can see the connection's source IP. Router traffic may use the WAN
address even when your devices use a VPN. Leave **Manual only** selected if
you need to avoid background requests. Release notes open only when selected.

If an installation cannot be verified, keep the backup and follow the
[recovery instructions](packaging/README.md#recovering-an-interrupted-fygc-update).

## Deleting FYGC Helper

In packaged builds, **Delete plugin** removes FYGC’s menu, dashboard controls, scheduled
checks, update preferences, cached installer files and startup protection.
It leaves GoodCloud in its current state.
If you restore GoodCloud and delete FYGC in the same session, reload the admin page
to see the original cloud menu.

- If GoodCloud is installed, its service settings stay unchanged.
- If GoodCloud is removed, it stays removed on the current firmware. **A firmware upgrade or
  reinstall can bring it back, even with Keep Settings enabled.** FYGC will no longer remove
  it automatically. Firmware can also restore default service settings.

To put GoodCloud back now, choose **Restore GoodCloud** before deleting FYGC. If you delete
FYGC while GoodCloud is removed, its private recovery files remain in `/etc/gl-fygc-helper/`.
The first-install script refuses to overwrite these files or an existing
`/etc/gl-fygc-conflicts/` archive. Do not delete them to bypass that check.
Back them up privately and get help with recovery before reinstalling.
Deletion leaves any conflict archive on the router. It can contain credentials.
FYGC never includes the conflict archive in its Keep Settings lists. Deleting FYGC
also removes its Keep Settings protection for `/etc/gl-fygc-helper/`.

If deletion stops partway through, the menu may already be gone. Check
`gl-fygc-helper purge --dry-run` over SSH before retrying. A missing menu alone
does not confirm deletion.

## Factory reset and remote access

On an MT3000 running firmware 4.11.4, a factory reset removed FYGC, its startup protection
and its recovery data. The stock cloud components returned.

**Review remote access settings before enabling GoodCloud.** After the reset, the remote
terminal (RTTY) had both SSH and web access options enabled. We saw the same settings in a
separate test when we deleted FYGC and reinstalled 4.11.4 with Keep Settings enabled.
The same two options were enabled after a 4.11.4 to 4.11.5 Keep Settings upgrade
with GoodCloud installed. In all three tests, RTTY autostart was disabled and the service was
inactive when checked. We did not test remote connectivity.

## Hardware testing

We ran the signed v1.0.0 installer from GitHub on two routers with GoodCloud installed.
It selected APK on the GL-MT3000 (4.11.2-op25 beta1) and IPK on the GL-MT3600BE (4.9.2).
Both routers cached both package formats. After deleting FYGC, the installed package
lists and the cloud files we checked matched their original state.

We tested signed v1.0.0 release candidate 2 on the GL-MT3000 with GoodCloud installed.
We installed the signed packages directly with opkg or apk. These tests did not cover
cloud removal, restore, automatic removal after an upgrade, plugin updates or a live
GitHub installation. We checked the dashboard scripts served by the router without
signing in to the dashboard.

| Firmware | Signed package checks |
| --- | --- |
| 4.11.4 | IPK installation, dashboard script delivery, cache and deletion |
| 4.11.4 → 4.11.5 | Keep Settings upgrade, automatic package registration recovery, fresh IPK installation and deletion |
| 4.11.2-op25 beta1 | APK signature verification, unsigned package rejection, installation, cache and deletion |

Earlier tests used development builds. We tested the installer with local downloads
on both package managers. We also restored GoodCloud after a manual MT3000 branch
change from 4.11.4 to 4.11.2-op25 beta1 using `--keep-duplicates`. The restore
left the retired GoodPAS switch action absent. Coverage varies by model and firmware.

| Router | Firmware | Checks performed |
| --- | --- | --- |
| GL-MT3000 | 4.6.8 | Applications menu, removal and restore |
| GL-MT3000 | 4.11.4 | Dashboard deletion with GoodCloud installed and removed, updates, Keep Settings and factory reset |
| GL-MT3000 | 4.11.2-op25 beta1 | APK installation, updates, registration recovery and deletion |
| GL-MT3600BE | 4.9.2 | IPK installation and deletion with an existing cloud binding preserved |
| GL-AXT1800 | 4.8.4 beta2 | IPK installation with cloud removal already active, dashboard scripts and internet access |

Switching firmware branches can also change package managers. Review
[registration recovery](docs/offline-registration.md) before relying on Keep Settings.

## Credits and licence

Thanks to [Thaad-QR](https://github.com/Thaad-QR/glinet-remove-goodcloud)
for sharing field observations about GoodCloud removal on the GL-E5800.

Licensed under [GPL-3.0-or-later](LICENSE).
