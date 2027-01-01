"""Exercise the LX helper's JSON output using a synthetic cache."""

import base64
import io
import json
import os
import runpy
import sqlite3
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "widgets/FrameDesktop/scripts/read_lx_lyrics.py"
LINE = "[00:01.00]AB"
TIMED = "[00:01.00]<0,300>A<300,400>B"


class LxLyricsTest(unittest.TestCase):
    def setUp(self):
        appdata = tempfile.TemporaryDirectory()
        self.addCleanup(appdata.cleanup)
        self.appdata = appdata.name
        self.folder = Path(self.appdata) / "lx-music-desktop" / "LxDatas"
        self.folder.mkdir(parents=True)
        self.db = sqlite3.connect(self.folder / "lx.data.db")
        self.addCleanup(self.db.close)
        self.db.executescript("""
            CREATE TABLE my_list_music_info (listId, id, name, singer, interval);
            CREATE TABLE my_list_music_info_order (listId, musicInfoId, "order");
            CREATE TABLE music_info_other_source (source_id, id);
            CREATE TABLE lyric (id, source, type, text);
            INSERT INTO my_list_music_info VALUES ('list', 'active', 'Test', 'Artist', '03:00');
            INSERT INTO my_list_music_info_order VALUES ('list', 'active', 0);
            INSERT INTO music_info_other_source VALUES ('active', 'other');
        """)
        (self.folder / "data.json").write_text(
            json.dumps({"playInfo": {"index": 0, "listId": "list"}}), encoding="utf-8"
        )

    def add_track(self, track_id, kind, text, source="raw"):
        self.db.execute("INSERT INTO lyric VALUES (?, ?, ?, ?)", (track_id, source, kind, text))

    def read(self, title="Test", artist="Artist", duration="180"):
        self.db.commit()
        output = io.StringIO()
        with (
            patch.dict(os.environ, {"APPDATA": self.appdata}),
            patch.object(sys, "argv", [str(SCRIPT), title, artist, duration]),
            redirect_stdout(output),
        ):
            runpy.run_path(str(SCRIPT), run_name="__main__")
        return json.loads(output.getvalue())

    def test_keep_both_formats_and_pair_auxiliary_tracks_by_id(self):
        self.add_track("active", "lyric", LINE)
        self.add_track("active", "lxlyric", "[00:01.00]<0,700>AB")
        self.add_track("active", "rlyric", "[00:01.00]ab")
        self.add_track("other", "lxlyric", base64.b64encode(TIMED.encode()).decode())
        translation = "[00:01.00]甲乙"
        self.add_track("other", "tlyric", base64.b64encode(translation.encode()).decode())
        self.add_track("other", "rlyric", "[00:01.00]edited", source="edited")
        self.add_track("unrelated", "lxlyric", "[00:01.00]unrelated")

        result = self.read()
        candidates = result.pop("candidates")
        self.assertEqual(result, candidates[0])
        self.assertEqual(candidates, [
            {"lyric": "[00:01.00]<0,700>AB", "romanization": "[00:01.00]ab", "translation": ""},
            {"lyric": LINE, "romanization": "[00:01.00]ab", "translation": ""},
            {"lyric": TIMED, "romanization": "", "translation": translation},
        ])

    def test_deduplicate_after_decoding_without_losing_distinct_auxiliary_tracks(self):
        self.add_track("active", "lyric", LINE)
        self.add_track("active", "lxlyric", base64.b64encode(LINE.encode()).decode())
        self.add_track("other", "lyric", LINE)
        self.add_track("other", "rlyric", "[00:01.00]ab")
        self.assertEqual([c["romanization"] for c in self.read()["candidates"]], ["", "[00:01.00]ab"])

    def test_same_title_does_not_link_other_recordings(self):
        self.db.execute("INSERT INTO my_list_music_info VALUES ('list', 'live', 'Test', 'Artist', '03:02')")
        self.db.execute("INSERT INTO music_info_other_source VALUES ('live', 'live-alt')")
        self.add_track("live", "lxlyric", TIMED)
        self.add_track("live-alt", "lyric", TIMED)
        self.add_track("active", "lyric", LINE)
        self.add_track("active", "lxlyric", TIMED, source="edited")
        self.assertEqual([c["lyric"] for c in self.read()["candidates"]], [LINE])

    def test_skip_invalid_or_oversized_rows_and_bound_result(self):
        self.add_track("active", "lxlyric", "invalid!")
        self.add_track("active", "lyric", LINE + "x" * 300_000)
        for index in range(20):
            track_id = f"linked-{index:02d}"
            self.db.execute("INSERT INTO music_info_other_source VALUES ('active', ?)", (track_id,))
            self.add_track(track_id, "lyric", f"{LINE}{index}")
        result = self.read()
        self.assertEqual(result["lyric"], LINE + "0")
        self.assertEqual(len(result["candidates"]), 12)

    def test_metadata_must_match_and_inactive_fallback_must_be_unambiguous(self):
        self.add_track("active", "lyric", LINE)
        empty = {"lyric": "", "romanization": "", "translation": "", "candidates": []}
        self.assertEqual(self.read(artist="Different"), empty)
        self.assertEqual(self.read(duration="200"), empty)
        self.assertEqual(self.read(title="Different"), empty)
        (self.folder / "data.json").unlink()
        self.assertEqual(self.read()["lyric"], LINE)
        self.db.execute("INSERT INTO my_list_music_info VALUES ('list', 'second', 'Test', 'Artist', '03:00')")
        self.assertEqual(self.read(), empty)


if __name__ == "__main__":
    unittest.main()
