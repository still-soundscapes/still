"""Signing contracts; OS certificate/CMS operations are exercised separately on built apps."""
import datetime as dt
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
HEAD = 'com.apple.developer.coremotion.head-pose'
PROFILE = 'com.apple.developer.spatial-audio.profile-access'
TEAM = 'ABCDEFGHIJ'
BUNDLE = 'local.still.noise'


def checker():
    spec = importlib.util.spec_from_file_location('signing', ROOT / 'Tests/check_spatial_signing.py')
    module = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(module)
    except (SystemExit, IndexError, FileNotFoundError):
        raise AssertionError('Signing validator must expose importable validation without running a CLI')
    return module


def profile(platform='macOS', spatial=True):
    app_key = 'com.apple.application-identifier' if platform == 'macOS' else 'application-identifier'
    entitlements = {app_key: TEAM + '.' + BUNDLE, 'com.apple.developer.team-identifier': TEAM}
    if spatial:
        entitlements.update({HEAD: True, PROFILE: True})
    return {'CreationDate': dt.datetime.now() - dt.timedelta(days=1),
            'ExpirationDate': dt.datetime.now() + dt.timedelta(days=1),
            'Platform': [platform], 'TeamIdentifier': [TEAM], 'ApplicationIdentifierPrefix': [TEAM],
            'Entitlements': entitlements, 'DeveloperCertificates': [b'fixture leaf certificate']}


class SigningTests(unittest.TestCase):
    def test_profile_accepts_expected_platform_app_team_and_capabilities(self):
        m = checker()
        for platform in ('macOS', 'iOS'):
            p = profile(platform)
            m.validate_profile(p, BUNDLE, platform, spatial=True,
                               signed=p['Entitlements'], certificate=b'fixture leaf certificate')

    def test_profile_rejects_expiry_future_platform_app_team_grants_and_certificate(self):
        m = checker()
        mutations = [
            lambda p: p.update(ExpirationDate=dt.datetime.now() - dt.timedelta(seconds=1)),
            lambda p: p.update(CreationDate=dt.datetime.now() + dt.timedelta(days=1)),
            lambda p: p.update(Platform=['iOS']),
            lambda p: p['Entitlements'].update({'com.apple.application-identifier': TEAM + '.other.app'}),
            lambda p: p.update(TeamIdentifier=['OTHERTEAM0']),
            lambda p: p['Entitlements'].pop(HEAD),
            lambda p: p['Entitlements'].update({PROFILE: False}),
            lambda p: p.update(DeveloperCertificates=[b'another certificate']),
        ]
        signed = profile()['Entitlements']
        for mutate in mutations:
            p = profile(); mutate(p)
            with self.subTest(profile=p), self.assertRaises(ValueError):
                m.validate_profile(p, BUNDLE, 'macOS', spatial=True,
                                   signed=signed, certificate=b'fixture leaf certificate')

    def test_signed_identity_and_app_must_match_profile(self):
        m = checker(); p = profile()
        for key, value in [('com.apple.developer.team-identifier', 'OTHERTEAM0'),
                           ('com.apple.application-identifier', TEAM + '.wrong'), (HEAD, False)]:
            signed = dict(p['Entitlements']); signed[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                m.validate_profile(p, BUNDLE, 'macOS', spatial=True, signed=signed,
                                   certificate=b'fixture leaf certificate')

    def test_basic_ios_accepts_free_profile_but_not_restricted_signature(self):
        m = checker(); p = profile('iOS', spatial=False)
        m.validate_profile(p, BUNDLE, 'iOS', spatial=False, signed=p['Entitlements'],
                           certificate=b'fixture leaf certificate')
        signed = dict(p['Entitlements']); signed[HEAD] = True
        with self.assertRaises(ValueError):
            m.validate_profile(p, BUNDLE, 'iOS', spatial=False, signed=signed,
                               certificate=b'fixture leaf certificate')

    def test_basic_profile_allows_terminal_app_wildcard_not_arbitrary_glob(self):
        m = checker(); p = profile('iOS', spatial=False)
        signed = dict(p['Entitlements'])
        p['Entitlements']['application-identifier'] = TEAM + '.local.*'
        m.validate_profile(p, BUNDLE, 'iOS', spatial=False, signed=signed,
                           certificate=b'fixture leaf certificate')
        p['Entitlements']['application-identifier'] = TEAM + '.local.?till.noise'
        with self.assertRaises(ValueError):
            m.validate_profile(p, BUNDLE, 'iOS', spatial=False, signed=signed,
                               certificate=b'fixture leaf certificate')

    def test_generator_basic_and_authorized_settings_stay_paired(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            shutil.copy(ROOT / 'generate_project.py', folder)
            shutil.copy(ROOT / 'macOS-Info.plist', folder)
            (folder / 'Sources').mkdir()
            (folder / 'Sources/App.swift').write_text('import Foundation\n')
            (folder / 'Sources/SDT/LICENSES').mkdir(parents=True)
            (folder / 'Sources/SDT/SDTCommon.c').write_text('int sdt_fixture;\n')
            for options, expected in [([], ''), (['--spatial-capabilities'], 'Still.entitlements')]:
                subprocess.run([sys.executable, str(folder / 'generate_project.py'), *options], check=True, capture_output=True)
                result = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(folder / 'Still.xcodeproj/project.pbxproj')],
                                        check=True, capture_output=True)
                project = json.loads(result.stdout)
                target = next(o for o in project['objects'].values() if o['isa'] == 'PBXNativeTarget')
                files = [o for o in project['objects'].values() if o['isa'] == 'PBXFileReference']
                self.assertFalse(any('SDT' in o.get('path', '') for o in files))
                self.assertTrue(any(o.get('path') == 'PrivacyInfo.xcprivacy' for o in files))
                self.assertTrue(any(o.get('path') == 'Assets.xcassets' for o in files))
                self.assertTrue(any(project['objects'][phase]['isa'] == 'PBXResourcesBuildPhase' for phase in target['buildPhases']))
                configs = project['objects'][target['buildConfigurationList']]['buildConfigurations']
                for config in configs:
                    settings = project['objects'][config]['buildSettings']
                    self.assertEqual(settings.get('CODE_SIGN_ENTITLEMENTS', ''), expected)
                    self.assertNotIn('Sources/SDT/include', settings['HEADER_SEARCH_PATHS'])
                    self.assertNotIn('SDT_ERROR', settings.get('GCC_PREPROCESSOR_DEFINITIONS', ''))
                    self.assertEqual('STILL_SPATIAL_CAPABILITIES' in settings.get('SWIFT_ACTIVE_COMPILATION_CONDITIONS', ''), bool(options))
                debug_settings = project['objects'][configs[0]]['buildSettings']
                release_settings = project['objects'][configs[1]]['buildSettings']
                self.assertIn('DEBUG', debug_settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'])
                self.assertNotIn('DEBUG', release_settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'])

    def test_generator_bundle_team_and_build_flags(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            shutil.copy(ROOT / 'generate_project.py', folder)
            shutil.copy(ROOT / 'macOS-Info.plist', folder)
            (folder / 'Sources/StillWidgets').mkdir(parents=True)
            (folder / 'Sources/App.swift').write_text('import Foundation\n')
            (folder / 'Sources/StillWidgets/W.swift').write_text('import Foundation\n')
            (folder / 'AppShortcuts.xcstrings').write_text('{}')
            subprocess.run([
                sys.executable, str(folder / 'generate_project.py'),
                '--spatial-capabilities', '--bundle-id', 'com.example.still',
                '--team-id', 'TEAM123456', '--build-number', '42',
            ], check=True, capture_output=True)
            result = subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(folder / 'Still.xcodeproj/project.pbxproj')],
                                    check=True, capture_output=True)
            project = json.loads(result.stdout)
            files = [o for o in project['objects'].values() if o['isa'] == 'PBXFileReference']
            self.assertTrue(any(o.get('path') == 'AppShortcuts.xcstrings' for o in files))
            for obj in project['objects'].values():
                if obj['isa'] == 'XCBuildConfiguration' and 'PRODUCT_NAME' in obj['buildSettings']:
                    self.assertEqual(obj['buildSettings']['DEVELOPMENT_TEAM'], 'TEAM123456')
                    self.assertEqual(obj['buildSettings']['CURRENT_PROJECT_VERSION'], '42')
                elif obj['isa'] == 'XCBuildConfiguration' and 'STILL_APP_BUNDLE_IDENTIFIER' in obj['buildSettings']:
                    self.assertEqual(obj['buildSettings']['STILL_APP_BUNDLE_IDENTIFIER'], 'com.example.still')

    def test_identity_requires_exact_valid_certificate_from_profile(self):
        m = checker(); p = profile()
        digest = m.hashlib.sha1(p['DeveloperCertificates'][0]).hexdigest().upper()
        output = f'  1) {digest} "Apple Development: Example (ABCDEFGHIJ)"\n     1 valid identities found\n'
        with patch.object(m.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, output, '')):
            m.validate_identity(p, digest)
            m.validate_identity(p, 'Apple Development: Example (ABCDEFGHIJ)')
            with self.assertRaises(ValueError):
                m.validate_identity(p, 'Apple Development')
            p['DeveloperCertificates'] = [b'wrong certificate']
            with self.assertRaises(ValueError):
                m.validate_identity(p, digest)

    def test_device_script_checks_signing_before_install_and_fails_closed(self):
        for spatial in (False, True):
            for failure in (0, 1):
                with self.subTest(spatial=spatial, failure=failure), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    shutil.copy(ROOT / 'run-device.sh', root)
                    bin_dir = root / 'bin'; bin_dir.mkdir()
                    for name in ('python3', 'xcodebuild', 'xcrun'):
                        stub = bin_dir / name
                        stub.write_text('#!/bin/sh\nprintf "%s\\n" "$0 $*" >> "$CALLS"\n'
                                        'case "$*" in *check_spatial_signing*) exit "$CHECK_FAILURE";; esac\n')
                        stub.chmod(0o700)
                    env = dict(os.environ, PATH=str(bin_dir) + ':' + os.environ['PATH'],
                               CALLS=str(root / 'calls'), CHECK_FAILURE=str(failure))
                    args = ['bash', str(root / 'run-device.sh'), 'fixture-device', TEAM, BUNDLE]
                    if spatial: args.append('--spatial-capabilities')
                    result = subprocess.run(args, env=env, capture_output=True)
                    calls = (root / 'calls').read_text().splitlines()
                    check_index = next(i for i, call in enumerate(calls) if 'check_spatial_signing.py' in call)
                    self.assertEqual('--basic' in calls[check_index], not spatial)
                    self.assertEqual(result.returncode, failure, result.stderr.decode())
                    installs = [i for i, call in enumerate(calls) if 'device install' in call]
                    self.assertEqual(bool(installs), not failure)
                    if installs: self.assertGreater(installs[0], check_index)

    def test_incomplete_mac_signing_request_preserves_existing_bundle(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            shutil.copy(ROOT / 'build.sh', root)
            binary = root / 'build/Still.app/Contents/MacOS/Still'
            binary.parent.mkdir(parents=True); binary.write_bytes(b'previous working app')
            env = {k: v for k, v in os.environ.items() if not k.startswith('STILL_')}
            env['HOME'] = str(root / 'home')
            env['STILL_PROVISIONING_PROFILE'] = str(root / 'missing.profile')
            result = subprocess.run(['bash', str(root / 'build.sh')], env=env, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b'STILL_SIGNING_IDENTITY', result.stderr)
            self.assertEqual(binary.read_bytes(), b'previous working app')

    def test_launcher_rebuilds_mismatched_signing_without_source_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            shutil.copy(ROOT / 'main.py', root)
            binary = root / 'Library/Developer/Projects/Still/Build/Products/Release/Still.app/Contents/MacOS/Still'
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b'fixture executable; never launched')
            with patch.dict('os.environ', {'HOME': str(root)}, clear=True), patch('os.execv'), \
                 patch('subprocess.run', side_effect=[subprocess.CompletedProcess([], 1), subprocess.CompletedProcess([], 0)]) as run:
                runpy.run_path(str(root / 'main.py'))
            commands = [call.args[0] for call in run.call_args_list]
            self.assertEqual(len(commands), 2, 'Cached binary signing must be checked, then rebuilt on mismatch')
            self.assertIn('--basic', commands[0])
            self.assertEqual(commands[1], ['bash', str(root / 'build.sh')])

    def test_checker_handles_both_bundle_layouts_and_does_not_claim_profile_use(self):
        m = checker()
        for platform in ('macOS', 'iOS'):
            with tempfile.TemporaryDirectory() as directory:
                bundle = Path(directory) / 'Still.app'
                content = bundle / 'Contents' if platform == 'macOS' else bundle
                content.mkdir(parents=True)
                info = {'CFBundleIdentifier': BUNDLE}
                if platform == 'iOS':
                    info['CFBundleSupportedPlatforms'] = ['iPhoneOS']
                    info['AVGameBypassSystemSpatialAudio'] = True
                (content / 'Info.plist').write_bytes(plistlib.dumps(info))
                p = profile(platform)
                (content / ('embedded.provisionprofile' if platform == 'macOS' else 'embedded.mobileprovision')).write_bytes(b'CMS fixture')

                def command(args, **kwargs):
                    if args[0] == 'security':
                        return subprocess.CompletedProcess(args, 0, plistlib.dumps(p), b'')
                    for arg in args:
                        if arg.startswith('--extract-certificates='):
                            prefix = arg.split('=', 1)[1]
                            Path(prefix + '0').write_bytes(b'fixture leaf certificate')
                    output = plistlib.dumps(p['Entitlements']) if '--entitlements' in args else b''
                    return subprocess.CompletedProcess(args, 0, output, b'')

                with patch.object(m.subprocess, 'run', side_effect=command):
                    result = m.check_bundle(bundle, spatial=True)
                self.assertIn('prerequisites', result)
                self.assertIn('not verified', result)

    def test_checker_rejects_stray_finderinfo_and_resourcefork_xattrs(self):
        m = checker()
        for attr in ('com.apple.FinderInfo', 'com.apple.ResourceFork'):
            with self.subTest(attr=attr), tempfile.TemporaryDirectory() as directory:
                bundle = Path(directory) / 'Still.app'
                content = bundle / 'Contents'
                content.mkdir(parents=True)
                (content / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': BUNDLE}))

                def command(args, **kwargs):
                    if args[0] == 'xattr':
                        return subprocess.CompletedProcess(args, 0, f'{bundle}: {attr}\n'.encode(), b'')
                    return subprocess.CompletedProcess(args, 0, b'', b'')

                with patch.object(m.subprocess, 'run', side_effect=command), self.assertRaises(ValueError):
                    m.check_bundle(bundle, spatial=False)

    def test_checker_verifies_embedded_appex_signatures_when_present(self):
        m = checker()
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory) / 'Still.app'
            appex = bundle / 'PlugIns/StillWidgets.appex'
            appex.mkdir(parents=True)
            info = {
                'CFBundleIdentifier': BUNDLE,
                'CFBundleSupportedPlatforms': ['iPhoneOS'],
                'AVGameBypassSystemSpatialAudio': True,
            }
            (bundle / 'Info.plist').write_bytes(plistlib.dumps(info))
            p = profile('iOS', spatial=False)
            (bundle / 'embedded.mobileprovision').write_bytes(b'CMS fixture')
            seen = []

            def command(args, **kwargs):
                seen.append(args)
                if args[0] == 'security':
                    return subprocess.CompletedProcess(args, 0, plistlib.dumps(p), b'')
                for arg in args:
                    if arg.startswith('--extract-certificates='):
                        Path(arg.split('=', 1)[1] + '0').write_bytes(b'fixture leaf certificate')
                output = plistlib.dumps(p['Entitlements']) if '--entitlements' in args else b''
                return subprocess.CompletedProcess(args, 0, output, b'')

            with patch.object(m.subprocess, 'run', side_effect=command):
                m.check_bundle(bundle, spatial=False)
            self.assertIn(['codesign', '--verify', '--strict', str(appex)], seen)

            def fail_appex(args, **kwargs):
                if args == ['codesign', '--verify', '--strict', str(appex)]:
                    raise subprocess.CalledProcessError(1, args)
                return command(args, **kwargs)

            with patch.object(m.subprocess, 'run', side_effect=fail_appex), \
                 self.assertRaises(subprocess.CalledProcessError):
                m.check_bundle(bundle, spatial=False)

    def test_simulator_script_refreshes_stale_project_preserving_release_flags(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            for name in ('generate_project.py', 'run-simulator.sh', 'macOS-Info.plist', 'iOS-Info.plist', 'Localizable.xcstrings'):
                shutil.copy(ROOT / name, folder / name)
            (folder / 'Sources').mkdir()
            (folder / 'Sources/App.swift').write_text('import Foundation\n')
            (folder / 'Sources/Removed.swift').write_text('let obsolete = 1\n')
            subprocess.run(
                [sys.executable, str(folder / 'generate_project.py'),
                 '--spatial-capabilities', '--bundle-id', 'com.example.still', '--team-id', TEAM, '--build-number', '42'],
                check=True, capture_output=True
            )
            pbx = folder / 'Still.xcodeproj/project.pbxproj'
            plist_old = (folder / 'macOS-Info.plist').stat().st_mtime - 120
            os.utime(folder / 'macOS-Info.plist', (plist_old, plist_old))
            pbx_old = pbx.stat().st_mtime - 60
            os.utime(pbx, (pbx_old, pbx_old))
            # Delete a source file and add AppShortcuts.xcstrings so refresh must update membership cleanly.
            (folder / 'Sources/Removed.swift').unlink()
            shutil.copy(ROOT / 'AppShortcuts.xcstrings', folder / 'AppShortcuts.xcstrings')
            bin_dir = folder / 'bin'; bin_dir.mkdir()
            stub = bin_dir / 'xcodebuild'
            stub.write_text('#!/bin/sh\nexit 0\n')
            stub.chmod(0o700)
            env = dict(os.environ, PATH=str(bin_dir) + ':' + os.environ['PATH'])
            res = subprocess.run(['bash', str(folder / 'run-simulator.sh'), '--build-only'],
                                 cwd=folder, env=env, capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr + res.stdout)
            text = pbx.read_text()
            self.assertIn('AppShortcuts.xcstrings', text)
            self.assertNotIn('Removed.swift', text)
            self.assertIn('STILL_SPATIAL_CAPABILITIES', text)
            self.assertIn('com.example.still', text)
            self.assertIn(TEAM, text)
            self.assertIn('CURRENT_PROJECT_VERSION = "42";', text)
            # Removing AppShortcuts.xcstrings must drop it on the next run too.
            (folder / 'AppShortcuts.xcstrings').unlink()
            res2 = subprocess.run(['bash', str(folder / 'run-simulator.sh'), '--build-only'],
                                  cwd=folder, env=env, capture_output=True, text=True)
            self.assertEqual(res2.returncode, 0, res2.stderr + res2.stdout)
            self.assertNotIn('AppShortcuts.xcstrings', pbx.read_text())


if __name__ == '__main__':
    unittest.main()
