#!/usr/bin/env python3
"""Focused safety checks for the Luapp ZIP and checkout build handoff."""
from pathlib import Path
import json
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).parent))
import luapp_build

ROOT = Path(__file__).resolve().parents[2]
ICON = ROOT / 'apps/studio/ProjectIcons/rocket.png'
MANIFEST = '''return {
\tname = "Build Test",
\tbundleId = "org.example.buildtest",
\tappIcon = "paperplane.fill",
\tprojectIcon = "rocket-sketch",
\tfiles = {
\t\t"init.lua",
\t},
}
'''


class LuappBuildTests(unittest.TestCase):
    def write_project(self, root):
        root.mkdir(parents=True)
        (root / 'project.lua').write_text(MANIFEST)
        (root / 'init.lua').write_text('return require("apps.BuildTest.Model")\n')
        (root / 'AppIcon.png').write_bytes(ICON.read_bytes())
        return root

    def test_literal_metadata_is_parsed_without_running_lua(self):
        metadata = luapp_build.parse_project_manifest(MANIFEST.encode())
        self.assertEqual(metadata['name'], 'Build Test')
        self.assertEqual(metadata['bundleId'], 'org.example.buildtest')
        self.assertEqual(metadata['files'], ['init.lua'])
        localized = MANIFEST.replace('Build Test', 'München Spiel')
        self.assertEqual(luapp_build.parse_project_manifest(localized)['name'], 'München Spiel')
        with self.assertRaisesRegex(ValueError, 'literal project metadata'):
            luapp_build.parse_project_manifest('os.execute("touch /tmp/not-run")')
        with self.assertRaisesRegex(ValueError, 'bundle identifier'):
            luapp_build.parse_project_manifest(MANIFEST.replace('org.example.buildtest', 'bad;id'))
        with self.assertRaisesRegex(ValueError, 'display name'):
            luapp_build.parse_project_manifest(MANIFEST.replace('Build Test', '$(touch bad)'))
        with self.assertRaisesRegex(ValueError, 'unsafe project path'):
            luapp_build.parse_project_manifest(MANIFEST.replace('"init.lua"', '"../init.lua"'))

    def test_zip_and_checkout_stage_the_same_manifest_owned_project(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            checkout = self.write_project(root / 'checkout folder' / 'renamed checkout')
            archive_path = root / 'archive folder' / 'renamed archive.zip'
            archive_path.parent.mkdir()
            with zipfile.ZipFile(archive_path, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
                for name in ('project.lua', 'init.lua', 'AppIcon.png'):
                    archive.write(checkout / name, 'renamed wrapper/' + name)
                archive.writestr('renamed wrapper/README.md', 'Build locally')
                archive.writestr('.git/config', 'private')
            # Private archive entries are rejected before any staging write.
            with tempfile.TemporaryDirectory() as stage:
                with self.assertRaisesRegex(ValueError, 'unsafe project path'):
                    luapp_build.stage_project(archive_path, Path(stage))
            # A normal source export and a checkout have the same build plan.
            with zipfile.ZipFile(archive_path, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
                for name in ('project.lua', 'init.lua', 'AppIcon.png'):
                    archive.write(checkout / name, 'renamed wrapper/' + name)
                archive.writestr('renamed wrapper/README.md', 'Build locally')
            with tempfile.TemporaryDirectory() as archive_stage, tempfile.TemporaryDirectory() as checkout_stage:
                archive_plan = luapp_build.stage_project(archive_path, Path(archive_stage))
                checkout_plan = luapp_build.stage_project(checkout, Path(checkout_stage))
                self.assertEqual(archive_plan[:2], checkout_plan[:2])
                self.assertEqual((archive_plan[2] / 'init.lua').read_bytes(),
                                 (checkout_plan[2] / 'init.lua').read_bytes())
                icon_set = archive_plan[2] / 'Assets.xcassets/AppIcon.appiconset'
                contents = json.loads((icon_set / 'Contents.json').read_text())
                self.assertEqual(contents['images'][0]['idiom'], 'universal')
                self.assertEqual(contents['images'][0]['size'], '1024x1024')
                self.assertEqual((icon_set / 'AppIcon.png').read_bytes(), ICON.read_bytes())

    def test_renamed_export_uses_its_exported_app_namespace(self):
        # Studio Export.items rewrites modules to apps.<project-id>, while the
        # ZIP name and its enclosing share-sheet folder are user-controlled.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            checkout = self.write_project(root / 'arbitrary local folder')
            (checkout / 'init.lua').write_text(
                'return require("apps.project_7f31.Controller")\n')
            archive_path = root / 'renamed by user.zip'
            with zipfile.ZipFile(archive_path, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
                for name in ('project.lua', 'init.lua', 'AppIcon.png'):
                    archive.write(checkout / name, 'renamed share folder/' + name)
                archive.writestr('renamed share folder/README.md', 'Build locally')
            with tempfile.TemporaryDirectory() as stage:
                slug, metadata, app_root = luapp_build.stage_project(archive_path, Path(stage))
                self.assertEqual(metadata['name'], 'Build Test')
                self.assertEqual(slug, 'project_7f31')
                self.assertEqual((app_root / 'init.lua').read_text(),
                                 'return require("apps.project_7f31.Controller")\n')

    def test_raw_clone_namespace_is_rewritten_into_export_app_path(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            checkout = self.write_project(root / 'folder name chosen by user')
            (checkout / 'init.lua').write_text('return require("demo.playground.Controller")\n')
            with tempfile.TemporaryDirectory() as stage:
                slug, _, app_root = luapp_build.stage_project(checkout, Path(stage))
                self.assertEqual(slug, 'BuildTest')
                self.assertEqual((app_root / 'init.lua').read_text(),
                                 'return require("apps.BuildTest.Controller")\n')

    def test_zip_rejects_traversal_and_symlinks(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive_path = root / 'BuildTest.zip'
            with zipfile.ZipFile(archive_path, 'w') as archive:
                archive.writestr('../escape.lua', 'return true')
            with zipfile.ZipFile(archive_path) as archive:
                with self.assertRaisesRegex(ValueError, 'unsafe ZIP path'):
                    luapp_build._safe_members(archive)
            with zipfile.ZipFile(archive_path, 'w') as archive:
                info = zipfile.ZipInfo('link.lua')
                info.create_system = 3
                info.external_attr = (0o120777 << 16)
                archive.writestr(info, 'target.lua')
            with zipfile.ZipFile(archive_path) as archive:
                with self.assertRaisesRegex(ValueError, 'symlinks are not allowed'):
                    luapp_build._safe_members(archive)

    def test_staged_project_copies_into_its_runtime_namespace(self):
        import bundle
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            checkout = self.write_project(root / 'BuildTest')
            with tempfile.TemporaryDirectory() as stage:
                _, _, app_root = luapp_build.stage_project(checkout, Path(stage))
                self.assertEqual(bundle.resolve_app_and_entry(
                    str(app_root), 'apps/BuildTest/init.lua', 'apps/BuildTest'),
                    (str(app_root), 'apps/BuildTest/init.lua'))
                workspace = root / 'Workspace'
                bundle.copy_tree(app_root, workspace, runtime_only=True, destination='apps/BuildTest')
                self.assertTrue((workspace / 'apps/BuildTest/init.lua').is_file())
                self.assertFalse((workspace / 'init.lua').exists())


if __name__ == '__main__':
    unittest.main()
