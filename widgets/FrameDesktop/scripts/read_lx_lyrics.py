"""Find timed lyric candidates in LX Music's local cache."""

import base64
import json
import os
import re
import sqlite3
import sys
import unicodedata
from contextlib import closing
from pathlib import Path


MAX_CANDIDATES = 12
MAX_TRACK_CHARS = 256 * 1024


def normalize(value):
    return unicodedata.normalize("NFKC", value).strip().casefold()


def artists(value):
    return {normalize(part) for part in re.split(r"[/;&、]", value) if part.strip()}


def matches(song, title, artist, duration):
    if normalize(song["name"]) != normalize(title):
        return False
    if artist and song["singer"] and artists(artist).isdisjoint(artists(song["singer"])):
        return False
    try:
        minutes, seconds = map(int, (song["interval"] or "").split(":"))
    except ValueError:
        return True
    return not duration or abs(minutes * 60 + seconds - duration) <= 8


def active_song(db, folder):
    try:
        info = json.loads((folder / "data.json").read_text(encoding="utf-8-sig"))["playInfo"]
        index = int(info["index"])
        if index < 0:
            return None
        return db.execute(
            """
            SELECT m.id, m.name, m.singer, m.interval
            FROM my_list_music_info_order AS o
            JOIN my_list_music_info AS m ON m.id = o.musicInfoId AND m.listId = o.listId
            WHERE o.listId = ? ORDER BY o."order" LIMIT 1 OFFSET ?
            """,
            (info["listId"], index),
        ).fetchone()
    except (OSError, KeyError, TypeError, ValueError):
        return None


def timed_text(text):
    if not isinstance(text, str) or not text or len(text) > MAX_TRACK_CHARS:
        return ""
    stamp = r"(?m)^\s*\[\d+:\d+"
    if re.search(stamp, text):
        return text
    try:
        decoded = base64.b64decode(text, validate=True).decode("utf-8-sig")
    except ValueError:
        return ""
    return decoded if re.search(stamp, decoded) else ""


def timed_lyric(db, track_id):
    # The shared QML parser ranks timing quality. Keep both formats even
    # when the current track already has a usable line-synced lyric.
    rows = db.execute(
        """
        SELECT l.text, r.text AS romanization, t.text AS translation FROM lyric AS l
        LEFT JOIN lyric AS r ON r.id = l.id AND r.source = l.source AND r.type = 'rlyric'
        LEFT JOIN lyric AS t ON t.id = l.id AND t.source = l.source AND t.type = 'tlyric'
        WHERE l.source = 'raw' AND l.type IN ('lxlyric', 'lyric')
            AND (l.id = ? OR l.id IN (SELECT id FROM music_info_other_source WHERE source_id = ?))
        ORDER BY l.id != ?, l.type != 'lxlyric', l.id
        """,
        (track_id, track_id, track_id),
    )
    candidates = []
    for row in rows:
        text = timed_text(row["text"])
        if not text:
            continue
        candidate = {
            "lyric": text,
            "romanization": timed_text(row["romanization"]),
            "translation": timed_text(row["translation"]),
        }
        if candidate not in candidates:
            candidates.append(candidate)
            if len(candidates) == MAX_CANDIDATES:
                break
    return {**candidates[0], "candidates": candidates} if candidates else {}


def lookup(folder, title, artist, duration):
    path = folder / "lx.data.db"
    if not path.is_file():
        return {}
    with closing(sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True, timeout=1)) as db:
        db.row_factory = sqlite3.Row
        song = active_song(db, folder)
        if song and matches(song, title, artist, duration):
            lyric = timed_lyric(db, song["id"])
            if lyric:
                return lyric
        if artist:
            rows = db.execute(
                "SELECT DISTINCT id, name, singer, interval FROM my_list_music_info WHERE name = ? COLLATE NOCASE",
                (title,),
            )
            ids = {row["id"] for row in rows if matches(row, title, artist, duration)}
            if len(ids) == 1:
                return timed_lyric(db, ids.pop())
        return {}


if __name__ == "__main__":
    title, artist, duration = sys.argv[1:]
    folder = Path(os.environ["APPDATA"]) / "lx-music-desktop" / "LxDatas"
    try:
        lyric = lookup(folder, title, artist, float(duration))
    except (OSError, ValueError, sqlite3.Error):
        lyric = {}
    print(json.dumps(lyric or {"lyric": "", "romanization": "", "translation": "", "candidates": []}))
