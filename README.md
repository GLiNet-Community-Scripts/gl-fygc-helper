<h1 align="center">Fix Your GoodCloud Helper (FYGC) for GL.iNet Routers</h1>

<p align="center"><strong>Persistently remove or restore GoodCloud components from your router.</strong></p>

<p align="center">
  <a href="https://github.com/RemoteToHome-io/gl-fygc-helper/releases/tag/v1.2.1"><img src="docs/images/badge-release.svg" alt="Release v1.2.1"></a>
  <a href="#first-installation"><img src="docs/images/badge-packages.svg" alt="Packages: IPK and APK"></a>
  <a href="LICENSE"><img src="docs/images/badge-license.svg" alt="License: GPL-3.0-or-later"></a>
</p>

FYGC Helper is an independent security add-on for GL.iNet routers. It removes GoodCloud
and its [supporting software](#what-changes) from your router, including the remote terminal,
Site-to-Site and GoodPAS (formerly AstroWarp) where present.

GoodCloud stays removed across reboots. After a supported firmware upgrade with **Keep Settings**
enabled, FYGC checks whether cloud services have returned and removes them again if safety
checks pass. Check the dashboard after upgrading. A factory reset clears this protection.

**We tested FYGC on GL.iNet routers running firmware 4.5, 4.6, 4.7, 4.8, 4.9 and 4.11.**
[Firmware compatibility and testing](#firmware-compatibility-and-testing) · [Community repository installation testing](#community-repository-installation-testing)

**Coming soon for GL.iNet KVM devices.**

## Why FYGC exists

We believe you should decide which cloud services run on your own hardware.

Our [December 2026 firmware review](https://github.com/RemoteToHome-io/gl-security-incident-2026#9-december-2026-what-the-fix-closed-and-the-trust-in-goodcloud-that-it-leaves-in-place)
found that when GoodCloud is enabled and connected, the router trusts commands delivered
through that connection. On the GL-MT3000 and GL-MT6000 firmware we reviewed (4.11.4 and
4.11.5), the router can carry out commands with root privileges without verifying the
sender’s signature or checking whether the owner authorized the action.

If you want to remove the cloud software from your router, FYGC gives you that choice.
We believe GL.iNet should install these components only when you request them.
We’ll keep offering FYGC for devices that ship with these components installed by default.

## Update FYGC before upgrading your firmware

> [!IMPORTANT]
> **Did an update to v1.2.0 leave FYGC showing FYGC-304 or missing from the dashboard?**
> Leave FYGC installed. On routers using opkg, follow the
> [v1.2.0 repair steps](docs/troubleshooting.md#fygc-304) before upgrading firmware.

**Upgrading from v1.0.x?** Finish any interrupted removal or restoration first. If you need
your old cloud settings, restore GoodCloud with your current version before updating.
From v1.1.0, [Restore GoodCloud](#before-removal) uses the installed firmware’s defaults.
FYGC discards verified copies of older settings when it reapplies removal or restores GoodCloud.
This can happen on the first reboot after updating, even if GoodCloud is already removed.

FYGC includes a [self-updater](#updating-fygc). If GL.iNet changes which files its firmware
upgrades remove, we plan to release compatibility fixes to help keep FYGC installed.
Those fixes need to be on your router **before** the firmware upgrade starts.

**Check dashboard warnings first.** Follow the [FYGC code](docs/troubleshooting.md).
A missing or outdated installer may need **Update FYGC**. If you see [FYGC-306](docs/troubleshooting.md#fygc-306), wait for package
registration even if the panel offers **Update FYGC**.

Open the full FYGC panel and select **Update FYGC** if available. Once FYGC is current
and the warnings have cleared, upgrade firmware with **Keep Settings** enabled.
Check the dashboard afterward. An unexpected firmware change can still remove FYGC.

## Finding FYGC in the admin panel

If you received a router with a crossed-out cloud in the admin panel,
a previous administrator may have used FYGC to remove cloud
management. Select the crossed-out cloud to check the current status.
On older dashboards, open **Applications → GoodCloud**.

![GL-MT3000 on firmware 4.11.5 after removal, with an arrow pointing to the crossed-out cloud in the header](docs/images/mt3000-4.11.5-dashboard.svg)

Starting with FYGC 1.0.3, the crossed-out cloud in the header opens the full panel
directly. FYGC follows the admin dashboard’s light or dark theme.

| Before removal | After removal |
| --- | --- |
| ![GoodCloud installed, with Remove GoodCloud available](docs/images/mt3000-4.11.5-installed.jpg) | ![GoodCloud removed, with Restore GoodCloud available](docs/images/mt3000-4.11.5-removed.jpg) |

<details>
<summary>View FYGC in dark mode</summary>

![FYGC in the GL-MT3000 dashboard’s dark theme](docs/images/mt3000-4.11.5-dark.jpg)

</details>

## Firmware compatibility and testing

We tested FYGC on these routers across multiple FYGC releases. The table includes
installations through the community feed, LuCI and SSH.

| Router | GL.iNet firmware tested |
| --- | --- |
| Beryl AX (GL-MT3000) | 4.5.16, 4.6.8, 4.7.4, 4.8.1, 4.11.4, 4.11.5 and 4.11.2-op25 beta 1 |
| Slate AX (GL-AXT1800) | 4.8.4 beta 2 and 4.8.6 beta 1 |
| Beryl 7 (GL-MT3600BE) | 4.9.2 |

On the Beryl AX running 4.11.2-op25, we installed FYGC 1.1.0 over SSH from the community
feed and then uninstalled it. We next installed the signed APK from GitHub.
Both fresh installs downloaded the offline recovery files automatically with the default
**Manual only** setting.

With the GitHub APK installed, we removed GoodCloud, restored it and removed it again.
Restore put back all three startup links and left remote access off. Dynamic DNS settings
matched their original values after each step.

On the Beryl AX, we tested fresh installation of the v1.2.1 candidate and upgrades from
v1.1.0 and v1.2.0 on 4.11.5 (opkg) and 4.11.2-op25 beta 1 (apk). On 4.11.5, we also
reproduced a failed dashboard update to v1.2.0 and verified that installing the corrected
IPK over it cleared the repair warning. GoodCloud stayed removed and Dynamic DNS settings
were unchanged.

On the Beryl AX, we tested automatic removal after these firmware upgrades with
**Keep Settings** enabled.

- 4.5.16 → 4.6.8
- 4.6.8 → 4.7.4
- 4.7.4 → 4.8.1 → 4.11.5
- 4.11.2-op25 → 4.11.5 (`apk` → `opkg`). FYGC 1.1.0 registered automatically with
  `opkg` after the upgrade. GoodCloud was removed and Dynamic DNS settings were unchanged.

We also tested the reverse path on the same Beryl AX. In the GL.iNet admin panel, we turned
**Keep Settings** back on before starting the downgrade.

- **4.11.5 → 4.11.2-op25** (`opkg` → `apk`). After this forced firmware downgrade,
  FYGC 1.1.0 registered automatically with `apk`. GoodCloud was still removed and Dynamic DNS
  settings matched the pre-downgrade configuration.

**This test confirmed FYGC recovery on this router only.** It does not establish that a forced
firmware downgrade is safe for other settings, services or router models.

### Community success reports

Community members on Discord and Reddit report that FYGC works on **Brume 3** (4.9.2),
**Flint 2, Flint 3, Flint 3e, Flint 4, Mango 2, Mudi 7, Slate Plus, Slate 7**,
**Spitz AX** (4.8.5) and **Velica 7** (4.11.2 beta).

FYGC collects no telemetry. These results are self-reported and may vary by firmware version.

## First installation

Installing FYGC adds controls to your router’s admin panel. **GoodCloud stays
installed until you open FYGC Helper, select Remove GoodCloud and confirm.**

Connect locally and back up your router settings first. If you already have FYGC,
see [Updating FYGC](#updating-fygc).

**Starting with v1.0.8**, installing through gl-open-repo, LuCI or a direct
`opkg install` or `apk add` command can trigger one attempt to download recovery files
from GitHub, even in **Manual only** mode. GitHub and its download providers can see
the installed version and the connection’s public IP address. This may be your WAN IP
even when a VPN is active.
[See what FYGC downloads](#updating-fygc).

**Choose one installation method.** All three give you the same FYGC dashboard and built-in updater.

| Method | When to choose it |
| --- | --- |
| [A. gl-open-repo](#install-through-gl-open-repo) | **Recommended if you use community plugins.** Set up the feed once to install and update plugins by name. |
| [B. LuCI upload](#install-luci) | Choose this for a browser-only installation without SSH or a new software feed. |
| [C. Standalone SSH installer](#install-over-ssh-ipk-or-apk) | Choose this for automatic package selection and offline recovery setup in one command block. |

If you choose LuCI or SSH, you can [add the community repository later](#optional-community-plug-ins)
from FYGC without reinstalling the plug-in.

Prefer a guided installation? Visit the [FYGC Helper website](https://remotetohome.io/tools/fygc/).

<a name="install-through-gl-open-repo"></a>

### Option A — Install through gl-open-repo

1. If you haven't added the [community feed](https://gl-repo.remotetohome.io/) yet,
   read the [requirements](https://gl-repo.remotetohome.io/#requirements) and follow the
   setup steps for your package manager.
   Verify the keyring checksum before installing it. The keyring adds the feed and its
   signing keys to your router.
2. Open **Applications → Plug-ins** in the GL.iNet admin panel.
   Refresh the package list, search for `gl-fygc-helper` and select **Install**.

If you use SSH instead of the Plug-ins page, sign in as root and run the feed command for your
[package manager](#which-package-do-i-need).

| Package manager | Install FYGC |
| --- | --- |
| opkg | `opkg update && opkg install gl-fygc-helper` |
| apk (OP25) | `apk update && apk add gl-fygc-helper` |

Once installed, skip to [After installation](#after-installation).

<a name="tested-models-and-builds"></a>

#### Community repository installation testing

We used **Applications → Plug-ins** in the GL.iNet admin panel to install FYGC
from gl-open-repo and uninstall it on the following routers. We left
**Remove dependencies** off when uninstalling.

| Router | GL.iNet firmware | Package manager |
| --- | --- | --- |
| Beryl AX (GL-MT3000) | 4.5.16 | opkg |
| Slate AX (GL-AXT1800) | 4.8.6 beta 1 | opkg |
| Beryl 7 (GL-MT3600BE) | 4.9.2 | opkg |
| Beryl AX (GL-MT3000) | 4.11.5 | opkg |
| Beryl AX (GL-MT3000) | 4.11.2-op25 beta 1 | apk |

On the OP25 version above, the Plug-ins page can report a successful **Update**
while leaving the old version installed. Use [Update FYGC or SSH](#updating-fygc)
for upgrades.

<a name="install-luci"></a>

### Option B — Upload FYGC through LuCI

Choose **one** of the two packages below for your router.

#### Which package do I need?

In the GL.iNet admin panel, open **System → Advanced Settings → Go To LuCI**, then
**System → Software**. Look for the **Configure** button.
You don't need to click it or change any settings.

| If you see | Download |
| --- | --- |
| **Configure opkg** | [IPK](#install-ipk) |
| **Configure apk** | [APK and the public key](#install-through-luci-op25-routers-apk) |

If you're unsure, [install over SSH](#install-over-ssh-ipk-or-apk). The installer checks
which package manager your router uses and selects the package automatically.

<details>
<summary><strong>What does OP25 mean? Is my router running it?</strong></summary>

OP25 means the firmware is based on OpenWrt 25.12. If you manually installed the OP25
branch, look for **Configure apk**. Follow the button label even if your model is listed below.

In our December 2026 firmware survey, these models had OP25 beta builds alongside
pre-OP25 stable releases. Check LuCI for the firmware actually installed on your router.

| Model | Stable (IPK) | Beta (OP25, APK) |
| --- | --- | --- |
| Flint 4 (BE14000) | 4.9.4 | 4.11.0 beta 7 |
| Slate 7 Pro (BE10000) | 4.8.8 | 4.11.1 beta 3 |
| Beryl 7 (MT3600BE) | 4.9.2 | 4.11.0 beta 2 |
| Brume 3 (MT5000) | 4.9.2 | 4.11.1 beta 2 |

</details>

<a name="install-ipk"></a>

#### Install through LuCI — IPK (all stable and most beta firmware)

1. [Download the v1.2.1 IPK](https://github.com/RemoteToHome-io/gl-fygc-helper/releases/download/v1.2.1/gl-fygc-helper_1.2.1-1_all.ipk) to your computer.
2. In the download folder, run `Get-FileHash .\gl-fygc-helper_1.2.1-1_all.ipk` in Windows
   PowerShell or `shasum -a 256 gl-fygc-helper_1.2.1-1_all.ipk` in macOS Terminal.
   On Linux, use `sha256sum gl-fygc-helper_1.2.1-1_all.ipk`. Compare the result with the value below,
   ignoring capitalization. **Stop if the checksum differs.**

   ```text
   8891115b30fbc9e402d5efab4879de6f6f6991e4413773101936c41ab16e6825
   ```

3. In LuCI, open **System → Software → Upload Package**, select the IPK and confirm installation.

#### Install through LuCI (OP25 routers, APK)

1. Download the [RemoteToHome APK public key](https://remotetohome.io/keys/rth-plugin-apk-2026.pub.pem) and the
   [v1.2.1 APK](https://github.com/RemoteToHome-io/gl-fygc-helper/releases/download/v1.2.1/gl-fygc-helper-1.2.1-r1.apk).
   If your browser displays the key, save the PEM file or copy the entire key including the BEGIN and END lines.
2. In LuCI, open **System → Administration → Repo Public Keys**.
   Drop the PEM file into the box or paste its contents, then select **Add key**.
3. Open **System → Software → Upload Package**, select the APK and confirm installation.

Adding the key lets the router trust other packages signed with it. You can remove the key
from **Repo Public Keys** after installation. To trust the key only for this installation,
use the SSH installer below.
If LuCI reports `UNTRUSTED signature`, check that you selected the APK and imported
the APK key. The [release key](https://remotetohome.io/keys/rth-plugin-release-2026.pub) verifies the SSH installer.

Once installed, skip to [After installation](#after-installation).

<a name="install-over-ssh-ipk-or-apk"></a>

### Option C — Standalone SSH installer (IPK or APK)

The router needs internet access to GitHub. Sign in as root over SSH and paste this block once.

```sh
(
  f=$(mktemp /tmp/fygc.XXXXXX) || exit 1
  trap 'rm -f "$f"' EXIT
  curl -fsSL https://github.com/RemoteToHome-io/gl-fygc-helper/releases/download/v1.2.1/install-gl-fygc-helper.sh -o "$f" &&
  echo "059e3dfef293dccadbeec1d73b845b51ed4eae3459bd85ab1a23eb2a41fec1d7  $f" | sha256sum -c - &&
  sh "$f"
)
```

The command checks the installer checksum. The installer verifies the signed release,
selects the right package for your router and saves both IPK and APK files for
[offline package registration](docs/offline-registration.md).

## After installation

If you rely on GoodPAS (AstroWarp) or Site-to-Site, keep GoodCloud installed.
Removal disconnects active cloud services and discards their local settings.
Reassign the hardware switch first if it controls GoodPAS.
If you use mesh or have a linked GoodCloud account, read the [removal guidance](#before-removal).

1. Reload the GL.iNet admin panel and open **FYGC Helper**.
   If you opened the compact view, select **Manage GoodCloud**.
2. If you see **Prepare permissions**, review and confirm this [security change](#prepare-permissions) first.
3. Select **Remove GoodCloud** and review the components listed.
4. Select **Confirm removal**. When you see **GoodCloud removed**, select **Reload admin page**.
   If you see **Files for review** instead, leave FYGC installed and follow
   [FYGC-104](docs/troubleshooting.md#fygc-104). Some controls may be unavailable.

After installing through gl-open-repo, LuCI, opkg or apk, give FYGC up to two minutes to finish
downloading recovery files, then reopen it and check for warnings. You can also
[check recovery readiness over SSH](docs/offline-registration.md#check-recovery-readiness)
before upgrading firmware. If the only warning is a missing or outdated offline installer,
select **Update FYGC** if offered. This can also install a newer stable release.
If verification failed, follow [FYGC-305](docs/troubleshooting.md#fygc-305).

<details>
<summary>Verify the SSH installer signature manually</summary>

For the SSH installer, you can also verify its signature yourself.

1. Download `install-gl-fygc-helper.sh` and `install-gl-fygc-helper.sh.sig` from the
   [latest stable release](https://github.com/RemoteToHome-io/gl-fygc-helper/releases/latest).
2. Open [RemoteToHome’s FYGC verification page](https://remotetohome.io/tools/fygc/).
   Confirm the release version, download [rth-plugin-release-2026.pub](https://remotetohome.io/keys/rth-plugin-release-2026.pub)
   and copy the **installer** SHA-256 from that page.
3. On the router, run `mkdir -m 700 /tmp/fygc-install`. If it fails, stop and inspect the
   directory. Transfer all three files there over SSH.
4. On the router, replace `PASTE_INSTALLER_SHA256_HERE` with the installer checksum from
   step 2 and run the following commands. The installer runs only if both checks succeed.

```sh
cd /tmp/fygc-install &&
printf '%s  %s\n' 'PASTE_INSTALLER_SHA256_HERE' install-gl-fygc-helper.sh | sha256sum -c - &&
usign -V -p rth-plugin-release-2026.pub -m install-gl-fygc-helper.sh &&
sh install-gl-fygc-helper.sh
```

If verification fails, stop and check the files and release version.

</details>

### Optional community plug-ins

If you installed FYGC through LuCI or SSH, you can add
[gl-open-repo](https://gl-repo.remotetohome.io/) without running another setup script.
Open **FYGC Helper → Community plug-ins (optional)** below the update settings.
Select **Add repository**, review the trust notice and select **Confirm addition**.
Skip this if you only want FYGC. Its built-in updater works independently.

This installs the bundled keyring, adds a third-party package source and refreshes
the lists for **all** configured sources. It may also install a newer keyring from the feed.
Each provider can see your public IP address.
Only proceed if you trust RemoteToHome to provide optional software packages for your router.
Some versions of opkg may skip package index signature checks.
You can then find community packages under **Applications → Plug-ins**.

If the source is already configured, disabled or missing its keyring registration, FYGC leaves it
alone. Follow the [repository setup guide](https://gl-repo.remotetohome.io/#setup)
to review it. If the package list was unavailable, check your connection and refresh
the lists before installing anything. Deleting FYGC leaves the repository and keys in place.

## Troubleshooting

Select the **FYGC code** in the dashboard to see what happened and what to do next.
You can also [browse all error codes and recovery steps](docs/troubleshooting.md).

For example, [FYGC-102](docs/troubleshooting.md#fygc-102) means GoodCloud removal was interrupted.
Leave FYGC installed and select **Check status** if no recovery options appear.

[![FYGC Helper showing the FYGC-102 troubleshooting link below Resume removal](docs/images/fygc-102.png)](docs/troubleshooting.md#fygc-102)

If **Need help with FYGC?** appears, open it and select **Copy diagnostic details** if available.
[Submit a GitHub issue to the FYGC maintainers](https://github.com/RemoteToHome-io/gl-fygc-helper/issues/new?template=fygc-help.yml).
[See how to fill out the form](docs/troubleshooting.md#getting-help-from-remotetohome).
Reports are public. Review the details before posting. Nothing is sent automatically.

Prefer a walkthrough? [Copy a prompt for ChatGPT or Claude](docs/troubleshooting.md#step-by-step-help-with-chatgpt-or-claude)
to get help with the buttons you see on your screen.

## What changes

The helper manages GL.iNet Account, GoodCloud, the remote terminal, Site-to-Site and GoodPAS
(formerly AstroWarp) as a group. Available components depend on the firmware.

- **GoodCloud removed** means the helper verified removal. You can still manage the router locally.
  The helper can repeat removal after a supported firmware upgrade with Keep Settings enabled.
- **GoodCloud installed** means the files are present. Individual services may be disabled.
- If a change was interrupted, wait and select **Check status**. FYGC offers recovery
  actions when it can verify the saved files and current router state.

### Targeted packages

FYGC uses the file lists of the packages present on your router to identify what to remove.
It leaves the package records intact, so your package manager may still show these packages
as installed. For example, `gl-sdk4-cloud` is the package that supplies the GoodCloud
executable `/usr/bin/gl-cloud`.

| Component | Packages |
| --- | --- |
| GoodCloud and MQTT messaging | `gl-sdk4-cloud`, `gl-sdk4-ui-cloud`, `lua-eco-mqtt` |
| GL.iNet Account | `gl-sdk4-ui-account` |
| Remote terminal | `gl-sdk4-rtty`, `rtty-openssl` |
| Site-to-Site | `gl-sdk4-s2s` |
| GoodPAS (formerly AstroWarp) | `aw-s2s`, `mptun-core`, `gl-sdk4-p2p-daemon`, `gl-sdk4-ui-goodpas`, `gl-sdk4-ui-astrowarp` |

On some firmware, `v2ray-core` supplies the GoodPAS executable. FYGC targets that package
**only if its file list includes `/usr/bin/mptun`**.

<details>
<summary>Which files does FYGC remove?</summary>

This list combines paths from multiple firmware
versions, so your router may have different files or startup link numbers.
From v1.1.0, FYGC can remove an old `/etc/config/mptun` even if the tunnel setting is on.
This applies when the file is absent from the current firmware and neither the live nor the
firmware package lists claim it. Restore will not bring that file back. If another package
owns the configuration, FYGC leaves it in place. A retained tunnel setting must be readable
and off for removal to proceed.

**Files for review.** FYGC can remove an obsolete, unowned `/etc/init.d/mptun` if it matches
a known firmware copy. It leaves unrecognized copies of that script or `/usr/bin/mptun`
outside the targeted packages in place for review.
When the safety checks pass, FYGC removes the other cloud components and continues
protecting them across supported upgrades with **Keep Settings** enabled.

A firmware upgrade may have left the file behind. Another program, including malware,
could also have added or changed it. Use **Copy SHA-256** in the dashboard or
`gl-fygc-helper status` over SSH to get the current checksum when available.
FYGC also warns you if it sees the unrecognized program running or finds an
mptun startup or shutdown link, even if the linked script is missing.
If FYGC can verify the running service, you can [stop it or stop it and disable startup](docs/troubleshooting.md#fygc-105).
Connect locally first. Stopping the program can interrupt a tunnel. Both options leave the executable in place.

**Through v1.0.9** — If the saved tunnel configuration no longer belongs to a single recognized cloud package,
FYGC leaves the live configuration alone and preserves the old recovery journal
privately in `/etc/gl-fygc-conflicts/` during restore. The dashboard tells you
before you confirm. The archive may contain credentials and stays on the
router after you delete FYGC. FYGC won't overwrite an existing archive.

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

Keep Settings can carry an old AstroWarp scan into firmware that no longer includes it.
Starting with FYGC 1.0.5, removal can clean up that leftover if the firmware image lacks
the file and no installed package lists it. FYGC checks the known GL checksum, file and
directory ownership and permissions, and the active schedule before removing it.
Restoring GoodCloud leaves that obsolete job out. **Restore GoodCloud before downgrading FYGC.**
Restoring with FYGC 1.0.4 or earlier can bring the old scan back.

If FYGC can isolate an unrecognized leftover scan, you can [back it up and disable it](docs/troubleshooting.md#fygc-108)
before continuing removal. Otherwise leave scheduled tasks intact and include your model,
firmware and upgrade history when asking for help.

</details>

<a name="retained-scan"></a>
<details>
<summary>When to restart after an AstroWarp scan warning (SSH)</summary>

After updating from an older FYGC version with a retained scan, check
`gl-fygc-helper status` before retrying the update. If 1.0.5 or later is installed and
`fygc removed` appears alongside `cron aw_arp_scan unresolved` or `state removed`,
reboot to let FYGC check and retire the old job. Check status and
`gl-fygc-helper verify` again. If the warning persists or FYGC reports a repair
is needed, leave FYGC installed and [submit a GitHub issue](https://github.com/RemoteToHome-io/gl-fygc-helper/issues/new?template=fygc-help.yml).

</details>

## Changing the setting

Connect locally and keep a current backup. Removing cloud services can disconnect anyone using them.

<details>
<summary>What does the original Cloud Services menu look like?</summary>

On GL-MT3000 firmware 4.11.5, the stock menu contains GL.iNet Account, GoodCloud and
GoodPAS. Other firmware versions may group these services differently.

![Stock Cloud Services menu on the GL-MT3000 with firmware 4.11.5](docs/images/mt3000-4.11.5-stock.jpg)

</details>

- **Applications menu** — Choose **FYGC Helper** just below GoodCloud. After removal and a
  reload, choose **GoodCloud** with the crossed-out cloud in the same submenu.
- **Cloud Services menu** — Choose **FYGC Helper** or the **FYGC** header button when GL’s
  controls are present. After removal and a reload, select the crossed-out cloud in the
  header. If the header button is unavailable, use **Cloud Services** in the sidebar.

<a name="prepare-permissions"></a>

**Why does FYGC ask to prepare permissions?** With `0775`, members of the group that owns
`/etc` can add or delete files directly in that folder. FYGC tightens security by switching
to `0755`, so only the owner (`root`) has that permission. Files and folders inside `/etc`
keep their existing permissions.

**Prepare permissions** leaves GoodCloud installed. Removal requires separate confirmation.
Restoring GoodCloud leaves `0755` in place. While GoodCloud is removed, FYGC may reapply
`0755` if a supported upgrade with **Keep Settings** enabled resets `/etc` to `0775`.

<a name="before-removal"></a>

**Removing GoodCloud from your device does not remove an existing account binding in the online
GoodCloud platform. Enabling GoodCloud again may reconnect it to the previously linked account.**

**Before removing GoodCloud**, connect locally by Wi-Fi or Ethernet. Reassign the hardware
switch if it controls GoodPAS. Removal stops active cloud services and discards settings in
the files FYGC removes. Settings stored elsewhere may remain. Finish removal before restoring.
If interrupted, FYGC may resume removal at startup, even on a router still linked online.

**Restore GoodCloud** uses the current firmware’s files with remote access off. FYGC restores
verified startup links for GoodCloud, Site-to-Site and AstroWarp when present. It skips one-time
setup scripts and leaves remote terminal and alarm startup off. Before enabling AstroWarp,
check which connections it can use. Defaults may allow a metered connection you previously excluded.

**Using local mesh?** FYGC leaves local mesh and Dynamic DNS settings unchanged. Mesh alone
does not block removal. We have a user report of mesh continuing to work after removal.
We have not verified pairing or role changes on a mesh pair.

**Upgrading from v1.0.x?** FYGC can use a completed, verified removal record. You do not need to
remove GoodCloud again. Reapplying removal or restoring GoodCloud clears verified old settings,
including during startup. FYGC also tries to delete verified conflict archives.
Restore GoodCloud before downgrading FYGC because older releases cannot
read the new removal marker.

If FYGC finds an unfamiliar executable in an old backup, it keeps a private copy in
`/etc/gl-fygc-evidence/` and reports the original path and SHA-256. FYGC never reinstalls
that copy. Keep it private while you investigate. A checksum difference alone does not prove malware.

<details>
<summary>Preview removal over SSH</summary>

Run `/usr/bin/gl-fygc-helper remove --yes --dry-run`. Keep `--dry-run` in the preview.
On a first installation, if `/etc` permissions block the preview, run
`/usr/bin/gl-fygc-helper prepare --dry-run`. If it only changes `/etc` from `0775` to `0755`,
select **Prepare permissions** in the dashboard, review the [permission change](#prepare-permissions)
and select **Confirm permissions**. Repeat the removal preview before proceeding.
If you already started removal or see a different warning, stop and follow the
[dashboard code](docs/troubleshooting.md).

Only run `/usr/bin/gl-fygc-helper remove --yes` if you accept the plan, have a backup and
can reach the router locally. Previous confirmation applies only to the original removal.

</details>

The panel lists the main services. The SSH preview also lists the supporting files.
Read the confirmation and keep the tab open until the change finishes.

Restoring GoodCloud stops automatic removal. Review account ownership and remote access settings
before enabling services. Reload the dashboard to refresh the vendor menus.

If your firmware includes the GoodPAS scan job, FYGC restores it to the schedule.
If the schedule check fails, leave FYGC installed and follow [FYGC-107](docs/troubleshooting.md#fygc-107).

**Upgrading older firmware?** Update FYGC first. FYGC recognizes changes to
the cloud, MQTT and AstroWarp files across firmware upgrades. See the
[tested upgrade paths](#firmware-compatibility-and-testing).
Check the FYGC panel after each upgrade. If FYGC reports a recovery problem,
leave it installed and follow the [troubleshooting guide](docs/troubleshooting.md).

<details>
<summary>How to recover after a firmware upgrade</summary>

Switching firmware branches can also change package managers. Review
[registration recovery](docs/offline-registration.md) before relying on Keep Settings.

If GoodCloud returns after a **Keep Settings** upgrade, leave FYGC installed
and open the dashboard from a local connection. Back up your settings first.
If you see [FYGC-120](docs/troubleshooting.md#fygc-120), select **Repair permissions
and reapply** when offered. If FYGC reports an [unfinished recovery file](docs/troubleshooting.md#pending-checkpoint),
resolve that warning before trying to update or repair the offline installer.

After Keep Settings, FYGC can use its [signed offline cache](docs/offline-registration.md)
to register the same version with the new package manager. If the cache is missing or outdated,
check [FYGC-305](docs/troubleshooting.md#fygc-305).

If removal or restoration stops, connect locally and select **Check status**. Follow
[Resume removal](docs/troubleshooting.md#fygc-102) or
[Retry restoration](docs/troubleshooting.md#fygc-103) when offered. If an older version
started the operation, leave FYGC installed and follow the warning before upgrading again.

If the dashboard disappears after an upgrade, connect over SSH. Running
`gl-fygc-helper guard-ui` can disable FYGC’s dashboard integration when required GL files are missing or
its configuration prevents nginx from passing validation. This does not
restore GoodCloud or reload nginx. Keep SSH open and follow the
[recovery instructions](packaging/README.md#interrupted-operations).

</details>

## Updating FYGC

Follow the [guidance for any dashboard warning](docs/troubleshooting.md) before selecting
**Update FYGC**. Postpone firmware upgrades until warnings clear.
After selecting **Update FYGC**, wait for it to finish,
reload the admin page and check the status before proceeding. An update cannot help
if a firmware installation has already removed FYGC.

An FYGC update can succeed even if the other package format fails to download. If the
dashboard warns about the offline installer cache, [check recovery readiness](docs/offline-registration.md#check-recovery-readiness)
before upgrading firmware. The cache restores the package manager entry. It does
not contain your cloud settings.

**Updating an installed copy through gl-open-repo on OP25?** On the MT3000 with
4.11.2-op25 beta 1, use SSH for feed upgrades. The GL Plug-ins page reported success
but left the old version installed in our test. FYGC 1.0.1’s updater or a manual file installation can also pin
FYGC to one version, causing `apk upgrade` to skip it.

With the [community feed](#install-through-gl-open-repo) configured, run these commands
over SSH one at a time.
Stop if a command fails. After refreshing the package list, `apk add` clears any
file pin so `apk upgrade` can update FYGC by name.

```sh
apk update
apk add gl-fygc-helper
apk upgrade gl-fygc-helper
apk list --installed gl-fygc-helper
```

Compare the installed version with the [feed catalog](https://github.com/RemoteToHome-io/gl-open-repo#what-is-in-the-feed).
If the installed version is older, check the feed refresh output and [report a feed issue](https://github.com/RemoteToHome-io/gl-open-repo/issues)
if the problem persists. If it is newer, keep it. Reload the admin page and check FYGC for warnings.

You can use **Update FYGC** without a feed. If you do this from 1.0.1, use the full
sequence above the next time you upgrade through the feed.

In the full management panel, choose an update mode and select **Save**.
Automatic installation lets the release signer deliver code that runs as root
on your router. FYGC has no automatic rollback. If you suspect a signing key
has been compromised, stop daily checks, avoid manual updates and verify
recovery instructions independently before installing another build.

| Mode | When FYGC checks for updates | What happens when a newer stable release is available |
| --- | --- | --- |
| Manual only (default) | When you select **Update FYGC** | Checks and installs in one step. |
| Check daily and notify | Daily | An amber dot on the cloud icon or FYGC control signals an available update. Review the release notes, then select **Update FYGC** to install. |
| Check and install daily | Daily | FYGC verifies and installs the update automatically. It does not reboot the router. |

**Offline recovery in all modes, including Manual.** Starting with v1.0.8, installing
through gl-open-repo, LuCI, opkg or apk can fill a missing recovery cache. Package upgrades can also
refresh an outdated cache. FYGC makes at most one background attempt per installation
to fetch the signed manifest, its signature and both the IPK and APK from GitHub
for the exact version installed. It verifies both packages before saving them.
This does not check for newer versions, install software or change your update settings.

FYGC can do this when it verifies that the original cloud files are present or
that FYGC removed them. If another tool removed some files, resolve the dashboard
warning first. If the router is offline or busy, installation can still succeed without the cache.
There is no scheduled retry. Follow [FYGC-305](docs/troubleshooting.md#fygc-305)
if the warning remains. [How offline recovery works](docs/offline-registration.md#fygc-integration).

**A red dot takes priority over amber.** Open FYGC to review a firmware warning or
repair instructions.

Both daily modes can show a signed firmware compatibility warning the next time
you open the admin page. A warning can appear even when FYGC is current. Check
the release guidance before upgrading router firmware. The browser remembers
which warnings it has shown. Select **Manual only** and save to stop background
checks and clear the cached result. The first background check normally starts
about two minutes after you opt in. If a check is already cached, FYGC waits
until the next check is due. If the last successful check was more than 48 hours
ago, the panel shows an overdue warning. Check connectivity and save the mode
again to restart checks. Use **Update FYGC** for an immediate check and install.

If FYGC cannot verify its update settings, select **Check status**.
If the warning returns, follow [FYGC-301](docs/troubleshooting.md#fygc-301).

<a name="manual-settings-recovery"></a>
<details>
<summary>Optional SSH recovery for FYGC-301</summary>

Use this only for unreadable update settings on an otherwise working installation.
If an update was interrupted, you saw a repair warning, or you are unsure, stop and
[report the issue](https://github.com/RemoteToHome-io/gl-fygc-helper/issues/new?template=fygc-help.yml).
Switching to Manual clears the update record, including any repair warning.

1. Wait for all installations and upgrades to finish. Connect locally over SSH as root.
2. Run `gl-fygc-helper status`. Check that the state is `stock` or `removed`, as expected,
   and registration is `present`. Compare the helper version with the installed version in
   `opkg list-installed gl-fygc-helper` or, on OP25, `apk list --installed gl-fygc-helper`.
   Ignore the package revision at the end. Stop if any result is missing or unexpected.
3. Run `gl-fygc-helper verify-package && echo "Package verified"`. Continue only if you see
   **Package verified** and no errors.
4. Run `gl-fygc-helper preferences manual`. Check `gl-fygc-helper status` again and reopen
   FYGC. If an error appears or FYGC-301 remains, report it using the link above.
   Leave file permissions alone. Daily checks stay off until you select another mode.

</details>

<details>
<summary>What does a firmware warning look like?</summary>

The examples below simulate an available update and a firmware warning.

| Update available | Warning |
| --- | --- |
| ![Amber dot on the crossed-out cloud](docs/images/mt3000-4.11.5-update-dot.jpg) | ![Red dot on the crossed-out cloud](docs/images/mt3000-4.11.5-warning-dot.jpg) |

![FYGC showing a test firmware warning and an available update with GoodCloud removed](docs/images/mt3000-4.11.5-warning.jpg)

</details>

Opening the panel reads the router's local status. A check for newer versions sends
no router identifier, model, configuration or installed version. A recovery download
requests the installed version by name, including after an automatic update. GitHub and its download
providers can see the connection’s public IP address. This may be your WAN IP
even when a VPN is active. Select **Manual only** to stop
scheduled checks. Release notes open only when selected.

If the update result is unclear, check [FYGC-303](docs/troubleshooting.md#fygc-303).
For an installation repair warning, see [FYGC-304](docs/troubleshooting.md#fygc-304).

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

A removal marker created by v1.1.0 or later contains no previous cloud settings.
Older recovery files can contain credentials.

To put GoodCloud back now, choose **Restore GoodCloud** before deleting FYGC. If you delete
FYGC while GoodCloud is removed, its private recovery files remain in `/etc/gl-fygc-helper/`.
The first-install script refuses to overwrite these files or an existing
`/etc/gl-fygc-conflicts/` archive. Do not delete them to bypass that check.
Back them up privately and get help with recovery before reinstalling.
Through v1.0.9, deletion leaves any conflict archive on the router. It can contain credentials.
FYGC never includes the conflict archive in its Keep Settings lists. Deleting FYGC
also removes its Keep Settings protection for `/etc/gl-fygc-helper/`.

If deletion stops partway through, the menu may already be gone. Check
`gl-fygc-helper purge --dry-run` over SSH before retrying. A missing menu alone
does not confirm deletion.

## Factory reset and remote access

A factory reset removes FYGC, its startup protection and its recovery data.
The cloud components included in your firmware return to their default state.

**Review remote access settings before enabling GoodCloud.** After a reset or firmware
upgrade, the SSH and web access options for the remote terminal (RTTY) may be enabled even
when the service is stopped. Turn off any options you don’t need.

## Credits and licence

FYGC Helper is a project from [RemoteToHome](https://remotetohome.io/).

RemoteToHome Consulting (RTH) is a security consultancy offering affordable Networking, VPN & IT
solutions for digital nomads, expats and small business.

This is a community project. It is not affiliated with or endorsed by GL.iNet.

Thanks to [Thaad-QR](https://github.com/Thaad-QR/glinet-remove-goodcloud)
for sharing field observations about GoodCloud removal on the GL-E5800.
FYGC Helper is an independent implementation and uses no code from that project.

Licensed under [GPL-3.0-or-later](LICENSE).
