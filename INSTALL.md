# Install Waypoint

## First install on iOS 27

1. Connect to Wi-Fi. Get [WireGuard](https://apps.apple.com/app/id1441195209) and [a-Shell mini](https://apps.apple.com/app/id1543537943).
2. Download [Loopback.conf](https://sideinstaller.net/loopback). Open WireGuard, tap **+ → Create from file or archive**, select the file and switch Loopback on.
3. Open a-Shell mini. Copy the entire line below, paste it and press Return. It sets up siboot if needed, then starts installing the latest Waypoint build. [Review the installer](install.sh) and [siboot setup](https://github.com/FrizzleM/siboot/blob/main/ashell/README.md#running-it) before running it.

```sh
curl -fsSL https://raw.githubusercontent.com/adam-nabi/Waypoint/main/install.sh | sh
```

4. Follow the pairing and signing prompts. Allow Local Network and enable Developer Mode if requested. Developer Mode reduces device protections. Keep codes and pairing files private.
5. Close a-Shell mini completely. Open Waypoint → **Pair on this iPhone**. In iPhone Settings → Privacy & Security → Developer Mode, select **Locus** and enter the code shown in Waypoint.
6. Allow Local Network for Waypoint. Choose a pin and tap **Teleport**. Tap **Stop** when done and check your real position in Maps before navigating.

On iOS 18–26, initial pairing needs a computer. See the [pairing guide](https://github.com/ChrisMack32/Locus/blob/main/SETUP.md).

### Already have siboot?

On Wi-Fi, enable WireGuard Loopback. Stop any simulation and close Waypoint. Paste this one line at the a-Shell mini terminal prompt and press Return.

```sh
siboot install https://github.com/adam-nabi/Waypoint/releases/latest/download/Waypoint.ipa
```

Follow the signing prompts. For updates keep the app installed and use your original signing account and bundle ID.

**Prefer the installer screen?** In siboot choose **Custom .ipa**. Paste only this link into the download field, then tap **Get** and install.

```text
https://github.com/adam-nabi/Waypoint/releases/latest/download/Waypoint.ipa
```

## Update without removing Waypoint

If you already have Waypoint installed, stay on your existing channel. Stop simulation, connect Loopback on Wi-Fi, and use Settings → Update now → Install with siboot. On 1.0.17 use Settings → Software update → Done → Manual installation options → Update with siboot. Older versions may show Check now or Update with siboot directly. Confirm the existing account and app identifier. Do not delete the app or change its ID.

From 1.0.17 the optional [on-device trial](UPGRADE-TRIAL.md) can test the connection without signing or replacing an app. Keeping siboot for installation remains supported. Personal signing profiles still expire.

## Keep Waypoint current

Starting with 1.0.18, the Updates section shows the current channel (Public) and Update now. The channel uses the existing GitHub release feed. After checking, More options includes download preferences, preset recovery and the experimental installer.

From 1.0.13, **Auto-download updates** checks on launch and requests background time from iOS every six hours. Timing depends on iOS and Background App Refresh. Allow notifications for a reminder once a new release is ready. Open the app normally after a force quit.

In 1.0.15, **Settings → Software update** checks and applies live content inside Waypoint. The full-screen view blocks map input while checking. Restore the previous set of presets in Settings to pause automatic downloads. Checking manually fetches current content again. Both packaging options include the same features without a subscription.

Native releases download and verify separately. The screen lists the installed version and never replaces the running executable. For the external Loopback build, stop any simulation, enable Loopback on Wi-Fi and choose **Settings → Manual installation options → Update with siboot**. This opens siboot to fetch the same version for signing. Complete any prompts. To use the checked file directly, choose **Settings → Save or share verified IPA**.

Waypoint One downloads its own separate build. The publisher must sign the app and its VPN extension. Use the same distribution channel for each update.

### Optional scheduled updates with siboot

In Apple Shortcuts create a shortcut with these actions. Run it first while unlocked on Wi-Fi with Waypoint stopped.

1. **Check for Waypoint Update** from Waypoint.
2. **If** the result is true, **Set VPN** to connect Loopback, then **Wait** 3 seconds.
3. Inside that If, add **Execute Command** from a-Shell mini with **Open the app to execute the commands** enabled. Paste the one-line siboot command above. End the If.
4. In Automation, choose a daily time when you normally have Wi-Fi, select **Run Immediately**, and run that shortcut.

The check skips active sessions. The installer opens for new builds and can require an unlocked phone or approval. If a prompt is missed, open Waypoint settings to retry. The scheduled command fetches the latest public release at execution time.

**Signing renewal is separate.** Free signatures normally last seven days. Follow [siboot’s daily refresh instructions](https://github.com/FrizzleM/siboot/blob/main/ashell/README.md#refreshing-from-shortcuts) to renew them even when no new version is published.

### Already use another signer?

In siboot **Tools → Sources** or a compatible SideStore source manager, add this feed once and select Waypoint. Keep using the same signer for updates.

```text
https://github.com/adam-nabi/Waypoint/releases/latest/download/source.json
```

If the installer cannot connect, close Waypoint and other loopback helpers, reconnect Loopback on Wi-Fi and retry. After installation close the installer before opening Waypoint. Keep your existing app and pairing.


## Automatic Loopback with WireGuard

Open Shortcuts and create these two shortcuts. For each one add **Set VPN**, select **Loopback**, then add **Open App** and select **Waypoint**.

| Shortcut name | Set VPN action |
| --- | --- |
| Waypoint On | Connect |
| Waypoint Off | Disconnect |

Turn Loopback off, then enable **Waypoint → Settings → Session VPN → Use my Loopback shortcuts**. Start a session in Waypoint. When finished, tap Stop. Keep the app open for the switch. If the timer ends in the background, reopen Waypoint. If you force-close or cancel Shortcuts, check WireGuard and disconnect manually. Waypoint leaves a manually connected VPN under your control.

## For the publisher of Waypoint One

Use a developer account with Network Extensions enabled on both the main app ID and its .tunnel extension. Both must be signed and provisioned for the target devices. A public unsigned IPA does not provide a signing identity or device enrollment.

On a Mac with Xcode and XcodeGen, run `bash fetch-library.sh`, then `xcodegen generate --spec standalone.yml`. Open WaypointStandalone.xcodeproj, set WAYPOINT_ID to your registered bundle ID, choose the same team for both targets and build the WaypointOne scheme. Update using the same distribution channel. Never distribute pairing files. Test start, Stop, timeout, denied VPN permission and restoration on a physical iPhone before sharing.

The experimental extension uses a local route to 10.7.0.1 only. It requests shutdown on Stop and after 90 seconds without local TCP traffic. A finished route holds the final location until Stop or the session timer. A VPN disconnect alone does not guarantee location restoration.
