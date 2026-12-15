"""Assemble a clean Developer ID candidate separately from the development build."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
from framework import framework_link

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'build'
TOOLS = BUILD / 'release-tools'
APP = 'Guitar Lessons.app'
SOURCE = BUILD / 'distribution' / APP
TARGET = BUILD / 'signed'
PYTHON = TOOLS / 'py/cpython-3.12.13-macos-aarch64-none'
PYVER = 'python3.12'


def run(*cmd, **kw):
    return subprocess.run(cmd, check=True, **kw)


def attach_tools(resources):
    runtime = resources / 'Runtime'
    lib = runtime / 'lib'
    bin = runtime / 'bin'
    bin.mkdir(parents=True)
    lib.mkdir()
    shutil.copy2(PYTHON / 'bin' / PYVER, bin)
    shutil.copy2(PYTHON / 'lib/libpython3.12.dylib', lib)
    run('install_name_tool','-id','@rpath/libpython3.12.dylib',lib / 'libpython3.12.dylib')
    skip = shutil.ignore_patterns('__pycache__', '*.pyc', 'test', 'tests', 'idlelib',
        'ensurepip', 'tkinter', '_tkinter*', '_ctypes_test*', 'site-packages',
        'turtledemo', 'SelfTest', 'mutagen', 'mutagen-*.dist-info', 'config-3.12-darwin', 'bin', '*.a', '*.whl')
    shutil.copytree(PYTHON / 'lib' / PYVER, lib / PYVER, ignore=skip)
    # uv records the build host's absolute prefix. Resolve it on the target Mac.
    config = lib / PYVER / '_sysconfigdata__darwin_darwin.py'
    values = config.read_text().replace(str(PYTHON), '{runtime}')
    config.write_text(values + """
import sys
build_time_vars = {key: (value.replace('{runtime}', sys.prefix) if isinstance(value, str) else value)
                   for key, value in build_time_vars.items()}
""")
    shutil.copytree(TOOLS / 'pypkg', lib / PYVER / 'site-packages', ignore=skip)
    shutil.copy2(TOOLS / 'node/bin/node', bin)
    for name in ['ffmpeg','ffprobe']:
        shutil.copy2(TOOLS / 'media/bin' / name, bin)
    for path in (TOOLS / 'media/lib').glob('*.dylib'):
        if re.fullmatch(r'lib[a-z]+\.\d+\.dylib', path.name):
            shutil.copy2(path, lib / path.name)
    notices = resources / 'ThirdParty'
    notices.mkdir()
    shutil.copy2(TOOLS / 'node/LICENSE', notices / 'Node.txt')
    shutil.copy2(TOOLS / 'ffmpeg-9.0.1/COPYING.LGPLv2.1', notices / 'FFmpeg-LGPL.txt')
    shutil.copy2(ROOT / 'Release/media.sh', notices / 'FFmpeg-build.txt')
    shutil.copy2(PYTHON / 'lib/python3.12/LICENSE.txt', notices / 'Python.txt')
    (notices / 'Readme.txt').write_text(
        'This application uses libraries from the FFmpeg project under the LGPLv2.1 or later.\n'
        'Unmodified source: https://ffmpeg.org/releases/ffmpeg-9.0.1.tar.xz\n'
        'The linked libraries are in Runtime/lib. See FFmpeg-build.txt for build options.\n'
        'Python and JavaScript package licenses accompany the packages.\n')
    if hashlib.sha256((resources / 'guitar.sf2').read_bytes()).hexdigest() == '0d4c08ea8c1c8924b3829084b0c8778f6d6b906f331e44fde51bc159f76b03b9':
        (notices / 'Guitar.txt').write_text(
            'Spanish classical guitar, 2019-06-18, Roberto for FreePats. CC0 1.0.\n'
            'https://freepats.zenvoid.org/Guitar/acoustic-guitar.html\n'
            'https://creativecommons.org/publicdomain/zero/1.0/\n')
    for bare in (resources / 'Network').rglob('*.bare'):
        bare.unlink()


def binary(path):
    with path.open('rb') as f:
        return f.read(4) in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf')


def sign(app, identity, team):
    def sign_one(path):
        run('codesign', '--force', '--sign', identity, '--timestamp', '--options', 'runtime',
            path, stdout=subprocess.PIPE)
        run('codesign','--verify','--strict', path)
    pieces=[]
    sparkle = app / 'Contents/Frameworks/Sparkle.framework'
    run('codesign', '--verify', '--deep', '--strict', sparkle)
    for path in app.rglob('*'):
        if path.is_symlink():
            if framework_link(app, path):
                continue
            raise ValueError(f'Unexpected link: {path}')
        if not path.is_file():
            continue
        if str(Path.home()).encode() + b'/' in path.read_bytes():
            raise ValueError(f'Personal path in {path.relative_to(app)}')
        if path.name == 'cacert.pem' and path.parent.name == 'certifi' and b'PRIVATE KEY' not in path.read_bytes():
            continue
        if path.suffix.lower() in {'.pem','.key','.p8','.p12','.db','.sqlite','.sqlite3','.glesson',
                                  '.jsonl','.gp','.gpx','.gp3','.gp4','.gp5','.mov','.mp4','.m4a','.mp3','.wav','.pyc'}:
            raise ValueError(f'Unexpected content: {path}')
        if binary(path) and path.name != 'GuitarLessons' and not path.is_relative_to(sparkle):
            with path.open('rb') as binary_file:
                if binary_file.read(4) in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
                    run('lipo',path,'-thin','arm64','-output',path)
            pieces.append(path)
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(sign_one, pieces))
    version = sparkle / 'Versions/B'
    for part in ('Autoupdate', 'Updater.app', 'XPCServices/Installer.xpc', 'XPCServices/Downloader.xpc'):
        sign_one(version / part)
    sign_one(sparkle)
    sign_one(app)
    run('codesign','--verify','--deep','--strict',app)
    info = run('codesign','-dvvv',app,capture_output=True,text=True).stderr
    for expected in ['TeamIdentifier='+team, 'Authority=Developer ID Application:', 'Timestamp=', '(runtime)']:
        if expected not in info:
            raise ValueError('Missing '+expected)
    print(f'Verified the app and {len(pieces)} nested binaries.')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--identity', required=True)
    parser.add_argument('--team', required=True)
    args = parser.parse_args()
    if not re.fullmatch('[A-Fa-f0-9]{40}', args.identity) or not re.fullmatch('[A-Z0-9]{10}',args.team):
        parser.error('Use a Developer ID Application certificate fingerprint and team identifier.')
    if (SOURCE / 'Contents/Resources/youtube.py').read_bytes() != (ROOT / 'Tools/youtube.py').read_bytes():
        raise ValueError('Expected the distribution build')
    TARGET.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=TARGET) as tmp:
        app = Path(tmp) / APP
        shutil.copytree(SOURCE, app, symlinks=True)
        info = app / 'Contents/Info.plist'
        meta = plistlib.loads(info.read_bytes())
        meta['GLBundledRuntime'] = True
        info.write_bytes(plistlib.dumps(meta))
        resources = app / 'Contents/Resources'
        attach_tools(resources)
        sign(app, args.identity, args.team)
        run('python3', ROOT / 'Release/check.py', app)
        stage = Path(tmp) / 'disk'
        stage.mkdir()
        app.rename(stage / APP)
        (stage / 'Applications').symlink_to('/Applications')
        name = 'Guitar-Lessons-' + meta['CFBundleShortVersionString'] + '-arm64.dmg'
        image = Path(tmp) / name
        run('hdiutil','create','-quiet','-format','UDZO','-fs','HFS+','-volname','Guitar Lessons','-srcfolder',stage,image)
        run('codesign','--force','--timestamp','--sign',args.identity,image)
        run('codesign','--verify','--strict',image)
        run('hdiutil','verify','-quiet',image)
        image.replace(TARGET / name)
        digest = hashlib.file_digest((TARGET / name).open('rb'), 'sha256').hexdigest()
        (TARGET / (name+'.sha256')).write_text(f'{digest}  {name}\n')
        print('Signed candidate. Apple notarization is a separate step.', TARGET / name)


if __name__ == '__main__':
    main()
