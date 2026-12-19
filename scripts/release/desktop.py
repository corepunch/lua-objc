"""Install a Finder launcher for the current macOS checkout."""
import ctypes
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

from release import ROOT, apps, bundle_resources, compile_assets, run


def assemble(record, bundle, info):
    resources = bundle_resources(record)
    contents = bundle / 'Contents'
    (contents / 'MacOS').mkdir(parents=True)
    (contents / 'Resources').mkdir()
    shutil.copy2(ROOT / 'build/desktop/Launcher', contents / 'MacOS' / info['CFBundleExecutable'])
    for name, value in resources.items():
        (contents / 'Resources' / name).write_text(value, encoding='utf-8')
    environment = {source['env']: name for name, source in record.get('resources', {}).items()}
    metadata = dict(info, LuaObjCWorkspace=str(ROOT), LuaObjCEnvironment=environment)
    metadata.update(compile_assets(record, bundle, 'macosx'))
    (contents / 'Info.plist').write_bytes(plistlib.dumps(metadata))
    run('codesign', '--sign', '-', bundle)
    run('codesign', '--verify', '--deep', '--strict', bundle)


def install(record, directory):
    info = plistlib.loads(Path(record['plist']).read_bytes())
    destination = directory / (info['CFBundleDisplayName'] + '.app')
    if destination.is_symlink():
        raise ValueError(f'Cannot replace a symlink: {destination}')
    replacing = destination.exists()
    if replacing:
        current = plistlib.loads((destination / 'Contents/Info.plist').read_bytes())
        if current['CFBundleIdentifier'] != info['CFBundleIdentifier']:
            raise ValueError(f'Another app occupies {destination}')
        run('codesign', '--verify', '--deep', '--strict', destination)
        signature = subprocess.check_output(['codesign', '-dv', destination], stderr=subprocess.STDOUT)
        if b'Signature=adhoc' not in signature:
            raise ValueError(f'Only local development builds can be replaced: {destination}')
    running = subprocess.run(['pgrep', '-x', info['CFBundleExecutable']], stdout=subprocess.DEVNULL)
    if running.returncode != 1:
        raise ValueError(f"Quit {info['CFBundleDisplayName']} before installing the launcher")

    # Stage on the destination volume. Finder only ever sees a complete,
    # signed application, even if the build or the swap fails.
    with tempfile.TemporaryDirectory(prefix='.lua-objc-', dir=directory) as staging:
        bundle = Path(staging) / destination.name
        assemble(record, bundle, info)
        if replacing:
            rename = ctypes.CDLL(None, use_errno=True).renamex_np
            rename_swap = 0x00000002  # macOS <sys/stdio.h> RENAME_SWAP
            if rename(os.fsencode(bundle), os.fsencode(destination), rename_swap):
                raise OSError(ctypes.get_errno(), 'Could not exchange app bundles', destination)
        else:
            bundle.rename(destination)
    return destination


if __name__ == '__main__':
    app = next(item for item in apps() if item['app'] == sys.argv[1] and item['platform'] == 'macos')
    print(install(app, Path.home() / 'Desktop'))
