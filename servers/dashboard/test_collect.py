"""python3 -m unittest, run at build time by dashboard.nix. Schemas are trimmed copies."""

import sqlite3
import tempfile
import unittest
from datetime import UTC, datetime, timedelta
from pathlib import Path

import collect

NOW = datetime(2026, 12, 26, 4, 30, tzinfo=UTC)


def ago(days, fmt="%Y-%m-%dT%H:%M:%S.%fZ"):
    return (NOW - timedelta(days=days)).strftime(fmt)


class Reading(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.hub, self.fic = Path(tmp.name, "hub.db"), Path(tmp.name, "fic.db")
        self.sql(self.hub, """
            CREATE TABLE item (id, kind, title, created_at, deleted_at, merged_into);
            CREATE TABLE state (item_id, status, updated_at);
            CREATE TABLE progress (item_id, source_key, unit, value, total, at);
            CREATE TABLE creator (id, name);
            CREATE TABLE item_creator (item_id, creator_id, role, position);
            CREATE TABLE source_link (item_id, spoke, spoke_ref, native_status, spoke_state, created_at);
            CREATE TABLE spoke_cursor (spoke, health);
            INSERT INTO spoke_cursor VALUES ('readeck', 'ok');
            INSERT INTO creator VALUES (1, 'Ada'), (2, 'Bo');""")
        self.sql(self.fic, """
            CREATE TABLE stories (id, title, status, library_status, shelved_at, created_at);
            CREATE TABLE chapters (story_id, is_read, discovered_at, published_at);""")

    def sql(self, path, script, *args):
        con = sqlite3.connect(path)
        con.execute(script, args) if args else con.executescript(script)
        con.commit()
        con.close()

    def item(self, id, kind, status, *progress, deleted=None):
        self.sql(self.hub, "INSERT INTO item VALUES (?, ?, ?, ?, ?, NULL)", id, kind, f"T{id}", ago(30), deleted)
        self.sql(self.hub, "INSERT INTO state VALUES (?, ?, ?)", id, status, ago(30))
        for n, (unit, value, total, days) in enumerate(progress):
            self.sql(self.hub, "INSERT INTO progress VALUES (?, ?, ?, ?, ?, ?)", id, n, unit, value, total, ago(days))

    def test_now(self):
        self.item(1, "book", "in_progress", ("percent", 10.0, 100, 9), ("percent", 41.6, 100, 2))
        self.item(2, "paper", "in_progress", ("page", 3, 12, 1))
        self.item(3, "book", "in_progress")
        self.item(4, "web_fiction", "in_progress", ("percent", 50, 100, 0))
        self.item(5, "book", "done", ("percent", 100, 100, 0))
        self.item(6, "book", "in_progress", ("percent", 5, 100, 0), deleted=ago(0))
        self.sql(self.hub, "INSERT INTO item_creator VALUES (1, 2, 'author', 1), (1, 1, 'author', 0);")
        self.assertEqual(
            [(b["title"], b["by"], b["percent"]) for b in collect.now_reading(self.hub)],
            [("T2", "", 25), ("T1", "Ada, Bo", 42), ("T3", "", None)],
        )

    def test_todo(self):
        self.assertIsNone(collect.todo(self.hub))
        self.sql(self.hub, """
            CREATE TABLE t (text, position, done, private);
            INSERT INTO t VALUES ('b', 2, 0, 0), ('a', 1, 0, 0), ('hidden', 0, 0, 1), ('old', 0, 1, 0);
            CREATE VIEW dashboard_todo AS SELECT text, position FROM t WHERE NOT done AND NOT private;""")
        self.assertEqual(collect.todo(self.hub, limit=1), {"items": ["a"], "total": 2})

    def test_counts_never_name_a_story(self):
        self.item(1, "paper", "inbox")
        self.sql(self.fic, "INSERT INTO stories VALUES (1, 'Secret', 'error', 'active', NULL, ?)", ago(90))
        for days in (1, 40):
            self.sql(self.fic, "INSERT INTO chapters VALUES (1, 0, ?, ?)", ago(days), ago(days))
        shown, problems = collect.reading(collect.load_digest("digest.py"), self.hub, self.fic, NOW)
        self.assertEqual([(c["n"], c["label"], c["note"]) for c in shown["counts"]], [
            (2, "unread chapters", "in 1 story, 1 new this week"),
            (0, "unread articles", ""),
            (1, "paper waiting", ""),
        ])
        self.assertEqual(problems, ["1 story couldn't check for chapters"])
        self.assertNotIn("Secret", repr((shown, problems)))


if __name__ == "__main__":
    unittest.main()
