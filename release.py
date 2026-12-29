"""Build a siboot-compatible update feed from the packaged app."""
import datetime, hashlib, json, os, pathlib, plistlib, re, zipfile

path = pathlib.Path('Waypoint.ipa')
with zipfile.ZipFile(path) as archive:
    assert archive.testzip() is None
    info = plistlib.loads(archive.read('Payload/Locus.app/Info.plist'))
    assert info['CFBundleIdentifier'] == 'app.waypoint.gpsstudio'
    assert archive.getinfo('Payload/Locus.app/Locus').file_size > 0
version = info['CFBundleShortVersionString']
assert re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version)
repo = 'https://github.com/adam-nabi/Waypoint'
digest = hashlib.sha256(path.read_bytes()).hexdigest()
entry = dict(version=version, buildVersion=info['CFBundleVersion'],
             date=datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
             downloadURL=f'{repo}/releases/download/v{version}/Waypoint.ipa',
             size=path.stat().st_size, sha256=digest, minOSVersion=info['MinimumOSVersion'],
             localizedDescription='Update in place with the same signing account and bundle ID.')
icon = repo.replace('github.com','raw.githubusercontent.com') + '/main/Locus/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png'
privacy = {k:v for k,v in info.items() if k.startswith('NS') and k.endswith('UsageDescription')}
app = dict(name='Waypoint', appPermissions=dict(privacy=privacy, entitlements=[]), bundleIdentifier=info['CFBundleIdentifier'], developerName='Waypoint contributors',
           iconURL=icon, localizedDescription='iPhone location testing and route playback.', versions=[entry])
feed = dict(name='Waypoint', identifier='app.waypoint.updates', apps=[app], iconURL=icon, website=repo)
pathlib.Path('source.json').write_text(json.dumps(feed, indent=2))
pathlib.Path('Waypoint.ipa.sha256').write_text(f'{digest}  Waypoint.ipa\n')
print('v'+version)
