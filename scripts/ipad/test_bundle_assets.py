"""Offline checks that a bundle carries the shared asset kits its app names."""
import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('ipad_bundle', Path(__file__).with_name('bundle.py'))
bundle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bundle)


class AssetKitTest(unittest.TestCase):
    def test_coin_quest_names_the_platformer_kit(self):
        previous = Path.cwd()
        try:
            os.chdir(ROOT)
            self.assertEqual(bundle.asset_kits('apps/coin-quest'), ['platformer-kit'])
        finally:
            os.chdir(previous)

    def test_studio_game_rulebooks_are_runtime_project_sources(self):
        previous = Path.cwd()
        with tempfile.TemporaryDirectory() as output:
            try:
                os.chdir(ROOT)
                source = Path('apps/studio/Documents/Games/Platformer')
                bundle.copy_tree(source, Path(output), runtime_only=True)
                self.assertTrue((Path(output) / source / 'AGENTS.md').is_file())
            finally:
                os.chdir(previous)

    def test_only_existing_kits_named_in_sources_are_bundled(self):
        previous = Path.cwd()
        with tempfile.TemporaryDirectory() as directory:
            try:
                os.chdir(directory)
                Path('assets/kenney/space-kit').mkdir(parents=True)
                Path('assets/kenney/unused-kit').mkdir(parents=True)
                Path('apps/game/views').mkdir(parents=True)
                Path('apps/game/views/Stage.etlua').write_text('<Node model="assets/kenney/space-kit/models/ship.glb" />')
                Path('apps/game/init.lua').write_text('local KIT = "assets/kenney/missing-kit/models/"')
                self.assertEqual(bundle.asset_kits('apps/game'), ['space-kit'])
            finally:
                os.chdir(previous)


class LocalizationTest(unittest.TestCase):
    def test_lproj_folders_go_to_the_bundle_root_and_stale_ones_go(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'app/de.lproj').mkdir(parents=True)
            (root / 'app/de.lproj/InfoPlist.strings').write_text('"a" = "b";')
            (root / 'bundle/fr.lproj').mkdir(parents=True)
            bundle.copy_localizations(root / 'app', root / 'bundle', 'iphonesimulator')
            self.assertTrue((root / 'bundle/de.lproj/InfoPlist.strings').is_file())
            self.assertFalse((root / 'bundle/fr.lproj').exists())

    def test_string_catalogs_compile_into_the_bundle_root(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / 'app'
            app.mkdir()
            catalog = app / 'Localizable.xcstrings'
            catalog.touch()
            output = Path(directory) / 'bundle'
            with patch.object(bundle.subprocess, 'run') as run:
                bundle.copy_localizations(app, output, 'iphoneos')
            run.assert_called_once_with(
                ['xcrun', '--sdk', 'iphoneos', 'xcstringstool', 'compile', str(catalog),
                 '--output-directory', str(output)], check=True)

    def test_the_workspace_copy_leaves_localization_sources_out(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'app/ru.lproj').mkdir(parents=True)
            (root / 'app/ru.lproj/InfoPlist.strings').write_text('"a" = "b";')
            (root / 'app/init.lua').write_text('return {}')
            (root / 'app/Localizable.xcstrings').touch()
            previous = Path.cwd()
            try:
                os.chdir(root)
                bundle.copy_tree('app', root / 'workspace', runtime_only=True)
            finally:
                os.chdir(previous)
            self.assertTrue((root / 'workspace/app/init.lua').is_file())
            self.assertFalse((root / 'workspace/app/ru.lproj').exists())
            self.assertFalse((root / 'workspace/app/Localizable.xcstrings').exists())


if __name__ == '__main__':
    unittest.main()
