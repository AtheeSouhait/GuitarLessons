"""Inspect a mounted installer for developer-only files and minimum OS versions."""
from collections import Counter
from pathlib import Path
import plistlib
import re
import subprocess
import sys
from framework import framework_link

app = Path(sys.argv[1]).resolve(strict=True)
meta = plistlib.loads((app/'Contents/Info.plist').read_bytes())
def version(s):
    return (tuple(map(int, s.split('.'))) + (0, 0))[:3]

versions = Counter()
count = 0
errors = []
for f in app.rglob('*'):
    if f.is_symlink():
        if not framework_link(app, f):
            errors.append(('Unexpected link',f.relative_to(app)))
        continue
    if not f.is_file():
        continue
    data = f.read_bytes()
    count += 1
    if (str(Path.home()).encode()+b'/' in data or data.startswith(b'SQLite format 3\x00') or
        re.search(rb'(?:sk-proj-[a-zA-Z0-9_-]{42,}|gh[pousr]_[a-zA-Z0-9]{30,}|-private-history\b|/Users/[^/\s]{1,80}/Documents/)', data)):
        errors.append(('Review private data', f.relative_to(app)))
    if data[:4] not in (b'\xcf\xfa\xed\xfe',b'\xca\xfe\xba\xbe',b'\xca\xfe\xba\xbf'):
        continue
    info = subprocess.check_output(['xcrun','vtool','-arch','arm64','-show-build',f],text=True)
    minimum = re.search(r'(?:minos|version)\s+([\d.]+)',info)
    if not minimum:
        errors.append(('Unknown macOS target',f.relative_to(app)))
    else:
        versions[minimum[1]] += 1
        if version(minimum[1]) > version(meta['LSMinimumSystemVersion']):
            errors.append(('Unsupported macOS target '+minimum[1], f.relative_to(app)))
print('Build',meta['CFBundleVersion'],'files',count,'binary deployment targets',dict(versions))
for error, file in errors:
    print(error,file)
if errors:
    raise SystemExit(1)
