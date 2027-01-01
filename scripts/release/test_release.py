"""Offline release regression tests; no keychain, windows or network."""
from copy import deepcopy
from datetime import datetime, timedelta
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import unittest
import zipfile
from unittest.mock import patch

from credentials import required_secrets
import desktop
from adventure_arena import ORIGINAL_BOOKS, prepare_workspace
from release import apps, build, build_number, bundle_macos, bundle_resources, compile_command, main, publish, release_version, store_package
from bundle import copy_tree, main as bundle_app
from sign import distribution_identity, profile_entitlements, sign_bundle, sign_store
from toolchain import select_xcode


def profile(platform='iphone'):
    return {
        'ExpirationDate': datetime.now() + timedelta(days=1),
        'Platform': ['OSX' if platform == 'macos' else 'iOS'],
        'ApplicationIdentifierPrefix': ['PREFIX'], 'TeamIdentifier': ['TEAM'],
        'DeveloperCertificates': [b'certificate'],
        'Entitlements': {
            'com.apple.application-identifier' if platform == 'macos' else 'application-identifier': 'PREFIX.org.luaobjc.test',
            'com.apple.developer.team-identifier': 'TEAM',
            'keychain-access-groups': ['PREFIX.*'], 'get-task-allow': False,
        },
    }


class SigningTests(unittest.TestCase):
    def test_distribution_entitlements_keep_prefix_separate_from_team(self):
        source = profile()
        original = deepcopy(source)
        result = profile_entitlements(source, 'org.luaobjc.test', 'iphone')
        self.assertEqual(result['application-identifier'], 'PREFIX.org.luaobjc.test')
        self.assertEqual(result['com.apple.developer.team-identifier'], 'TEAM')
        self.assertEqual(result['keychain-access-groups'], ['PREFIX.org.luaobjc.test'])
        self.assertIs(result['get-task-allow'], False)
        self.assertEqual(source, original)

    def test_development_adhoc_enterprise_expired_and_wrong_profiles_rejected(self):
        for mutation in (
            lambda p: p['Entitlements'].update({'get-task-allow': True}),
            lambda p: p.update(ProvisionedDevices=['device']),
            lambda p: p.update(ProvisionsAllDevices=True),
            lambda p: p.update(ExpirationDate=datetime.now() - timedelta(days=1)),
            lambda p: p.update(Platform=['OSX']),
            lambda p: p['Entitlements'].update({'application-identifier': 'PREFIX.*'}),
            lambda p: p['Entitlements'].update({'application-identifier': 'PREFIX.org.luaobjc.other'}),
            lambda p: p.update(TeamIdentifier=['OTHER']),
            lambda p: p['Entitlements'].update({'keychain-access-groups': ['OTHER.*']}),
        ):
            source = profile()
            mutation(source)
            with self.assertRaises(ValueError):
                profile_entitlements(source, 'org.luaobjc.test', 'iphone')

    def test_macos_keeps_sandbox_and_bookmark_permissions(self):
        permissions = {'com.apple.security.app-sandbox': True, 'com.apple.security.files.bookmarks.app-scope': True}
        result = profile_entitlements(profile('macos'), 'org.luaobjc.test', 'macos', requested=permissions)
        self.assertTrue(result['com.apple.security.app-sandbox'])
        self.assertTrue(result['com.apple.security.files.bookmarks.app-scope'])
        self.assertEqual(result['com.apple.application-identifier'], 'PREFIX.org.luaobjc.test')
        self.assertNotIn('application-identifier', result)
        with self.assertRaises(ValueError):
            profile_entitlements(profile('macos'), 'org.luaobjc.test', 'macos')
        with self.assertRaises(ValueError):
            profile_entitlements(profile(), 'org.luaobjc.test', 'iphone', requested={'aps-environment': 'production'})

    def test_only_profile_distribution_certificate_is_accepted(self):
        digest = hashlib.sha1(b'certificate').hexdigest().upper()
        for platform in ('iphone', 'macos'):
            self.assertEqual(distribution_identity(profile(platform), f'1) {digest} "Apple Distribution: Test (TEAM)"', platform), digest)
            for identities in ('', f'1) {digest} "Apple Development: Test (TEAM)"',
                               f'1) {digest} "Developer ID Application: Test (TEAM)"',
                               '1) ' + 'A' * 40 + ' "Apple Distribution: Test (TEAM)"',
                               f'1) {digest} "Apple Distribution: Test (TEAM)" (CSSMERR_TP_CERT_EXPIRED)'):
                with self.assertRaises(ValueError):
                    distribution_identity(profile(platform), identities, platform)

    def test_embedded_store_profile_is_world_readable_even_if_source_is_private(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bundle = root / 'Test.app'
            contents = bundle / 'Contents'
            contents.mkdir(parents=True)
            (contents / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'org.luaobjc.test'}))
            source = root / 'private.provisionprofile'
            source.write_bytes(b'profile')
            source.chmod(0o600)
            digest = hashlib.sha1(b'certificate').hexdigest().upper()
            identities = f'1) {digest} "Apple Distribution: Test (TEAM)"'
            with patch('sign.subprocess.check_output', side_effect=[plistlib.dumps(profile('macos')), identities]), \
                 patch('sign.sign_bundle'):
                sign_store(bundle, 'macos', source, {'com.apple.security.app-sandbox': True})
            self.assertEqual((contents / 'embedded.provisionprofile').stat().st_mode & 0o777, 0o644)
            self.assertEqual(source.stat().st_mode & 0o777, 0o600)

    def test_nested_code_signed_before_bundle(self):
        with tempfile.TemporaryDirectory() as directory, patch('sign.subprocess.run') as run:
            bundle = Path(directory) / 'Test.app'
            libraries = bundle / 'Contents/Frameworks'
            libraries.mkdir(parents=True)
            (libraries / 'AppKit.dylib').touch()
            sign_bundle(bundle, 'identity', Path('entitlements.plist'), hardened=True)
            calls = [call.args[0] for call in run.call_args_list]
            self.assertEqual(calls[0][-1], str(libraries / 'AppKit.dylib'))
            self.assertNotIn('--entitlements', calls[0])
            self.assertIn('--entitlements', calls[1])
            self.assertNotIn('--deep', calls[1])
            self.assertEqual(calls[2], ['codesign', '--verify', '--deep', '--strict', str(bundle)])


class ReleaseTests(unittest.TestCase):
    def test_desktop_launcher_uses_the_checkout_and_finder_configuration(self):
        record = next(record for record in apps() if record['app'] == 'youtube')
        info = plistlib.loads(Path(record['plist']).read_bytes())
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory) / 'fixture'
            with patch.dict(os.environ, {'YOUTUBE_API_KEY': 'fixture-key'}), \
                    patch('desktop.shutil.copy2') as copy, patch('desktop.compile_assets', return_value={}), \
                    patch('desktop.run') as run:
                desktop.assemble(record, bundle, info)
            actual = plistlib.loads((bundle / 'Contents/Info.plist').read_bytes())
            self.assertEqual(actual['CFBundleIdentifier'], info['CFBundleIdentifier'])
            self.assertEqual(actual['LuaObjCEntry'], info['LuaObjCEntry'])
            self.assertEqual(actual['LuaObjCWorkspace'], str(desktop.ROOT))
            self.assertEqual(actual['LuaObjCEnvironment'], {'YOUTUBE_API_KEY': 'youtube-api-key'})
            self.assertNotIn('fixture-key', str(actual))
            resources = bundle / 'Contents/Resources'
            self.assertEqual(list(resources.iterdir()), [resources / 'youtube-api-key'])
            self.assertEqual((resources / 'youtube-api-key').read_text(), 'fixture-key')
            copy.assert_called_once_with(desktop.ROOT / 'build/desktop/Launcher', bundle / 'Contents/MacOS/VideoBrowser')
            self.assertEqual(run.call_args.args[1], '--verify')
            self.assertNotIn('LuaObjCWorkspace', info)

    def test_desktop_launcher_protects_other_apps_and_failed_installs(self):
        record = next(record for record in apps() if record['app'] == 'youtube')
        info = plistlib.loads(Path(record['plist']).read_bytes())
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / 'Video Browser.app'
            plist = target / 'Contents/Info.plist'
            plist.parent.mkdir(parents=True)
            plist.write_bytes(plistlib.dumps({'CFBundleIdentifier': 'unrelated'}))
            with self.assertRaisesRegex(ValueError, 'Another app'):
                desktop.install(record, Path(directory))
            plist.write_bytes(plistlib.dumps(info))
            with patch('desktop.run'), patch('desktop.subprocess.check_output', return_value=b'Signature=adhoc'), \
                    patch('desktop.subprocess.run') as process, patch('desktop.assemble', side_effect=ValueError('failed')):
                process.return_value.returncode = 0
                with self.assertRaisesRegex(ValueError, 'Quit'):
                    desktop.install(record, Path(directory))
                process.return_value.returncode = 1
                with self.assertRaisesRegex(ValueError, 'failed'):
                    desktop.install(record, Path(directory))
            self.assertEqual(plistlib.loads(plist.read_bytes()), info)
            self.assertEqual(list(Path(directory).iterdir()), [target])

    def test_video_browser_mac_store_sandbox(self):
        record = next(record for record in apps() if record['app'] == 'youtube')
        self.assertIn('appStore', record['channels'])
        self.assertEqual(record['platform'], 'macos')
        self.assertEqual(plistlib.loads(Path(record['entitlements']).read_bytes()), {
            'com.apple.security.app-sandbox': True,
            'com.apple.developer.applesignin': ['Default'],
            'com.apple.security.network.client': True,
        })

    def test_video_browser_build_embeds_public_key(self):
        record = next(record for record in apps() if record['app'] == 'youtube')
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            with patch.dict(os.environ, {'YOUTUBE_API_KEY': ''}), self.assertRaisesRegex(ValueError, 'YOUTUBE_API_KEY'):
                build(record, '1.0.0', '1', output)
            def assemble(_, bundle):
                (bundle / 'Contents/Resources').mkdir(parents=True)
                (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps({}))
            with patch.dict(os.environ, {'YOUTUBE_API_KEY': 'fixture-api-key'}), \
                    patch('release.run'), patch('release.bundle_macos', side_effect=assemble), \
                    patch('release.sdk_metadata', return_value={}), patch('release.compile_assets', return_value={}):
                bundle = build(record, '1.0.0', '1', output)
            resources = bundle / 'Contents/Resources'
            self.assertEqual(sorted(path.name for path in resources.iterdir()), ['youtube-api-key'])
            self.assertEqual((resources / 'youtube-api-key').read_text(), 'fixture-api-key')

    def test_apps_without_resources_need_no_environment(self):
        self.assertEqual(bundle_resources({'app': 'studio', 'product': 'LuaStudio'}), {})

    def test_diskmap_launcher_loads_coreservices_at_startup(self):
        record = next(record for record in apps() if record['app'] == 'diskmap')
        command = compile_command(record, Path('build/local/diskmap/unsigned/Diskmap.app'))
        plan = subprocess.check_output([*command, '-Bn'], text=True)
        self.assertIn('-Wl,-needed_framework,CoreServices', plan)
        self.assertIn('StorageScan.dylib', plan)

    def test_diskmap_local_build_uses_its_own_output_root(self):
        argv = ['release.py', 'build', '--local', '--app', 'diskmap', '--version', '1.2.3']
        with patch('sys.argv', argv), patch('release.build') as build:
            main()
        record = next(record for record in apps() if record['app'] == 'diskmap')
        build.assert_called_once_with(record, '1.2.3', '1', Path('build/local'))

    def test_store_package_skips_github_distribution(self):
        with tempfile.TemporaryDirectory() as directory:
            profile_path = Path(directory) / 'store.provisionprofile'
            profile_path.touch()
            argv = ['release.py', 'store-package', '--app', 'diskmap', '--version', '1.0',
                    '--build-number', '7', '--profile', str(profile_path)]
            bundle = Path('build/store/diskmap/unsigned/Diskmap.app')
            with patch('sys.argv', argv), patch('release.build', return_value=bundle) as build, \
                    patch('release.store_package') as package, patch('release.dmg') as dmg, patch('builtins.print'):
                main()
            record = next(record for record in apps() if record['app'] == 'diskmap')
            build.assert_called_once_with(record, '1.0', '7', Path('build/store'))
            package.assert_called_once_with(record, bundle, '1.0', profile_path)
            dmg.assert_not_called()

    def test_studio_is_a_universal_app_store_release(self):
        record = next(record for record in apps() if record['app'] == 'studio')
        command = compile_command(record, Path('/tmp/LuaStudio.app'))
        self.assertEqual(record['channels'], ['appStore'])
        self.assertEqual(record['identifier'], 'org.luaobjc.studio')
        self.assertIn('DEVICE_FAMILY=1,2', command)
        self.assertIn('APP_DISPLAY_NAME=Luapp', command)
        self.assertIn('APP_BUNDLE=LuaStudio', command)
        self.assertIn('FILE_SHARING=0', command)
        self.assertNotIn('certificateSecret', record)
        self.assertNotIn('profileSecret', record)
        self.assertIn('vendor/libgit2', record['submodules'])

    def test_privacy_manifest_is_at_bundle_root_and_replaced_on_reuse(self):
        previous = Path.cwd()
        with tempfile.TemporaryDirectory() as directory:
            try:
                os.chdir(directory)
                Path('apps/test').mkdir(parents=True)
                Path('apps/test/init.lua').write_text('return App')
                Path('ios/LuaRuntime').mkdir(parents=True)
                Path('ios/LuaRuntime/Info.plist').write_bytes(plistlib.dumps({}))
                Path('ios/LuaRuntime/AppIcon.png').write_bytes(b'icon')
                Path('runtime').write_bytes(b'compiled-binary')
                manifest = Path('apps/test/PrivacyInfo.xcprivacy')
                manifest.write_bytes(plistlib.dumps({'NSPrivacyTracking': False}))
                arguments = ['bundle.py', '--binary', 'runtime', '--bundle', 'Test.app',
                             '--sdk', 'iphoneos', '--identifier', 'org.luaobjc.test',
                             '--minimum', '26.5', '--app', 'apps/test', '--entry', 'apps/test/init.lua',
                             '--display-name', 'Test', '--device-family', '2']
                with patch('sys.argv', arguments):
                    bundle_app()
                target = Path('Test.app/PrivacyInfo.xcprivacy')
                self.assertEqual(target.read_bytes(), manifest.read_bytes())
                self.assertFalse(Path('Test.app/Workspace/apps/test/PrivacyInfo.xcprivacy').exists())
                manifest.unlink()
                with patch('sys.argv', arguments):
                    bundle_app()
                self.assertFalse(target.exists())
            finally:
                os.chdir(previous)

    def test_universal_ios_bundle_has_both_device_families(self):
        previous = Path.cwd()
        with tempfile.TemporaryDirectory() as directory:
            try:
                os.chdir(directory)
                Path('apps/test').mkdir(parents=True)
                Path('apps/test/init.lua').write_text('return App')
                Path('ios/LuaRuntime').mkdir(parents=True)
                Path('ios/LuaRuntime/Info.plist').write_bytes(plistlib.dumps({}))
                Path('ios/LuaRuntime/AppIcon.png').write_bytes(b'icon')
                Path('runtime').write_bytes(b'compiled-binary')
                arguments = ['bundle.py', '--binary', 'runtime', '--bundle', 'Test.app',
                             '--sdk', 'iphoneos', '--identifier', 'org.luaobjc.test',
                             '--minimum', '26.5', '--app', 'apps/test', '--entry', 'apps/test/init.lua',
                             '--display-name', 'Test', '--device-family', '1,2']
                with patch('sys.argv', arguments):
                    bundle_app()
                info = plistlib.loads(Path('Test.app/Info.plist').read_bytes())
                self.assertEqual(info['UIDeviceFamily'], [1, 2])
                self.assertEqual(set(info['UISupportedInterfaceOrientations~ipad']), {
                    'UIInterfaceOrientationPortrait', 'UIInterfaceOrientationPortraitUpsideDown',
                    'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight'})
                self.assertEqual(info['CFBundleSupportedPlatforms'], ['iPhoneOS'])
                self.assertEqual(Path('Test.app/Workspace/apps/test/init.lua').read_text(), 'return App')
                self.assertEqual(Path('Test.app/AppIcon.png').read_bytes(), b'icon')
            finally:
                os.chdir(previous)

    def test_app_icon_catalog_replaces_host_icon_for_device_and_simulator(self):
        previous = Path.cwd()
        for sdk, families, targets in (('iphoneos', '1', ['iphone']),
                                       ('iphonesimulator', '1,2', ['iphone', 'ipad'])):
            with self.subTest(sdk=sdk), tempfile.TemporaryDirectory() as directory:
                try:
                    os.chdir(directory)
                    Path('apps/test/Assets.xcassets/AppIcon.appiconset').mkdir(parents=True)
                    Path('apps/test/init.lua').write_text('return App')
                    Path('ios/LuaRuntime').mkdir(parents=True)
                    host_info = {'CFBundleIcons': {'CFBundlePrimaryIcon': {'CFBundleIconFiles': ['HostIcon']}},
                                 'CFBundleIcons~ipad': {'CFBundlePrimaryIcon': {'CFBundleIconFiles': ['HostIcon']}}}
                    Path('ios/LuaRuntime/Info.plist').write_bytes(plistlib.dumps(host_info))
                    Path('ios/LuaRuntime/AppIcon.png').write_bytes(b'host-icon')
                    Path('runtime').write_bytes(b'compiled-binary')
                    Path('Test.app').mkdir()
                    Path('Test.app/AppIcon.png').write_bytes(b'old-host-icon')
                    icon_info = {'CFBundleIcons': {'CFBundlePrimaryIcon': {
                        'CFBundleIconName': 'AppIcon', 'CFBundleIconFiles': ['AppIcon60x60']}}}
                    def compile_icon(command, check):
                        self.assertTrue(check)
                        self.assertEqual(command[:4], ['xcrun', '--sdk', sdk, 'actool'])
                        self.assertEqual(command[4], 'apps/test/Assets.xcassets')
                        self.assertEqual(command[command.index('--platform') + 1], sdk)
                        self.assertEqual(command[command.index('--minimum-deployment-target') + 1], '26.5')
                        self.assertEqual(command[command.index('--app-icon') + 1], 'AppIcon')
                        self.assertEqual([command[i + 1] for i, value in enumerate(command)
                                          if value == '--target-device'], targets)
                        Path(command[command.index('--output-partial-info-plist') + 1]).write_bytes(plistlib.dumps(icon_info))
                        (Path(command[command.index('--compile') + 1]) / 'Assets.car').write_bytes(b'compiled-icons')
                    arguments = ['bundle.py', '--binary', 'runtime', '--bundle', 'Test.app',
                                 '--sdk', sdk, '--identifier', 'org.luaobjc.test', '--minimum', '26.5',
                                 '--app', 'test', '--entry', 'test/init.lua',
                                 '--display-name', 'Test', '--device-family', families]
                    with patch('sys.argv', arguments), patch('bundle.subprocess.run', side_effect=compile_icon) as compiler:
                        bundle_app()
                    compiler.assert_called_once()
                    info = plistlib.loads(Path('Test.app/Info.plist').read_bytes())
                    self.assertEqual(info['CFBundleIcons'], icon_info['CFBundleIcons'])
                    self.assertNotIn('CFBundleIcons~ipad', info)
                    self.assertEqual(info['CFBundleIdentifier'], 'org.luaobjc.test')
                    self.assertEqual(info['UIDeviceFamily'], [int(family) for family in families.split(',')])
                    self.assertEqual(info['LRTLocalEntry'], 'apps/test/init.lua')
                    self.assertEqual(Path('Test.app/Assets.car').read_bytes(), b'compiled-icons')
                    self.assertFalse(Path('Test.app/AppIcon.png').exists())
                    self.assertFalse(Path('Test.app/Workspace/apps/test/Assets.xcassets').exists())
                    self.assertEqual(Path('ios/LuaRuntime/AppIcon.png').read_bytes(), b'host-icon')
                finally:
                    os.chdir(previous)

    def test_runtime_assets_are_preserved_and_build_material_is_excluded(self):
        previous = Path.cwd()
        with tempfile.TemporaryDirectory() as directory:
            try:
                os.chdir(directory)
                source = Path('apps/test')
                runtime = ('init.lua', 'views/pages/Main.etlua', 'app.xml', 'shaders/Main.metal',
                           'data/model.bin', 'tour/page.jpg', 'assets/manifest.json')
                excluded = ('README.md', 'Info.plist', 'AppStore.entitlements',
                            'PrivacyInfo.xcprivacy', 'store-assets/app.json', 'fastlane/Fastfile',
                            'Build/main.lua', 'Test.xcodeproj/project.pbxproj',
                            'Assets.xcassets/AppIcon.png', '.git/config', 'ci_scripts/build.sh')
                for name in (*runtime, *excluded):
                    path = source / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text(name)
                destination = Path('workspace')
                copy_tree(source, destination, runtime_only=True)
                for name in runtime:
                    self.assertEqual((destination / source / name).read_text(), name)
                for name in excluded:
                    self.assertFalse((destination / source / name).exists())
            finally:
                os.chdir(previous)

    @unittest.skipUnless(__import__('shutil').which('ditto'), 'Requires Apple bundle archiver')
    def test_ipa_contains_payload_and_the_signed_copy_of_the_compiled_binary(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'unsigned/Test.app'
            source.mkdir(parents=True)
            info = {'CFBundleIdentifier': 'org.luaobjc.test', 'CFBundleVersion': '7.2',
                    'CFBundleShortVersionString': '1.2.3', 'UIDeviceFamily': [1]}
            (source / 'Info.plist').write_bytes(plistlib.dumps(info))
            (source / 'Test').write_bytes(b'compiled-binary')
            (source / 'Workspace').mkdir()
            (source / 'Workspace/init.lua').write_text('return App')
            def signed_copy(bundle, *args):
                (bundle / '_CodeSignature').mkdir()
                (bundle / '_CodeSignature/CodeResources').write_bytes(b'signature-fixture')
            with patch('release.sign_store', side_effect=signed_copy):
                artifact = store_package({'platform': 'iphone', 'product': 'Test'}, source, '1.2.3', Path('profile'))
            with zipfile.ZipFile(artifact) as archive:
                self.assertEqual(archive.read('Payload/Test.app/Test'), b'compiled-binary')
                self.assertEqual(archive.read('Payload/Test.app/_CodeSignature/CodeResources'), b'signature-fixture')
                packaged = plistlib.loads(archive.read('Payload/Test.app/Info.plist'))
                self.assertEqual(packaged, info)
            self.assertFalse((source / '_CodeSignature').exists())

    def test_toolchain_prefers_latest_stable_and_rejects_betas(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, version, build in (('Xcode_26.6.app', '26.6', '17F47'),
                                         ('Xcode_26.2.app', '26.2', '17C52'),
                                         ('Xcode.app', '27.0', '27A266a'),
                                         ('Xcode_27_RC.app', '27.0', '27A266')):
                path = root / name / 'Contents'
                path.mkdir(parents=True)
                (path / 'version.plist').write_bytes(plistlib.dumps(
                    {'CFBundleShortVersionString': version, 'ProductBuildVersion': build}))
            self.assertEqual(select_xcode(root), root / 'Xcode_26.6.app/Contents/Developer')
            (root / 'Xcode_26.6.app/Contents/version.plist').unlink()
            with self.assertRaises(ValueError):
                select_xcode(root)

    def test_platform_drives_compilation_and_device_family(self):
        records = {record['app']: record for record in apps()}
        self.assertEqual(records['diskmap']['platform'], 'macos')
        self.assertEqual(records['adventure-arena']['platform'], 'iphone')
        universal = compile_command(dict(records['adventure-arena'], platform='ios'), Path('/tmp/app.app'))
        self.assertIn('DEVICE_FAMILY=1,2', universal)
        self.assertIn('APP_DISPLAY_NAME=Elsewhere', universal)
        clipjoin = compile_command(records['clipjoin'], Path('/tmp/app.app'))
        self.assertIn('DEVICE_FAMILY=1,2', clipjoin)
        self.assertIn('BUNDLE_ID=org.luaobjc.clipjoin', clipjoin)
        self.assertEqual(records['clipjoin']['channels'], ['appStore'])
        phone = compile_command(records['adventure-arena'], Path('/tmp/app.app'))
        self.assertIn('SDK=iphoneos', phone)
        self.assertIn('DEVICE_FAMILY=1', phone)
        self.assertIn('FILE_SHARING=0', phone)
        tablet = dict(records['adventure-arena'], platform='ipad')
        self.assertIn('DEVICE_FAMILY=2', compile_command(tablet, Path('/tmp/app.app')))
        for slug in ('diskmap', 'dnb'):
            command = compile_command(records[slug], Path('/tmp/app.app'))
            self.assertIn('scripts/release/macos.mk', command)
            self.assertNotIn('SDK=iphoneos', command)

    def test_elsewhere_packages_only_the_original_catalog_and_its_stories(self):
        source = Path('apps/adventure-arena')
        with tempfile.TemporaryDirectory() as directory:
            workspace = Path(directory)
            copy_tree(source, workspace, runtime_only=True)
            prepare_workspace(workspace)
            app = workspace / source
            stories = app / 'zilscript'
            catalog = (app / 'Catalog.lua').read_text()

            self.assertEqual({path.name for path in (stories / 'books').iterdir()}, ORIGINAL_BOOKS)
            self.assertEqual(set(re.findall(r'id = Library\.storyId\("en", "([a-z-]+)"\)', catalog)), ORIGINAL_BOOKS)
            self.assertNotIn('infocom.', catalog)
            self.assertNotIn('battleworld', catalog)
            self.assertFalse((stories / 'infocom').exists())
            self.assertFalse((stories / 'prototypes').exists())
            self.assertFalse((app / 'assets/zork1.jpg').exists())
            self.assertTrue((stories / 'zork/LICENSE-ZORK-MIT').is_file())
            self.assertTrue((stories / 'zork-de/LICENSE-ZORK-MIT').is_file())
            self.assertTrue((stories / 'books-de/Catalog.lua').is_file())
            for line in catalog.splitlines():
                if 'cover = "' in line:
                    self.assertTrue((workspace / line.split('"')[1]).is_file(), line)
            for book in ORIGINAL_BOOKS:
                self.assertTrue((stories / 'books' / book / f'{book}.zil').is_file(), book)

    def test_invalid_or_missing_platform_never_falls_back(self):
        for change in ({'platform': 'watch'}, {'platform': ''}, {'channels': []}, {'profileSecret': ''},
                       {'certificateSecret': ''}, {'certificatePasswordSecret': ''}, {'app': '../test'}):
            records = apps()
            next(record for record in records if record['app'] == 'adventure-arena').update(change)
            with tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / 'apps.json'
                path.write_text(json.dumps(records))
                with self.assertRaises(ValueError):
                    apps(path)

    def test_versions_are_validated_before_use_in_paths(self):
        self.assertEqual(release_version('1.2.3'), '1.2.3')
        self.assertEqual(build_number('123.2'), '123.2')
        for value in ('1.2', 'v1.2.3', '1.2.3/other', '1.2.3;false'):
            with self.assertRaises(ValueError):
                release_version(value)
        for value in ('0', '10000', '1.100', '1.2.3.4', ''):
            with self.assertRaises(ValueError):
                build_number(value)

    def test_iphone_credentials_do_not_require_macos_certificates(self):
        phone = required_secrets('iphone', True)
        self.assertIn('APPSTORE_PROFILE', phone)
        self.assertNotIn('MACOS_CERTIFICATE_P12', phone)
        self.assertNotIn('APPSTORE_INSTALLER_P12', phone)
        self.assertIn('APPSTORE_INSTALLER_P12', required_secrets('macos', True))
        self.assertNotIn('APPSTORE_CERTIFICATE_P12', required_secrets('macos', False))

    def test_packaging_uses_same_signed_bundle(self):
        with tempfile.TemporaryDirectory() as directory, patch('release.copy_bundle', side_effect=lambda s, d: d), \
                patch('release.sign_store') as sign, patch('release.run') as run:
            source = Path(directory) / 'unsigned/Test.app'
            record = {'platform': 'iphone', 'product': 'Test'}
            artifact = store_package(record, source, '1.2.3', Path('profile'))
            self.assertEqual(artifact.name, 'Test-1.2.3.ipa')
            self.assertEqual(sign.call_args.args[0], Path(directory) / 'store/Test.app')
            self.assertEqual(run.call_args.args[0], 'ditto')
            self.assertEqual(run.call_args.args[-2].name, 'Payload')
            self.assertEqual(run.call_args.args[-1], artifact)
            record['platform'] = 'macos'
            artifact = store_package(record, source, '1.2.3', Path('profile'))
            self.assertEqual(artifact.suffix, '.pkg')
            self.assertEqual(run.call_args_list[-2].args[0], 'productbuild')

    def test_unsigned_artifacts_cannot_be_published(self):
        with patch('release.run') as run:
            with self.assertRaisesRegex(ValueError, 'Missing signed release artifact'):
                publish([{'app': 'missing-app', 'product': 'Test', 'platform': 'macos', 'channels': ['github']}], '1.2.3')
            run.assert_not_called()

    def test_publishing_uses_github_packages_without_store_only_artifacts(self):
        version = '1.2.3'
        with tempfile.TemporaryDirectory() as directory:
            previous = Path.cwd()
            try:
                os.chdir(directory)
                packages = [Path('build/release') / path for path in (
                    'youtube/VideoBrowser-1.2.3.dmg',
                    'diskmap/Diskmap-1.2.3.dmg', 'diskmap/Diskmap-1.2.3.pkg',
                    'dnb/DrumAndBass-1.2.3.dmg', 'adventure-arena/AdventureArena-1.2.3.ipa')]
                for package in packages:
                    package.parent.mkdir(parents=True, exist_ok=True)
                    package.touch()
                    package.with_suffix(package.suffix + '.signed').touch()
                with patch('release.subprocess.run') as gh, patch('release.run') as run:
                    gh.return_value.returncode = 0
                    publish(apps(), version)
                    run.assert_called_once_with('gh', 'release', 'upload', 'v' + version,
                                                *map(str, packages), '--clobber')
            finally:
                os.chdir(previous)


if __name__ == '__main__':
    unittest.main()
