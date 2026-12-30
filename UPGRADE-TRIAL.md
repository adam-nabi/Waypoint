# Waypoint • opt-in on-device update trial

The regular app keeps the existing external Loopback configuration. Waypoint One has the embedded tunnel. Install updates using the same channel, team and identifier. Both contain the optional trial starting at 1.0.17. This initial update must be signed by the existing installer. Do not delete your working app. No automatic rollback is available.

## Requirements

- Regular Waypoint uses your current Loopback profile. The signing step supports the original app ID or the same ID suffixed with the team identifier.
- Waypoint One also requires valid matching packet-tunnel profiles for the app and its VPN extension.
- A local pairing record, Wi-Fi and working local VPN. The prototype uses stock idevice discovery in this build. First-time pairing may behave differently. Keep your existing pairing.
- For installation only, an existing password-protected RSA developer identity in a local PKCS#12 file that matches the installed profiles. Never share it, send it through chat, or commit it. An identity in another app's keychain is not available to Waypoint. The prototype never requests Apple account credentials. Review this experimental code and its dependencies before entrusting them with a dedicated test key.

## Test sequence

1. In Settings, expand On-device update. With simulation idle, tap Test connection only. Enable Loopback first for regular Waypoint. Waypoint One opens its own local tunnel. The test, connects to both installation and file-transfer services, then disconnects. This test never stages an app. A successful connection does not prove that iOS will accept self-replacement.
2. For a later, trusted Waypoint release, check Software update. Inspect the version and verify the displayed SHA-256 against an independently trusted digest before signing. The release feed and package share a publisher. The digest alone does not authenticate that publisher.
3. Choose the identity locally. Confirm Stop and update. The app verifies the package, signs a temporary copy using the currently installed app and extension profiles, stops simulation, and requests a paired upgrade. Failure to stop simulation cancels the handoff. The wheel covers Waypoint during the operation.
4. iOS may close the process. Reopen Waypoint and check its installed version. An interrupted installation is never retried automatically. Check the actual GPS position and VPN state after interruption.

No background renewal, profile creation, guaranteed relaunch, or automatic rollback is implemented.  For a failed connection, leave the trial unused. To return to stable, use a known good, correctly signed build with the same identifiers and team. Do not delete the installed app to troubleshoot an upgrade.

The test workflow uses a temporary local identity and synthetic profile bytes for packaging checks. They are never offered as installable builds. Only a physical iPhone with authorized profiles can test actual installation.
