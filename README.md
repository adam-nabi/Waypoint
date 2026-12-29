# Waypoint for iPhone

**[Install Waypoint or set up updates](INSTALL.md)** · [Latest IPA](https://github.com/adam-nabi/Waypoint/releases/latest/download/Waypoint.ipa) · [Release notes](https://github.com/adam-nabi/Waypoint/releases/latest)

Native source fork of ChrisMack32/Locus v1.0.3, MIT. The pairing host still appears as Locus. The previous Windows server is no longer required. Physical-device compatibility remains under test. UPSTREAM.md and SETUP.md describe the original app. Their App Store link for LocalDevVPN is obsolete.

The fork adds decimal coordinate entry (type 45.67, -111.05 and press Search), removes the 20-entry recent history cap, keeps favorites manual and updates tunnel guidance. All history stays in app storage until removed. There is no use meter.

## Build

Run `bash fetch-library.sh` once, then open Locus.xcodeproj with Xcode 27.2 or compatible on macOS. Select the Locus target, your signing team and a unique bundle ID. Build for a real iPhone. Alternatively put the contents of this folder including .github in a private GitHub repository and run Build Waypoint from Actions. The artifact contains an unsigned IPA that requires a compatible signer. Hosted runner availability, charges and SDK version depend on the account. The bundled idevice static library comes from the upstream release source.

## On iOS 27

After signing and installing, enable Developer Mode. In the app choose Pair on this iPhone and start pairing. Allow local network. In Settings > Privacy & Security > Developer Mode > Pair with Host select Locus. Only enter your passcode at the iOS system prompt, then enter the app's six-digit code. Never share pairing records. Older iOS versions require initial computer pairing.

On Wi-Fi connect LocalDevVPN if previously obtained. Otherwise use WireGuard with SideInstaller’s Loopback.conf. Close a-Shell, SideInstaller and SideStore before using Waypoint. See https://sideinstaller.net/loopback. WireGuard alone is insufficient. Confirm the tunnel routes 10.7.0.1 locally. Continue setup and choose a pin, then Teleport. Check Maps. Stop simulation before closing and verify real location returns. Restart if necessary. Do not rely on simulated positioning for navigation. Disable Developer Mode when finished.

## Controls in this revision

Choose **High-speed drive** from the map travel menu or the route planner’s Travel picker for simulated high-speed driving. Adjust the driving speed slider from 100 to 10,000 mph in 100 mph steps. Routes use the selected speed and the joystick reaches it at full deflection. Choose **Drive** to restore normal speed controls.

Tap the map or search for a place. Use the bookmark on the pin card to save it. The clock opens history and bookmarks. The large Teleport button sends the selected pin. Stop requests real GPS and cancels current playback. Future schedules remain queued until you cancel them in Routes.

The right-side route button opens the planner. Choose the start pin, dismiss the planner, pick the destination and return to set the end. Choose **Build direct route** to cross any terrain without road directions, then **Follow route**. You can also build a road route, or draw points using the pencil and select Use drawn path. Walking and running use footpath directions. Cycling uses cycling speed with car directions. Use GPX or a drawn path for bike-specific paths. Progress counts route segments. When the route finishes, the final point stays active until Stop or the timer expires.

Tap the timer for automatic stop. Set this before scheduling a route. The schedule saves a copy of the path, mode, speed and timer. A new scheduled trip replaces the current one. Trips more than a minute late are skipped. Reopen the app if suspended. The timer sends a clear request, which can fail if connectivity drops. A timer cannot guarantee restoration when iOS suspends or terminates the app.

## Checks

Run bash Tests/check.sh with Swift 6.2 or compatible. The checks parse all app sources, execute scheduling tests and compile session code against mock device services. They verify route progression, cancellation, pause, resume, automatic stop, refresh after network changes, GPX handling and history retention. These checks passed on Linux. They do not type-check SwiftUI, build the iPhone target, or validate actual pairing or GPS behavior.

The manual Build Waypoint workflow performs these checks and an unsigned Xcode build. The runner needs an iOS SDK supporting Liquid Glass (Xcode 26 or later). Include the hidden .github directory at the repository root. Never commit personal pairing records, provisioning profiles or signing keys.

## Device acceptance checks still needed

1. On a trusted test phone, pair and connect the tunnel. Confirm the pin in Apple Maps, then confirm Stop restores the real fix.
2. Test a short drawn route and pause, resume and cancel it. Check that movement stays stopped.
3. Schedule a route two minutes ahead with a one-minute stop timer. Check it first in the foreground, then separately while locked.
4. Switch from Wi-Fi to cellular, confirm the status and Maps fix, and check Stop. Repeat with a cellular-only launch. Neither case is confirmed.

## Source and licensing

This distribution links [SideStore EMProxy v0.9.3](https://github.com/SideStore/em_proxy/tree/v0.9.3) under GNU AGPLv3. The combined application is distributed under AGPLv3 (COPYING). Locus retains its original MIT notice (LICENSE). The linked EMProxy source, Cargo.lock and build scripts are in the tagged repository. The unmodified library is fetched by fetch-library.sh. [Download its corresponding source](https://codeload.github.com/SideStore/em_proxy/zip/refs/tags/v0.9.3).

## In-place updates

On Wi-Fi with Loopback enabled, stop simulation and close Waypoint. In a-Shell mini at the terminal prompt run the following command. Use the same Apple team and bundle identifier. Keep the old app installed.

    siboot install https://github.com/adam-nabi/Waypoint/releases/latest/download/Waypoint.ipa

Starting with 1.0.5, Waypoint checks the GitHub release feed at launch and when returning to the foreground, with a six-hour interval within a session. Disable this in Settings if desired. The request sends no coordinates or pairing data. Installation requires your signer. For siboot Tools → Sources, add https://github.com/adam-nabi/Waypoint/releases/latest/download/source.json

Maintainers should increment MARKETING_VERSION and CURRENT_PROJECT_VERSION before publishing. Each new version is released once after passing CI. Existing release assets are never replaced.

### Cellular start in 1.0.7 (experimental)

With WireGuard Loopback on and other loopback helpers closed, choose a pin while online. To try a start without Wi-Fi, briefly switch Cellular Data off, wait three seconds, tap Teleport, then restore data regardless of the result. Check Maps. The WireGuard route and iOS pairing service must remain available locally. Use Wi-Fi if they do not.

For repeat starts, create an Apple shortcut with these actions in order. Use it only when cellular data is initially on.

1. Set Cellular Data off
2. Wait 3 seconds
3. Waypoint → Teleport to Selected Pin
4. Set Cellular Data on

Run it unlocked with a pin selected in the running app and no active session. The action returns false on ordinary errors so the final step can run. If interrupted or cancelled, turn data back on manually. The shortcut always requests data on at the end. No pairing information goes to Shortcuts. This is an experimental workaround, not verified on a physical iPhone with WireGuard.
