"""Collect dependency notices and matching source materials from a mounted app."""
from pathlib import Path
from email.parser import BytesParser
import hashlib
import json
import re
import sys
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parents[1]
tools = root / "build/release-tools"
resources = Path(sys.argv[1]).resolve(strict=True) / "Contents/Resources"
target = Path(sys.argv[2])
catalog = root / "Tools/Catalog/node_modules/@coderline/alphatab"
assert (resources / 'Catalog/alphaTab.core.min.mjs').read_bytes() == (catalog / 'dist/alphaTab.core.min.mjs').read_bytes()
sources = {
    'ffmpeg-9.0.1.tar.xz': (tools / 'ffmpeg.tar.xz', 'cf38e0e28c7e5605942c4a77755349b0145804a397af37eb1fb4c77cb237f635'),
    'pyguitarpro-0.11.tar.gz': (tools / 'license-inputs/pyguitarpro-0.11.tar.gz', 'd8692f9510a80a7c22b43b1c40fcd5ff32ae861241ef95a51cc607c3610f9f01'),
    'certifi-2026.11.20.tar.gz': (tools / 'license-inputs/certifi-2026.11.20.tar.gz', 'af1cb240a8133f105aa52684a3a3258339d7f2fd0bd4e2812698ff5cf5588c4e')
}
summary = ['# Guitar Lessons 0.18 · Third-party materials', '',
           'Each component retains its own license. This index records package metadata and the available notice files.',
           'Review this archive before redistribution. It is not a license for the combined application.',
           '', '## Source archives', '',
           '- [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0). See Sparkle.txt.',
           '- [FFmpeg](https://ffmpeg.org/releases/ffmpeg-9.0.1.tar.xz). See FFmpeg-build.txt for the build options.',
           '- [PyGuitarPro](https://pypi.org/project/PyGuitarPro/0.11/#files)',
           '- [certifi](https://pypi.org/project/certifi/2026.11.20/#files)',
           '- [alphaTab 1.9.0 source revision](https://github.com/CoderLine/alphaTab/tree/9f1aa10460df1b326123d28a2222f7b20d081e61). The archive includes the unminified core and the package notices.',
           '- [Basic Pitch](https://github.com/spotify/basic-pitch). See NOTICE for credits.',
           '- [FreePats](https://freepats.zenvoid.org/Guitar/acoustic-guitar.html). See Guitar.txt for the guitar samples.',
           '', '## Package inventory', '', '| Component | Version | License in metadata | Notice files |', '|---|---|---|---|']
missing = []
with ZipFile(target, 'w', compression=ZIP_DEFLATED) as archive:
    def add(f, name):
        assert f.is_file() and not f.is_symlink()
        assert not name.startswith('/') and '..' not in Path(name).parts
        archive.writestr(name, f.read_bytes())
    for f in [resources/'LICENSE', resources/'NOTICE', resources/'Sparkle.txt', *(resources/'ThirdParty').glob('*.txt')]:
        add(f, f.name)
    for f in [catalog/'LICENSE',catalog/'LICENSE.header',catalog/'dist/alphaTab.core.mjs']:
        add(f,'alphaTab/'+f.name)
    for name,(f,digest) in sources.items():
        if hashlib.sha256(f.read_bytes()).hexdigest()!=digest:
            raise ValueError(name)
        add(f,'source/'+name)
    archive.writestr('source/SHA256SUMS', ''.join(f'{digest}  {name}\n' for name,(_,digest) in sources.items()))

    def collect(group, folder, name, version, license):
        files=[p for p in folder.rglob('*') if p.is_file() and
               (re.match(r'(licen[cs]e|copying|notice|copyright)',p.name,re.I) or 'licenses' in p.parts)]
        for f in files:
            add(f, group+'/'+folder.name+'/'+str(f.relative_to(folder)))
        summary.append(f'| {name} | {version} | {license} | {len(files)} |')
        if not files:
            missing.append(name)
    for package in sorted((resources/'Network/node_modules').glob('*/package.json')):
        data=json.loads(package.read_text())
        collect('Node', package.parent,data['name'],data['version'],data.get('license','See package'))
    for folder in sorted((resources/'Runtime/lib/python3.12/site-packages').glob('*.dist-info')):
        meta=BytesParser().parsebytes((folder/'METADATA').read_bytes())
        collect('Python',folder,meta['Name'],meta['Version'],(meta['License-Expression'] or meta['License'] or 'See package').splitlines()[0][:68])
    summary.extend(['','## Packages without separate notice files','',*['- '+n for n in missing]])
    print('Review packages without separate notices:',missing)
    archive.writestr('README.md','\n'.join(summary)+'\n')
with ZipFile(target) as archive:
    assert archive.testzip() is None
    print(len(archive.namelist()), 'files checked')
