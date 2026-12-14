#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
testdir=$(mktemp -d "$PWD/build/queue.XXXXXX")
echo "Test directory: $testdir"
cp Website/assets/first-light.glesson "$testdir/reference.glesson"
cp App/*.swift "$testdir/"
cp Tests/QueueChecks.swift Website/{privacy,terms,community}.md "$testdir/"
cd "$testdir"
mkdir -p "Queue Test.app/Contents/"{MacOS,Resources}
cp *.md "Queue Test.app/Contents/Resources/"
ln -s "$HOME/Library/Application Support/GuitarLessons/runtime" runtime
python3 - <<'PY'
from pathlib import Path
p=Path("Studio.swift")
s=p.read_text()
start=s.index("  static let root =")
end=s.index("  static let lessons",start)
p.write_text(s[:start]+'  static let root = URL(fileURLWithPath:"'+str(Path.cwd())+'")\n'+s[end:])
p=Path("Main.swift")
s=p.read_text()
assert "@main struct GuitarLessons" in s
p.write_text(s.replace("@main struct GuitarLessons","struct GuitarLessons"))
PY
cat > 'Queue Test.app/Contents/Resources/lesson.py' <<'PY'
import sys,json,time,uuid
from pathlib import Path
root=Path(__file__).resolve().parents[3]
req=json.load(sys.stdin)
name=req.get("media") or req.get("link")
if name=="Failure":sys.exit("Test failure")
print("@stage Reading fixture…",file=sys.stderr,flush=True)
usage=dict(inputTokens=100,outputTokens=20,nanoUSD=1600000,partial=False,responses=1,reasoning=0,cached=0,write30=0,write12=0)
print("@usage "+json.dumps(usage),file=sys.stderr,flush=True)
time.sleep(15 if name=="Stop" else .25)
uid=str(uuid.uuid4())
doc=dict(id=uid,title=name,artist="Test",mode="Sample",source="Local",video=False,media="sample",duration=10,
 tuning=list("EBGDAE"),wave=[.4]*480,sections=[dict(name="Intro",time=0)],events=[dict(time=0,duration=1,bar=0,
 notes=[dict(string=2,fret=1,tech="")])],tips=[dict(headline="Test",body="Example",chord="",time=0)],usage=usage)
path=root/"Lessons"/(uid+".json")
path.write_text(json.dumps(doc))
print(json.dumps(str(path)))
PY
swiftc -parse-as-library -swift-version 5 *.swift -o "Queue Test.app/Contents/MacOS/QueueTest"
"Queue Test.app/Contents/MacOS/QueueTest"
