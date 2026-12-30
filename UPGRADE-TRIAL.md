# Waypoint One • private update trial

This unsigned test build uses the same app ID as the regular version. It can replace it. No automatic rollback is available. The stable app and its update feed remain on main. Only the integrated package contains the trial. The build artifact is unsigned and cannot install itself from scratch.

## Requirements

- For initial installation, the trial must be signed by your own developer team with valid matching profiles for app.waypoint.gpsstudio and app.waypoint.gpsstudio.tunnel. Both need packet-tunnel permission.
- A local pairing record, Wi-Fi and working integrated VPN. The prototype uses stock idevice discovery in this build. First-time pairing may behave differently. Keep your existing pairing.
- For installation only, an existing password-protected RSA developer identity in a local PKCS#12 file that matches both profiles. Never share it, send it through chat, or commit it. An identity in another app's keychain is not available to Waypoint. The prototype never requests Apple account credentials. Review this experimental code and its dependencies before entrusting them with a dedicated test key.

## Test sequence

1. In Settings, expand On-device update. With simulation idle, tap Test connection only. This opens the local tunnel, connects to both installation and file-transfer services, then disconnects. This test never stages an app. A successful connection does not prove that iOS will accept self-replacement.
2. For a later, trusted Waypoint One release, check Software update. Inspect the version and verify the displayed SHA-256 against an independently trusted digest before signing. The release feed and package share a publisher. The digest alone does not authenticate that publisher.
3. Choose the identity locally. Confirm Stop and update. The app verifies the package, signs a temporary copy using the currently installed app and extension profiles, stops simulation, and requests a paired upgrade. Failure to stop simulation cancels the handoff. The wheel covers Waypoint during the operation.
4. iOS may close the process. Reopen Waypoint and check its installed version. An interrupted installation is never retried automatically. Check the actual GPS position and VPN state after interruption.

No background renewal, profile creation, guaranteed relaunch, or automatic rollback is implemented. Upgrading to a stable build without the trial removes the experimental updater. For a failed connection, leave the trial unused. To return to stable, use a known good, correctly signed build with the same identifiers and team. Do not delete the installed app to troubleshoot an upgrade.

The test workflow uses a temporary local identity and synthetic profile bytes for packaging checks. They are never offered as installable builds. Only a physical iPhone with authorized profiles can test actual installation.
