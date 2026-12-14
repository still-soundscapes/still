"""Exercise real build/launch scripts in an isolated HOME; never sign or play real audio."""
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]

# Replace only native tools. Shell filesystem operations and launcher decisions stay real.
TOOL = r'''
import json, os, pathlib, sys
name = pathlib.Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ['CALLS'], 'a') as stream:
    stream.write(json.dumps(dict(name=name, args=args,
        clang=os.environ.get('CLANG_MODULE_CACHE_PATH'),
        swift=os.environ.get('SWIFT_MODULECACHE_PATH'))) + '\n')
if name == 'swift':
    scratch = pathlib.Path(args[args.index('--scratch-path') + 1]) if '--scratch-path' in args else pathlib.Path('.build')
    release = scratch / 'arm64-apple-macosx/release'
    release.mkdir(parents=True, exist_ok=True)
    if not (scratch / 'release').exists():
        (scratch / 'release').symlink_to('arm64-apple-macosx/release')
    (release / 'Still').write_bytes(b'new fixture executable')
    (release / 'NoiseDSP.build').mkdir(exist_ok=True)
    (release / 'NoiseDSP.build/NoiseDSP.cpp.o').write_bytes(b'fixture object')
    (release / 'SDT.build').mkdir(exist_ok=True)
    (release / 'SDT.build/SDTCommon.c.o').write_bytes(b'fixture SDT object')
elif name == 'clang++':
    output = pathlib.Path(args[args.index('-o') + 1])
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(b'fixture compiled NoiseDSP object')
elif name == 'swiftc':
    objects = [pathlib.Path(p) for p in args if p.endswith('.o')]
    if not objects or not all(p.is_file() for p in objects):
        sys.exit('Missing compiled DSP object')
    output = pathlib.Path(args[args.index('-o') + 1])
    output.write_text('#!/bin/sh\nexit 0\n')
    output.chmod(0o700)
elif name == 'python3' and '--write-entitlements' in args:
    pathlib.Path(args[args.index('--write-entitlements') + 1]).write_text('<plist/>')
if name == 'codesign':
    sys.exit(int(os.environ.get('SIGN_FAILURE', '0')))
if name == 'python3':
    sys.exit(int(os.environ.get('CHECK_FAILURE', '0')))
'''


class BuildPathTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='still build paths ')
        self.addCleanup(self.temporary.cleanup)
        base = Path(self.temporary.name).resolve()
        self.root = base / 'Source Space'
        self.home = base / 'Home Space'
        self.root.mkdir(); self.home.mkdir()
        for name in ('build.sh', 'main.py', 'test-spatial.sh', 'test-spatial-media.sh', 'macOS-Info.plist', 'PrivacyInfo.xcprivacy'):
            shutil.copy(ROOT / name, self.root / name)
        (self.root / 'Resources').mkdir()
        shutil.copy(ROOT / 'Resources/AppIcon.icns', self.root / 'Resources/AppIcon.icns')
        self.external = self.home / 'Library/Developer/Projects/Still'
        self.bundle = self.external / 'Build/Products/Release/Still.app'
        self.staging = Path(str(self.bundle) + '.staging')
        self.binary = self.bundle / 'Contents/MacOS/Still'
        self.old_binary = self.root / 'build/Still.app/Contents/MacOS/Still'
        self.old_binary.parent.mkdir(parents=True)
        self.old_binary.write_bytes(b'old app stays untouched')
        (self.root / 'build/Still').symlink_to('Still.app/Contents/MacOS/Still')
        self.calls = base / 'calls.jsonl'
        bin_dir = base / 'bin'; bin_dir.mkdir()
        for name in ('swift', 'swiftc', 'clang++', 'codesign', 'xattr', 'python3'):
            stub = bin_dir / name
            stub.write_text(f'#!{sys.executable}\n' + TOOL)
            stub.chmod(0o700)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith('STILL_')}
        self.env.update(HOME=str(self.home), PATH=str(bin_dir) + ':' + os.environ['PATH'], CALLS=str(self.calls))

    def run_script(self, name='build.sh', **env):
        return subprocess.run(['bash', str(self.root / name)], env=dict(self.env, **env),
                              capture_output=True, text=True)

    def read_calls(self):
        return [json.loads(line) for line in self.calls.read_text().splitlines()]

    def cached_binary(self):
        self.binary.parent.mkdir(parents=True, exist_ok=True)
        self.binary.write_bytes(b'cached fixture executable')

    def launch(self, args=()):
        with patch.dict(os.environ, self.env, clear=True), patch.object(sys, 'argv', ['main.py', *args]):
            runpy.run_path(str(self.root / 'main.py'))

    def test_build_uses_external_products_intermediates_and_caches(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(self.binary.is_file(), 'Mac bundle must be outside the source workspace')
        self.assertEqual(self.binary.read_bytes(), b'new fixture executable')
        self.assertTrue((self.bundle / 'Contents/Resources/PrivacyInfo.xcprivacy').is_file())
        self.assertTrue((self.bundle / 'Contents/Resources/AppIcon.icns').is_file())
        self.assertFalse((self.bundle / 'Contents/Resources/ThirdPartyLicenses').exists())
        self.assertEqual(self.old_binary.read_bytes(), b'old app stays untouched')
        self.assertEqual(os.readlink(self.root / 'build/Still'), 'Still.app/Contents/MacOS/Still')
        for name in ('.build', '.cache', '.test-build'):
            self.assertFalse((self.root / name).exists(), f'build.sh unexpectedly created {name}')
        calls = self.read_calls()
        swift = next(c for c in calls if c['name'] == 'swift')
        self.assertEqual(swift['args'][swift['args'].index('--scratch-path') + 1], str(self.external / 'Build/Intermediates.noindex'))
        self.assertEqual(swift['args'][swift['args'].index('--cache-path') + 1], str(self.external / 'Cache/swiftpm'))
        self.assertEqual(swift['clang'], str(self.external / 'Cache/clang'))
        self.assertEqual(swift['swift'], swift['clang'])
        self.assertEqual([c['name'] for c in calls], ['swift', 'xattr', 'codesign', 'python3'])
        self.assertEqual(calls[1]['args'], ['-cr', str(self.staging)])
        self.assertEqual(calls[2]['args'][-1], str(self.staging))
        self.assertEqual(calls[-1]['args'], ['Tests/check_spatial_signing.py', str(self.staging), '--basic'])
        self.assertFalse(self.staging.exists(), 'Staging bundle must be swapped or cleaned up')
        self.assertIn(str(self.bundle), result.stdout)

    def test_authorized_build_preflights_and_checks_external_bundle(self):
        profile = self.home / 'fixture profile'; profile.write_bytes(b'fixture profile')
        result = self.run_script(STILL_SIGNING_IDENTITY='Fixture Identity', STILL_PROVISIONING_PROFILE=str(profile))
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.read_calls()
        self.assertEqual(calls[0]['name'], 'python3')
        self.assertIn('--profile', calls[0]['args'])
        self.assertEqual(calls[-1]['args'], ['Tests/check_spatial_signing.py', str(self.staging)])
        self.assertFalse(self.staging.exists(), 'Staging bundle must be swapped or cleaned up')
        self.assertEqual((self.bundle / 'Contents/embedded.provisionprofile').read_bytes(), b'fixture profile')
        self.assertEqual(self.old_binary.read_bytes(), b'old app stays untouched')

    def test_signing_or_verification_failure_never_reports_success(self):
        self.cached_binary()
        for setting in ('SIGN_FAILURE', 'CHECK_FAILURE'):
            with self.subTest(setting=setting):
                result = self.run_script(**{setting: '7'})
                self.assertEqual(result.returncode, 7, result.stderr)
                self.assertNotIn('Built:', result.stdout)
                self.assertEqual(self.binary.read_bytes(), b'cached fixture executable',
                                 'Prior verified Still.app must be preserved on signing or check failure')
                self.assertFalse(self.staging.exists(), 'Failed staging bundle must be cleaned up')
                self.assertEqual(self.old_binary.read_bytes(), b'old app stays untouched')

    def test_spatial_scripts_link_external_dsp_object(self):
        for script in ('test-spatial.sh', 'test-spatial-media.sh'):
            with self.subTest(script=script):
                result = self.run_script(script)
                self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.read_calls()
        dsp_compiles = [c for c in calls if c['name'] == 'clang++']
        self.assertEqual(len(dsp_compiles), 2)
        for dsp_compile in dsp_compiles:
            self.assertIn('Sources/NoiseDSP/NoiseDSP.cpp', dsp_compile['args'])
            self.assertIn('.test-build/NoiseDSP.o', dsp_compile['args'])
        compiles = [c for c in calls if c['name'] == 'swiftc']
        self.assertEqual(len(compiles), 8)
        for compile in compiles:
            self.assertIn('.test-build/NoiseDSP.o', compile['args'])
            self.assertFalse(any('SDT.build' in arg for arg in compile['args']))
            self.assertEqual(compile['args'][compile['args'].index('-module-cache-path') + 1], str(self.external / 'Cache/clang'))
            self.assertIn('AUDIO_TESTING', compile['args'])
            self.assertIn('Sources/Still/SceneConfiguration.swift', compile['args'])

    def test_cached_launcher_checks_and_executes_external_bundle(self):
        self.cached_binary()
        with patch('subprocess.run', return_value=subprocess.CompletedProcess([], 0)) as run, patch('os.execv') as execute:
            self.launch()
        self.assertEqual(run.call_count, 1)
        self.assertEqual(run.call_args.args[0], [sys.executable, str(self.root / 'Tests/check_spatial_signing.py'), str(self.bundle), '--basic'])
        execute.assert_called_once_with(str(self.binary), [str(self.binary)])

    def test_launcher_builds_when_only_legacy_bundle_exists(self):
        with patch('subprocess.run', return_value=subprocess.CompletedProcess([], 0)) as run, patch('os.execv') as execute:
            self.launch()
        run.assert_called_once_with(['bash', str(self.root / 'build.sh')], cwd=self.root, check=True)
        execute.assert_called_once_with(str(self.binary), [str(self.binary)])
        self.assertEqual(self.old_binary.read_bytes(), b'old app stays untouched')

    def test_launcher_never_executes_after_build_failure(self):
        with patch('subprocess.run', side_effect=subprocess.CalledProcessError(7, ['bash'])) as run, patch('os.execv') as execute:
            with self.assertRaises(subprocess.CalledProcessError):
                self.launch()
        self.assertEqual(run.call_args.args[0], ['bash', str(self.root / 'build.sh')])
        execute.assert_not_called()

    def test_launcher_screenshot_log_is_beside_external_bundle(self):
        self.cached_binary()
        output = str(Path('shots/fixture.png').resolve())
        with patch('subprocess.run', side_effect=[subprocess.CompletedProcess([], 0), subprocess.CompletedProcess([], 0, '', '')]) as run, patch('os.execv') as execute:
            with self.assertRaises(SystemExit) as stopped:
                self.launch(['--screenshot', 'shots/fixture.png'])
        self.assertEqual(stopped.exception.code, 0)
        self.assertEqual(run.call_args.args[0], [str(self.binary), '--screenshot', output])
        self.assertIn('exit=0', (self.bundle.parent / 'launch.log').read_text())
        self.assertFalse((self.root / 'build/launch.log').exists())
        execute.assert_not_called()


if __name__ == '__main__':
    unittest.main()
