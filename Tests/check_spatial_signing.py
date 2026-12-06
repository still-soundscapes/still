"""Check signed app/profile consistency, not live tracking or personalized-profile use."""
import argparse
import datetime as dt
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

SPATIAL = ('com.apple.developer.coremotion.head-pose',
           'com.apple.developer.spatial-audio.profile-access')
TEAM = 'com.apple.developer.team-identifier'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate_profile(profile, bundle_id, platform, *, spatial, signed=None, certificate=None):
    now = dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)
    start, end = profile.get('CreationDate'), profile.get('ExpirationDate')
    require(isinstance(start, dt.datetime) and isinstance(end, dt.datetime) and start <= now < end,
            'Provisioning profile is expired, not yet valid, or missing validity dates')
    platforms = {'macOS', 'OSX'} if platform == 'macOS' else {'iOS'}
    require(bool(platforms.intersection(profile.get('Platform', []))), 'Profile platform mismatch')
    grants = profile.get('Entitlements', {})
    team = grants.get(TEAM)
    require(team and team in profile.get('TeamIdentifier', []), 'Profile team mismatch')
    app_key = 'com.apple.application-identifier' if platform == 'macOS' else 'application-identifier'
    expected = [prefix + '.' + bundle_id for prefix in profile.get('ApplicationIdentifierPrefix', [])]
    allowed = grants.get(app_key, '')
    def matches(app_id):
        return allowed == app_id or (allowed.endswith('.*') and app_id.startswith(allowed[:-1]))
    require(any(matches(app_id) for app_id in expected), 'Profile does not authorize this bundle identifier')
    if spatial:
        require(all(grants.get(key) is True for key in SPATIAL), 'Profile lacks required spatial capabilities')
    if signed is not None:
        require(signed.get(TEAM) == team, 'Signed team does not match profile')
        require(signed.get(app_key) in expected and matches(signed[app_key]), 'Signed app identifier mismatch')
        if spatial:
            require(all(signed.get(key) is True for key in SPATIAL), 'Signed app lacks spatial capabilities')
        else:
            require(not any(key in signed for key in SPATIAL), 'Basic build must not request restricted spatial capabilities')
        require(certificate and certificate in profile.get('DeveloperCertificates', []),
                'Signing certificate is not authorized by the profile')
    return {app_key: next(app_id for app_id in expected if matches(app_id)), TEAM: team}


def decode_profile(path):
    result = subprocess.run(['security', 'cms', '-D', '-i', str(path)], check=True, capture_output=True)
    return plistlib.loads(result.stdout)


def validate_identity(profile, identity):
    result = subprocess.run(['security', 'find-identity', '-v', '-p', 'codesigning'], check=True, capture_output=True, text=True)
    identities = re.findall(r'^\s*\d+\) ([0-9A-Fa-f]{40}) "(.*)"$', result.stdout, re.MULTILINE)
    matches = [digest.upper() for digest, name in identities if identity == name or identity.upper() == digest.upper()]
    require(len(matches) == 1, 'Select one valid code-signing identity by exact name or SHA-1')
    certificates = {hashlib.sha1(cert).hexdigest().upper() for cert in profile.get('DeveloperCertificates', [])}
    require(matches[0] in certificates, 'Signing identity is not authorized by the profile')


def check_xattrs(bundle):
    result = subprocess.run(['xattr', '-r', str(bundle)], check=True, capture_output=True)
    output = result.stdout.decode('utf-8', errors='replace') if isinstance(result.stdout, bytes) else result.stdout
    forbidden = [
        line.strip()
        for line in output.splitlines()
        if 'com.apple.FinderInfo' in line or 'com.apple.ResourceFork' in line
    ]
    require(not forbidden, 'Disallowed extended attributes present on bundle: ' + ', '.join(forbidden))


def check_bundle(bundle, *, spatial):
    bundle = Path(bundle)
    mac = (bundle / 'Contents/Info.plist').is_file()
    content = bundle / 'Contents' if mac else bundle
    platform = 'macOS' if mac else 'iOS'
    info = plistlib.loads((content / 'Info.plist').read_bytes())
    if not mac:
        require(info.get('CFBundleSupportedPlatforms') == ['iPhoneOS'], 'Expected a physical iOS build, not simulator')
        require(info.get('AVGameBypassSystemSpatialAudio') is True, 'iOS app must request game spatialization bypass')
    check_xattrs(bundle)
    subprocess.run(['codesign', '--verify', '--strict', str(bundle)], check=True, capture_output=True)
    plugins_dir = content / 'PlugIns'
    if plugins_dir.is_dir():
        for appex in sorted(plugins_dir.glob('*.appex')):
            subprocess.run(['codesign', '--verify', '--strict', str(appex)], check=True, capture_output=True)
    result = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(bundle)], check=True, capture_output=True)
    signed = plistlib.loads(result.stdout) if result.stdout.strip() else {}
    if not spatial:
        require(not any(key in signed for key in SPATIAL), 'Basic build must not request restricted spatial capabilities')
    profile_path = content / ('embedded.provisionprofile' if mac else 'embedded.mobileprovision')
    if spatial or not mac or profile_path.exists():
        profile = decode_profile(profile_path)
        with tempfile.TemporaryDirectory(prefix='still-signing-') as directory:
            prefix = str(Path(directory) / 'certificate')
            subprocess.run(['codesign', '-d', f'--extract-certificates={prefix}', str(bundle)], check=True, capture_output=True)
            certificate = Path(prefix + '0').read_bytes()
        validate_profile(profile, info['CFBundleIdentifier'], platform, spatial=spatial,
                         signed=signed, certificate=certificate)
    mode = 'Spatial signing prerequisites' if spatial else 'Basic signing prerequisites (no spatial entitlements)'
    return f'PASS: {mode} checked; live head tracking and personalized-profile use not verified.'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', nargs='?', type=Path)
    parser.add_argument('--preview', '--basic', action='store_true', help='Require no restricted spatial entitlements')
    parser.add_argument('--profile', type=Path, help='Preflight a Mac profile before building')
    parser.add_argument('--identity', help='Exact Mac signing identity name or SHA-1')
    parser.add_argument('--bundle-id')
    parser.add_argument('--write-entitlements', type=Path, help='Write the validated Mac signing grants')
    args = parser.parse_args()
    try:
        if args.profile:
            require(not args.bundle and not args.preview and args.bundle_id and args.identity,
                    'Profile preflight requires --bundle-id and --identity, without a bundle or --basic')
            profile = decode_profile(args.profile)
            identifiers = validate_profile(profile, args.bundle_id, 'macOS', spatial=True)
            validate_identity(profile, args.identity)
            if args.write_entitlements:
                grants = dict(identifiers, **{key: True for key in SPATIAL})
                # Refuse to overwrite an unrelated file supplied by a caller.
                with args.write_entitlements.open('xb') as stream:
                    plistlib.dump(grants, stream)
            print('PASS: Mac profile and identity prerequisites checked; no app signed or installed.')
        else:
            require(args.bundle and not any((args.identity, args.bundle_id, args.write_entitlements)), 'Supply an app bundle')
            print(check_bundle(args.bundle, spatial=not args.preview))
    except (ValueError, OSError, subprocess.CalledProcessError, plistlib.InvalidFileException, KeyError, TypeError) as error:
        parser.exit(1, f'FAIL: {error}\n')


if __name__ == '__main__':
    main()
