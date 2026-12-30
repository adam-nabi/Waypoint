# Install Waypoint

**If someone sent you a signed Waypoint One invitation**, follow their installation link. Open Waypoint, tap **Pair on this iPhone** on iOS 27 and follow the prompts. Choose a pin on Wi-Fi and tap **Teleport**. Allow the Waypoint Local VPN when iOS asks. Tap **Stop** when finished. Verify your real location in Maps before navigating.

**If you have the public download**, choose Waypoint.ipa for free signing. Start below. The separate WaypointOne.ipa is for developers with Network Extension provisioning. Both downloads require signing.

## Free installation on iOS 27

[Download the latest IPA](https://github.com/adam-nabi/Waypoint/releases/latest/download/Waypoint.ipa) · [Release details](https://github.com/adam-nabi/Waypoint/releases/latest) · [Source code](https://github.com/adam-nabi/Waypoint)

Waypoint is a free location simulator for testing. It can change the location other apps receive. Stop it and check your real position in Maps before navigating. The IPA needs signing. Opening it in Files alone will not install it.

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

### First time?

1. On Wi-Fi, install [WireGuard](https://apps.apple.com/app/id1441195209) and [a-Shell mini](https://apps.apple.com/app/id1543537943).
2. Download [Loopback.conf from SideInstaller](https://sideinstaller.net/loopback). In WireGuard tap **+ → Create from file or archive**, choose the file and enable Loopback.
3. Follow [siboot’s setup guide](https://github.com/FrizzleM/siboot/blob/main/ashell/README.md#running-it) to install siboot in a-Shell mini. Review the third-party tools before running them. Allow Local Network and enable Developer Mode when prompted. Developer Mode reduces device protections. Only proceed on a device you control.
4. Use **Custom .ipa** and the link above. Pair with siboot and sign using your own account. Keep credentials, pairing records and verification codes private. No paid certificate is required.
5. Close a-Shell mini completely so Waypoint can use Loopback. Open Waypoint and choose **Pair on this iPhone**. In **Settings → Privacy & Security → Developer Mode**, choose **Pair with Locus** and enter the code shown by Waypoint. Locus is the pairing name.
6. Allow Local Network for Waypoint. Keep Loopback on and try the first teleport on Wi-Fi. Check Apple Maps, then tap **Stop** and check Maps again.

On iOS 18–26, initial pairing needs a computer. Use the [upstream pairing guide](https://github.com/ChrisMack32/Locus/blob/main/SETUP.md) for the Remote Pairing file. Never send it to anyone.

## Keep Waypoint current

From 1.0.8, Waypoint checks on launch and when reopened after six hours. With automatic downloads enabled it checks the IPA against the release checksum. In **Settings → Updates**, stop any simulation before tapping **Update with siboot**. This opens a-Shell mini and asks siboot to fetch that version again and sign it. To use the checked file directly, choose **Save or share verified IPA** and import it into your signer.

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


## Automatic Loopback for free installations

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
