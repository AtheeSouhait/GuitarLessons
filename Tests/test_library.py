"""No network requests or user credentials. The release checks use the actual package."""

import contextlib
import io
import json
from pathlib import Path
import guitarpro
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
from test_astra import segment
import astra
import lesson
import tab_hints
import tab_library as library

APP = Path(__file__).resolve().parents[1] / "build/Guitar Lessons.app/Contents"
HELPER = APP / "MacOS/TabLibrary"


class LibraryPolicy(unittest.TestCase):
    def create(self, local, web=True):
        prompts = []

        def analyze(key, path, video, start, end, prompt, schema, meter):
            prompts.append(prompt)
            if schema is astra.MAP:
                return dict(
                    tuning=list("EBGDAE"),
                    capo=0,
                    part="Guitar",
                    approach="Picking",
                    sections=[dict(time=0, name="Intro")],
                )
            return segment(0)

        source = dict(
            summary="Web reference",
            sources=[dict(title="Source", url="https://example.org/")],
        )
        with (
            tempfile.TemporaryDirectory() as tmp,
            contextlib.redirect_stderr(io.StringIO()),
            patch.object(lesson, "ROOT", Path(tmp)),
            patch.object(
                lesson, "decode", return_value=(np.zeros(4 * 22050), False, 4)
            ),
            patch.object(astra, "ask", analyze),
            patch.object(tab_hints, "lookup", return_value=source) as online,
            patch.object(library, "lookup", return_value=local),
        ):
            media = Path(tmp) / "fixture.wav"
            media.write_bytes(b"audio")
            path = astra.create(
                dict(
                    media=str(media),
                    title="Sample",
                    artist="Artist",
                    libraryHints=True,
                    webHints=web,
                    key="fixture",
                ),
                lambda _: None,
            )
            return json.loads(Path(path).read_text()), prompts, online.call_count

    def test_match_skips_web_and_uses_summary_only(self):
        local = dict(
            origin="library", summary="capo 3", match="private filename.gp4", sources=[]
        )
        data, prompts, calls = self.create(local)
        self.assertEqual(data["tabHints"], local)
        self.assertEqual(calls, 0)
        self.assertEqual(len(prompts), 2)
        for prompt in prompts:
            self.assertIn("capo 3", prompt)
            self.assertNotIn("private filename", prompt)

    def test_miss_searches_once_unless_disabled(self):
        data, prompts, calls = self.create(None)
        self.assertEqual(calls, 1)
        self.assertEqual(data["tabHints"]["origin"], "web")
        self.assertTrue(all("Web reference" in p for p in prompts))
        data, prompts, calls = self.create(None, False)
        self.assertEqual(calls, 0)
        self.assertEqual(data["tabHints"]["origin"], "recording")

    def test_unavailable_library_does_not_trigger_search(self):
        with (
            patch.object(tab_hints, "lookup") as online,
            tempfile.TemporaryDirectory() as tmp,
            patch.object(lesson, "ROOT", Path(tmp)),
            patch.object(lesson, "decode", return_value=(np.zeros(4000), False, 4)),
        ):
            media = Path(tmp) / "fixture.wav"
            media.write_bytes(b"audio")
            library.index().write_text("broken")
            with self.assertRaisesRegex(ValueError, "rescan"):
                astra.create(
                    dict(
                        media=str(media),
                        title="Sample",
                        artist="Artist",
                        libraryHints=True,
                        webHints=True,
                        key="fixture",
                    ),
                    lambda _: None,
                )
            online.assert_not_called()


class FolderTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        self.enterContext(patch.object(lesson, "ROOT", root))
        self.a = root / "One"
        self.b = root / "Two"
        self.sub = self.a / "More"
        self.sub.mkdir(parents=True)
        self.b.mkdir()
        self.file = self.sub / "One.gp5"
        m = guitarpro.models
        song = m.Song(title="Night Walk", artist="Artist")
        song.tracks[0].name = "Guitar"
        voice = song.tracks[0].measures[0].voices[0]
        beat = m.Beat(voice, status=m.BeatStatus.normal)
        beat.notes.append(m.Note(beat, value=4, string=3, type=m.NoteType.normal))
        voice.beats.append(beat)
        song.tracks.append(
            m.Track(song, number=2, name="Drums", isPercussionTrack=True)
        )
        guitarpro.write(song, str(self.file))

    def scan(self, *folders):
        return library.scan.update(
            library.index(), list(map(str, folders)), lambda _: None
        )

    def test_optional_recursive_dedup_and_remove(self):
        self.assertEqual(library.status()["folders"], [])
        self.assertIsNone(library.lookup("Night Walk", "Artist"))
        duplicate = self.b / "Copy.GP5"
        shutil.copy(self.file, duplicate)
        (self.b / "Link.gp5").symlink_to(self.file)
        (self.b / "Alias").symlink_to(self.a)
        (self.b / ".hidden.gp5").write_bytes(b"hidden")
        info = self.scan(self.a, self.b, self.sub, self.a)
        self.assertEqual(info["count"], 1)
        self.assertEqual(len(info["folders"]), 3)
        self.assertEqual(set(library.read("files")), {str(self.file), str(duplicate)})
        self.assertEqual(library.status(), info)
        row = library.browse("Night Walk")[0]
        self.assertEqual(len(row["tracks"]), 2)
        self.assertTrue(row["tracks"][0]["usable"])
        self.assertFalse(row["tracks"][1]["usable"])
        self.assertIn(
            "One.gp5", library.lookup("Night Walk (Official Video)", "Artist")["match"]
        )
        self.assertIsNone(library.lookup("Night Walk", "Different"))
        with self.assertRaises(ValueError):
            library.lookup("", "", row["id"], 1)
        with patch.object(library.scan, "analyze", side_effect=AssertionError):
            self.scan(self.b)
        self.assertIn("Copy.GP5", library.lookup("", "", row["id"], 0)["match"])
        self.scan()
        self.assertEqual(library.browse("Artist"), [])
        self.assertTrue(duplicate.exists() and self.file.exists())
        self.assertNotIn("Night Walk", library.index().read_text())

    def test_modified_missing_and_bad_file(self):
        self.scan(self.a)
        before = library.index().read_bytes()
        with self.assertRaisesRegex(ValueError, "folder"):
            self.scan(self.a, self.b / "Missing")
        self.assertEqual(before, library.index().read_bytes())
        self.file.write_bytes(b"broken")
        with self.assertRaisesRegex(ValueError, "changed"):
            library.lookup("Night Walk", "Artist")
        self.assertEqual(self.scan(self.a)["unreadable"], 1)
        self.assertEqual(library.browse("One")[0]["tracks"], [])
        self.file.unlink()
        self.assertEqual(self.scan(self.a)["count"], 0)
        self.a.rename(self.b / "Moved")
        with self.assertRaisesRegex(ValueError, "rescan"):
            library.lookup("Night Walk", "Artist")
        self.scan()

    @unittest.skipUnless(APP.exists(), "Build the app first")
    def test_package_only_ships_reader(self):
        self.assertFalse(HELPER.exists())
        self.assertFalse((APP / "Resources/Tabs.sqlite").exists())
        self.assertFalse(
            any(
                p
                for p in APP.rglob("*")
                if p.suffix.lower() in library.scan.EXTENSIONS
                or p.name == "LocalTabs.jsonl"
            )
        )
        with patch.object(library.scan, "HERE", APP / "Resources/Catalog"):
            self.assertEqual(self.scan(self.a)["unreadable"], 0)
            self.assertIn(
                "common frets 4", library.lookup("Night Walk", "Artist")["summary"]
            )
