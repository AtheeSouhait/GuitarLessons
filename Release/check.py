"""Exercise the signed helpers with an empty home, local test input and no developer tools."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
app = Path(sys.argv[1]).resolve()
res = app / "Contents/Resources"
bin = res / "Runtime/bin"
with tempfile.TemporaryDirectory() as home:
    env = dict(HOME=home, PATH=str(bin)+":/usr/bin:/bin", LANG="en_US.UTF-8",
               PYTHONNOUSERSITE="1", NODE_OPTIONS="--jitless", SSL_CERT_FILE="/etc/ssl/cert.pem")
    def call(*cmd, data="", expected=0):
        result = subprocess.run(cmd, input=data, text=True, encoding='utf-8',
            capture_output=True, cwd=res, env=env, timeout=60)
        if result.returncode != expected:
            raise RuntimeError(f'{cmd[0]} exited with {result.returncode}: {result.stderr[-1100:]}')
        return result.stdout

    py = bin / "python3.12"
    status = json.loads(call(py,'-B','lesson.py',data='{"action":"tabStatus"}'))
    assert status['count'] == 0 and not status['folders']
    assert call(py,'-B','-m','yt_dlp','--ignore-config','--version').strip()
    assert 'youtube' in call(py,'-B','-m','yt_dlp','--ignore-config','--js-runtimes','node','--list-extractors').lower()
    assert call(bin/'node','--version').startswith('v22.')
    call(py, '-B','-c',"""
import math, wave, struct, ssl, sys
from pathlib import Path
import lesson, astra, coach, guitarpro
from Catalog import scan
import youtube, yt_dlp_ejs
from tempfile import TemporaryDirectory
with TemporaryDirectory() as temp:
    lesson.ROOT=Path(temp)
    def fixture(identifier, folder):
        f=folder/'recording.mp4'
        f.write_bytes(b'fixture')
        return f,{'id':identifier}
    youtube.download=fixture
    with youtube.recording('test_Vid-01') as (f, _):
        assert f.is_file()
    assert not f.exists()
import sysconfig
assert sysconfig.get_config_var('BINDIR') == str(Path(sys.prefix) / 'bin')
assert Path(sys.prefix).resolve() == Path('Runtime').resolve(), sys.prefix
assert ssl.create_default_context().get_ca_certs()
song=Path.home() / 'Short clip.wav'
with wave.open(str(song),'wb') as f:
    f.setparams((1,2,22050,0,'NONE','not compressed'))
    f.writeframes(b''.join(struct.pack('<h',int(12345*math.sin(i*2*math.pi*220/22050))) for i in range(44100)))
audio,video,duration=lesson.decode(song)
assert len(audio)==44100 and not video and duration==2
clip=coach.Passage(dict(media=str(song),start=0,end=2,video=False))
assert clip.audio(0,1)
tab=Path.home()/'Tab.gp5'
guitarpro.write(guitarpro.models.Song(),str(tab))
assert guitarpro.parse(str(tab)).tracks
assert scan.analyze([('fixture',tab)])['fixture']['tracks']
""")
    for page in ('terms.md','privacy.md','community.md'):
        if (res / page).read_bytes() != (root / 'Website' / page).read_bytes():
            raise ValueError('Outdated policy: ' + page)
    fixture = (root / 'Website/assets/edition.json').read_text()
    call(bin / 'node','--jitless','-e',"""
const {unpack}=require('./Network/score')
const {Peer}=require('./Network/peer')
new Peer(process.env.HOME+'/community')
const packet=JSON.parse(require('fs').readFileSync(0,'utf8'))
if (!unpack(packet).score.events.length) process.exit(1)
""", data=fixture)
    for binfile in [*bin.iterdir(),*res.rglob('*.dylib'),*res.rglob('*.so'),*res.rglob('*.node'),res/'pitch', app/'Contents/MacOS/GuitarLessons']:
        deps=call('/usr/bin/otool', '-arch', 'arm64', '-L',binfile).splitlines()[1:]
        # otool -L includes the library's own install name. It is not a dependency.
        if binfile.suffix in {'.node', '.dylib', '.so'}:
            ids=call('/usr/bin/otool','-arch','arm64','-D',binfile).splitlines()[1:]
            if ids and deps and deps[0].strip().startswith(ids[0].strip() + ' ('):
                deps=deps[1:]
        for dep in deps:
            if not dep.strip().startswith(('/System/Library/', '/usr/lib/', '@rpath/', '@loader_path/', '@executable_path/')):
                raise ValueError((binfile,dep))
    print('Bundled Python, TLS roots, audio decode, clip extraction, Guitar Pro, Community signature and linkage passed.')
