#!/usr/bin/env python3
"""Build an unsigned Luapp project ZIP or checkout with the repository host."""
import argparse
import ast
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
MAX_FILES = 2000
MAX_FILE_BYTES = 16 * 1024 * 1024
MAX_ARCHIVE_BYTES = 128 * 1024 * 1024
ALLOWED_SUFFIXES = {'.lua', '.etlua', '.xml', '.json', '.md', '.png', '.jpg', '.jpeg', '.svg', '.gltf', '.glb', '.bin'}
STRING = r'("(?:\\.|[^"\\])*")'


def _literal_string(source):
    value = ast.literal_eval(source)
    if not isinstance(value, str):
        raise ValueError('project metadata fields must be literal strings')
    return value


def parse_project_manifest(data):
    """Read the generated literal manifest without evaluating Lua source."""
    if isinstance(data, bytes):
        if len(data) > 1024 * 1024:
            raise ValueError('project.lua is too large')
        try:
            data = data.decode('utf-8')
        except UnicodeDecodeError as error:
            raise ValueError('project.lua must be UTF-8') from error
    pattern = re.compile(
        r'^\s*return\s*\{\s*'
        r'name\s*=\s*' + STRING + r'\s*,\s*'
        r'bundleId\s*=\s*' + STRING + r'\s*,\s*'
        r'appIcon\s*=\s*' + STRING + r'\s*,\s*'
        r'projectIcon\s*=\s*' + STRING + r'\s*,\s*'
        r'files\s*=\s*\{(?P<files>.*?)\}\s*,?\s*\}\s*$', re.S)
    match = pattern.fullmatch(data)
    if not match:
        raise ValueError('project.lua must use the generated literal project metadata format')
    name, bundle_id, app_icon, project_icon = (
        _literal_string(match.group(i)) for i in range(1, 5))
    files = []
    tail = match.group('files').strip()
    string_pattern = re.compile(r'\s*' + STRING + r'\s*,?')
    while tail:
        file_match = string_pattern.match(tail)
        if not file_match:
            raise ValueError('project file list must contain only literal paths')
        files.append(_literal_string(file_match.group(1)))
        tail = tail[file_match.end():]
    if not name or len(name) > 80 or any(not (char.isalnum() or char in ' ._-') for char in name):
        raise ValueError('project display name may contain letters, numbers, spaces, dots, underscores and hyphens')
    if len(bundle_id) > 255 or not re.fullmatch(r'[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+', bundle_id):
        raise ValueError('invalid bundle identifier')
    if not app_icon or not project_icon:
        raise ValueError('project icon metadata is missing')
    if len(files) > MAX_FILES or len(set(files)) != len(files):
        raise ValueError('project file list is too large or contains duplicates')
    for path in files:
        validate_project_path(path)
        if PurePosixPath(path).suffix.lower() not in ALLOWED_SUFFIXES and Path(path).name != 'AGENTS.md':
            raise ValueError(f'unsupported project file: {path}')
    if 'init.lua' not in files:
        raise ValueError('project.lua must include init.lua')
    return {'name': name, 'bundleId': bundle_id, 'appIcon': app_icon,
            'projectIcon': project_icon, 'files': files}


def validate_project_path(name):
    if (not isinstance(name, str) or not name or name.startswith('/') or name.endswith('/')
            or '//' in name or '\\' in name or ':' in name):
        raise ValueError('project paths must be relative POSIX paths')
    path = PurePosixPath(name)
    if path.is_absolute() or any(part in ('', '.', '..') or part.startswith('.') for part in path.parts):
        raise ValueError(f'unsafe project path: {name}')
    if any(part.lower() == '.git' or part.lower() == 'data' for part in path.parts):
        raise ValueError(f'private project path is not buildable: {name}')
    return path


def _archive_contents(archive):
    members = _safe_members(archive)
    contents = _read_archive(archive, members)
    if 'project.lua' in contents:
        return contents
    prefixes = {PurePosixPath(name).parts[0] for name in contents}
    if len(prefixes) == 1 and all(len(PurePosixPath(name).parts) > 1 for name in contents):
        prefix = next(iter(prefixes)) + '/'
        return {name[len(prefix):]: value for name, value in contents.items()}
    return contents


def _namespace_slug(source, archive_source, metadata, contents):
    entry = contents.get('init.lua', b'')
    if isinstance(entry, bytes):
        namespaces = set(re.findall(rb'apps[./]([A-Za-z0-9_-]+)[./]', entry))
    else:
        namespaces = set()
    if len(namespaces) == 1:
        return next(iter(namespaces)).decode('ascii')
    # Studio project IDs are derived from the display name. Raw clones keep
    # demo.playground references; the build maps those to this stable path.
    from_name = re.sub(r'[^A-Za-z0-9_-]', '', metadata['name'])
    if from_name:
        return from_name[:64]
    candidate = re.sub(r'[^A-Za-z0-9_-]', '', Path(source).stem if archive_source else Path(source).name)
    if candidate:
        return candidate[:64]
    raise ValueError('project metadata does not provide a usable app namespace')


def _safe_members(archive):
    total = 0
    seen = set()
    members = []
    for info in archive.infolist():
        name = info.filename
        path = PurePosixPath(name)
        mode = info.external_attr >> 16
        if path.is_absolute() or '\\' in name or ':' in name or any(part in ('..', '.') for part in path.parts):
            raise ValueError(f'unsafe ZIP path: {name}')
        if name in seen:
            raise ValueError(f'duplicate ZIP path: {name}')
        seen.add(name)
        if stat.S_ISLNK(mode):
            raise ValueError(f'ZIP symlinks are not allowed: {name}')
        if info.is_dir():
            continue
        if stat.S_IFMT(mode) not in (0, stat.S_IFREG):
            raise ValueError(f'unsupported ZIP entry type: {name}')
        if len(path.parts) != 1:
            # Project archives are a flat root plus manifest-owned source paths.
            validate_project_path(name)
        else:
            validate_project_path(name)
        total += info.file_size
        if info.file_size > MAX_FILE_BYTES or total > MAX_ARCHIVE_BYTES:
            raise ValueError('project ZIP exceeds the build size limit')
        if info.file_size > 0 and info.compress_size == 0:
            raise ValueError(f'invalid compressed size: {name}')
        members.append(info)
    if len(members) > MAX_FILES + 3:
        raise ValueError('project ZIP contains too many files')
    return members


def _read_archive(archive, members):
    contents = {}
    total = 0
    for info in members:
        value = bytearray()
        with archive.open(info, 'r') as stream:
            while True:
                chunk = stream.read(min(1024 * 1024, MAX_FILE_BYTES + 1 - len(value)))
                if not chunk:
                    break
                value.extend(chunk)
                total += len(chunk)
                if len(value) > MAX_FILE_BYTES or total > MAX_ARCHIVE_BYTES:
                    raise ValueError('project ZIP exceeds the build size limit')
        if len(value) != info.file_size:
            raise ValueError(f'ZIP size does not match its directory entry: {info.filename}')
        contents[info.filename] = bytes(value)
    return contents


def _validate_icon(app_root):
    icon = app_root / 'AppIcon.png'
    if not icon.is_file() or icon.is_symlink():
        raise ValueError('project AppIcon.png is missing or not a regular file')
    content = icon.read_bytes()
    if len(content) > MAX_FILE_BYTES or len(content) < 24 or content[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError('AppIcon.png must be a valid bounded PNG')
    width = int.from_bytes(content[16:20], 'big')
    height = int.from_bytes(content[20:24], 'big')
    if (width, height) != (1024, 1024):
        raise ValueError('AppIcon.png must be 1024 × 1024 pixels')
    assets = app_root / 'Assets.xcassets'
    icon_set = assets / 'AppIcon.appiconset'
    icon_set.mkdir(parents=True, exist_ok=True)
    (assets / 'Contents.json').write_text(
        '{"info":{"author":"xcode","version":1}}\n', encoding='utf-8')
    (icon_set / 'Contents.json').write_text(json.dumps({
        'images': [{'filename': 'AppIcon.png', 'idiom': 'universal',
                    'platform': 'ios', 'size': '1024x1024'}],
        'info': {'author': 'xcode', 'version': 1}}, separators=(',', ':')) + '\n',
        encoding='utf-8')
    shutil.copyfile(icon, icon_set / 'AppIcon.png')


def _checked_source_file(root, name):
    current = root
    for part in validate_project_path(name).parts:
        current = current / part
        if current.is_symlink():
            raise ValueError(f'project symlinks are not allowed: {name}')
    if not current.is_file():
        raise ValueError(f'project file is missing or not regular: {name}')
    if current.stat().st_size > MAX_FILE_BYTES:
        raise ValueError(f'project file is too large: {name}')
    return current


def stage_project(source, staging_root):
    source = Path(source)
    archive_source = source.is_file() and source.suffix.lower() == '.zip'
    if not source.exists():
        raise ValueError(f'project source does not exist: {source}')
    if archive_source:
        with zipfile.ZipFile(source) as archive:
            contents = _archive_contents(archive)
    else:
        if not source.is_dir() or source.is_symlink():
            raise ValueError('source must be a ZIP or project directory')
        contents = {}
    if archive_source:
        manifest_data = contents.get('project.lua')
    else:
        manifest_path = _checked_source_file(source, 'project.lua')
        manifest_data = manifest_path.read_bytes()
    if manifest_data is None:
        raise ValueError('project ZIP must contain project.lua')
    metadata = parse_project_manifest(manifest_data)
    slug = _namespace_slug(source, archive_source, metadata, contents)
    app_root = staging_root / 'apps' / slug
    app_root.mkdir(parents=True)
    expected = set(metadata['files']) | {'project.lua', 'AppIcon.png'}
    if archive_source and set(contents) - expected - {'README.md'}:
        raise ValueError('project ZIP contains files not listed in project.lua')
    if not archive_source:
        for path in sorted(expected):
            full = _checked_source_file(source, path)
            contents[path] = full.read_bytes()
        contents['project.lua'] = manifest_data
    if not expected.issubset(contents):
        missing = sorted(expected - set(contents))
        raise ValueError('project ZIP is missing required files: ' + ', '.join(missing))
    module_namespace = slug.encode('ascii')
    for path in metadata['files']:
        if path.endswith(('.lua', '.etlua', '.md')):
            contents[path] = contents[path].replace(b'demo.playground', b'apps.' + module_namespace)
            contents[path] = contents[path].replace(b'demo/playground', b'apps/' + module_namespace)
    for path in expected:
        target = app_root.joinpath(*validate_project_path(path).parts)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(contents[path])
    _validate_icon(app_root)
    return slug, metadata, app_root


def build(source, output, sdk='iphoneos', arch='arm64', device_family='1,2', minimum='26.5'):
    if sdk not in ('iphoneos', 'iphonesimulator'):
        raise ValueError('SDK must be iphoneos or iphonesimulator')
    if not re.fullmatch(r'[A-Za-z0-9_,-]+', arch):
        raise ValueError('invalid architecture')
    if device_family not in ('1', '2', '1,2'):
        raise ValueError('invalid device family')
    if not re.fullmatch(r'\d+\.\d+(?:\.\d+)?', minimum):
        raise ValueError('invalid minimum operating system version')
    requested_output = Path(output).resolve() if output else None
    if requested_output and requested_output.exists():
        raise ValueError(f'output already exists: {requested_output}')
    (ROOT / 'build').mkdir(exist_ok=True)
    # Staging is disposable and lives under build; the final .app is retained.
    with tempfile.TemporaryDirectory(prefix='luapp-stage-', dir=ROOT / 'build') as temp:
        slug, metadata, app_root = stage_project(source, Path(temp))
        output = requested_output or (ROOT / 'build' / 'luapp' / (slug + '.app'))
        output.parent.mkdir(parents=True, exist_ok=True)
        if output.exists():
            raise ValueError(f'output already exists: {output}')
        entry = f'apps/{slug}/init.lua'
        internal_bundle = Path(temp) / (slug + '.app')
        command = [
            'make', '-f', 'scripts/ipad/build.mk', f'SDK={sdk}', f'ARCH={arch}',
            f'APP={slug}', f'APP_DIR={app_root}', f'APP_ENTRY={entry}',
            f'APP_DISPLAY_NAME={metadata["name"]}', f'APP_BUNDLE={slug}',
            f'BUNDLE_ID={metadata["bundleId"]}', f'BUNDLE={internal_bundle}',
            f'DEVICE_FAMILY={device_family}', f'IOS_MIN={minimum}', f'WORKSPACE_APP=apps/{slug}', 'app']
        subprocess.run(command, cwd=ROOT, check=True)
        shutil.move(str(internal_bundle), output)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', required=True, help='Luapp ZIP or a checked-out project folder')
    parser.add_argument('--output', help='unsigned .app output path')
    parser.add_argument('--sdk', choices=('iphoneos', 'iphonesimulator'), default='iphoneos')
    parser.add_argument('--arch', default='arm64')
    parser.add_argument('--device-family', choices=('1', '2', '1,2'), default='1,2')
    parser.add_argument('--minimum', default='26.5')
    args = parser.parse_args()
    try:
        result = build(args.source, args.output, args.sdk, args.arch, args.device_family, args.minimum)
    except (OSError, ValueError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print(result)


if __name__ == '__main__':
    main()
