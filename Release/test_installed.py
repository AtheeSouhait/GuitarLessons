"""Exercise the lesson tests against a mounted release, without API calls."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
app = Path(sys.argv[1]).resolve(strict=True)
resources = app / "Contents" / "Resources"
runtime = resources / "Runtime/bin"
python = runtime / "python3.12"
# Only the test fixture generator needs the desktop FFmpeg test source and video encoder.
generator = shutil.which("ffmpeg")
if not generator:
    raise SystemExit("Fixture generation needs FFmpeg on the test Mac")

with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    tests = work / 'Tests'
    tests.mkdir()
    (work / 'build').mkdir()
    (work / 'build/Guitar Lessons.app').symlink_to(app)
    (work / 'Tools').symlink_to(resources)
    for test in (root / 'Tests').glob('test_*.py'):
        source = test.read_text()
        if '"lavfi"' in source:
            if source.count('lesson.FF,') != 1:
                raise ValueError("Check fixture generation before changing the test copy")
            source = source.replace('lesson.FF,', repr(generator) + ',')
        (tests / test.name).write_text(source)
    env = dict(HOME=directory, PATH=str(runtime)+":/usr/bin:/bin", LANG="en_US.UTF-8",
               PYTHONNOUSERSITE="1", NODE_OPTIONS="--jitless", SSL_CERT_FILE="/etc/ssl/cert.pem",
               TEST_GP=str(work / 'example.gp5'))
    subprocess.run([python, "-B", "-c", """
from pathlib import Path
import guitarpro, os
m = guitarpro.models
song = m.Song()
voice = song.tracks[0].measures[0].voices[0]
for i in range(4):
    beat = m.Beat(voice, status=m.BeatStatus.normal)
    beat.notes.append(m.Note(beat, value=i+1, string=3, type=m.NoteType.normal))
    voice.beats.append(beat)
guitarpro.write(song, os.environ["TEST_GP"])
"""], cwd=work, env=env, check=True)
    subprocess.run([python, '-B', '-m', 'unittest', 'discover', '-s', 'Tests', '-v'],
                   cwd=work, env=env, check=True, timeout=180)
