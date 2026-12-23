"""python3 -m unittest, run at build time by weekly-digest.nix. Schemas are trimmed copies."""

import json
import sqlite3
import tempfile
import unittest
from datetime import UTC, datetime, timedelta
from pathlib import Path

import digest

NOW = datetime(2026, 12, 26, 4, 30, tzinfo=UTC)
SINCE = NOW - digest.WEEK
URLS = ("https://hub", "https://fic", "https://art")


def naive(days_ago):  # fiction-tracker's format
    return (NOW - timedelta(days=days_ago)).strftime("%Y-%m-%d %H:%M:%S.%f")


def zulu(days_ago):  # the hub's format
    return (NOW - timedelta(days=days_ago)).strftime("%Y-%m-%dT%H:%M:%S.%fZ")


class Digests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.hub, self.fic = self.dir / "hub.db", self.dir / "fic.db"
        self.sql(self.hub, """
            CREATE TABLE item (id, kind, title, created_at, deleted_at, merged_into);
            CREATE TABLE state (item_id, status);
            CREATE TABLE source_link (item_id, spoke, spoke_ref, native_status, spoke_state, created_at);
            CREATE TABLE spoke_cursor (spoke, health);
            INSERT INTO spoke_cursor VALUES ('readeck', 'ok');""")
        self.sql(self.fic, """
            CREATE TABLE stories (id, title, status, library_status, shelved_at, created_at);
            CREATE TABLE chapters (story_id, is_read, discovered_at, published_at);""")

    def sql(self, path, script):
        con = sqlite3.connect(path)
        con.executescript(script)
        con.close()

    def add(self, path, table, *row):
        con = sqlite3.connect(path)
        con.execute(f"INSERT INTO {table} VALUES ({','.join('?' * len(row))})", row)
        con.commit()
        con.close()

    def story(self, id, chapters, shelf="active", shelved=None, tracked=100, status="active"):
        self.add(self.fic, "stories", id, f"Secret {id}", status, shelf,
                 naive(shelved) if shelved is not None else None, naive(tracked))
        for read, found, published in chapters:
            self.add(self.fic, "chapters", id, read, naive(found),
                     naive(published) if published is not None else None)

    def item(self, id, kind="paper", status="inbox", age=30, deleted=None):
        self.add(self.hub, "item", id, kind, f"Secret {id}", zulu(age), deleted, None)
        self.add(self.hub, "state", id, status)

    def article(self, id, native="active", progress=0, age=30, status="inbox"):
        self.item(id, "article", status, age)
        self.add(self.hub, "source_link", id, "readeck", f"ref-{id}", native,
                 json.dumps({"read_progress": progress}), zulu(age))

    def build(self):
        return digest.build(self.hub, self.fic, SINCE)

    def test_chapters(self):
        self.story(1, [(0, 1, 1), (0, 2, None), (1, 1, 1), (0, 20, 20)])  # 2 new, 3 unread
        self.story(2, [(0, 1, 90), (0, 1, None)], tracked=1)  # just added: backlog only
        self.story(3, [(0, 50, 50), (0, 2, 2)], shelf="completed", shelved=10)  # 1 since shelved
        self.story(4, [(0, 1, 1)], shelf="hiatus")  # shelved, no date: hidden, as in the app
        d = self.build()
        self.assertEqual([(s.id, s.new, s.unread) for s in d.stories], [(1, 2, 3), (3, 1, 1), (2, 0, 2)])
        title, body = digest.message(d)
        self.assertIn("3 new chapters in 2 stories", body)

    def test_articles_and_papers(self):
        self.article("a", age=1)
        self.article("half", progress=40)
        self.article("read", progress=100)
        self.article("gone", native="archived")
        self.article("done", status="done")
        self.item("p1", age=1)
        self.item("p2", status="queued")
        self.item("p3", status="in_progress")
        self.item("p4", deleted=zulu(1))
        self.item("b", kind="book")
        d = self.build()
        self.assertEqual([(a.ref, a.new) for a in d.articles], [("ref-a", True), ("ref-half", False)])
        self.assertEqual([p.ref for p in d.papers], ["p1", "p2"])
        _, body = digest.message(d)
        self.assertIn("No new chapters\n2 unread articles (1 new)\n2 papers waiting (1 new)", body)

    def test_message_has_no_titles_but_page_does(self):
        self.story(1, [(0, 1, 1)])
        self.article("a", age=1)
        self.item("p", age=1)
        self.add(self.hub, "item", "x", "paper", "<script>x</script>", zulu(1), None, None)
        self.add(self.hub, "state", "x", "inbox")
        d = self.build()
        title, body = digest.message(d, test=True)
        self.assertTrue(title.startswith("TEST - "))
        self.assertNotIn("Secret", title + body)
        self.assertNotIn("script", title + body)
        text = digest.page(d, NOW, *URLS)
        for part in ("Secret 1", "https://fic/stories/1", "https://art/bookmarks/ref-a", "https://hub/items/p"):
            self.assertIn(part, text)
        self.assertNotIn("<script>", text)

    def test_quiet_week(self):
        self.story(1, [(0, 30, 30)])
        self.item("p")
        title, body = digest.message(self.build())
        self.assertIn("quiet week", title)
        self.assertIn("1 unread chapter, 0 articles, 1 paper.", body)
        self.assertNotIn("Note", body)

    def test_problems_are_noted(self):
        self.story(1, [], status="auth_required")
        self.sql(self.hub, "UPDATE spoke_cursor SET health = 'error'")
        _, body = digest.message(self.build())
        self.assertIn("1 story couldn't check", body)
        self.assertIn("out of date", body)

    def test_window(self):
        state = self.dir / "state"
        self.assertEqual(digest.window_start(state, NOW), SINCE)
        for days, expected in ((14, 14), (90, 31)):
            state.write_text((NOW - timedelta(days=days)).isoformat())
            self.assertEqual(digest.window_start(state, NOW), NOW - timedelta(days=expected))

    def test_main_sends_and_moves_the_window_only_when_real(self):
        self.story(1, [(0, 1, 1)])
        sent, sender, state = self.dir / "sent", self.dir / "ntfy", self.dir / "state"
        sender.write_text(f'#!/bin/sh\nprintf "%s|" "$@" >> {sent}\n')
        sender.chmod(0o755)
        args = ["--hub", self.hub, "--fiction", self.fic, "--out", self.dir, "--state", state,
                "--hub-url", URLS[0], "--fiction-url", URLS[1], "--readeck-url", URLS[2],
                "--page-url", "https://page", "--ntfy", sender]
        args = [str(a) for a in args]
        digest.main([*args, "--dry-run"])
        self.assertFalse(sent.exists() or state.exists())
        self.assertTrue((self.dir / "index.html").exists())
        digest.main([*args, "--test"])
        self.assertIn("|ok|https://page|", sent.read_text())
        self.assertFalse(state.exists())
        digest.main(args)
        self.assertTrue(state.exists())


if __name__ == "__main__":
    unittest.main()
