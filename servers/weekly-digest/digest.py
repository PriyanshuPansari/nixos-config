"""Weekly "what's new": new fanfiction chapters, unread articles, papers waiting.

    digest.py --hub DB --fiction DB --out DIR --state FILE --hub-url U --fiction-url U
              --readeck-url U --page-url U --ntfy PROGRAM [--test] [--dry-run]

Reads copies of the two databases (see weekly-digest.nix), writes the full list with titles
to DIR/index.html, and sends a message holding counts only: ntfy.sh is a public server, so
titles stay on hope. The window runs from the last message sent, so a missed week is not lost.
--test labels the message and leaves the window alone; --dry-run prints instead of sending.
"""

import argparse
import html
import json
import sqlite3
import subprocess
import sys
from collections import namedtuple
from datetime import UTC, datetime, timedelta, timezone
from pathlib import Path

IST = timezone(timedelta(hours=5, minutes=30))
WEEK = timedelta(days=7)
MAX_WINDOW = timedelta(days=31)
# A chapter found this week but published long before it is backlog, not news (a story just
# added, or a source that listed old chapters late).
LATE = timedelta(days=7)

Story = namedtuple("Story", "id title new unread")
Entry = namedtuple("Entry", "ref title new")
Digest = namedtuple("Digest", "since stories unread_chapters articles papers problems")


def when(value):
    """A UTC datetime from either app's text format; None for NULL."""
    if not value:
        return None
    dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
    return dt.replace(tzinfo=UTC) if dt.tzinfo is None else dt.astimezone(UTC)


def rows(path, sql):
    con = sqlite3.connect(path)
    con.row_factory = sqlite3.Row
    try:
        return con.execute(sql).fetchall()
    finally:
        con.close()


def is_new_chapter(row, since):
    found, published, tracked = (when(row[k]) for k in ("discovered_at", "published_at", "tracked"))
    if found < since:
        return False
    if published is None:
        # No date: chapters that came with the story when it was added are not news.
        return found > tracked + timedelta(hours=1)
    return published >= since - LATE


def fiction(path, since):
    """(stories with unread chapters, stories that could not update).

    Unread follows fiction-tracker's own rule: a shelved story counts only the chapters found
    after it was shelved.
    """
    found = {}
    for r in rows(
        path,
        """SELECT s.id, s.title, s.library_status, s.shelved_at, s.created_at AS tracked,
                  c.discovered_at, c.published_at
           FROM stories s JOIN chapters c ON c.story_id = s.id WHERE NOT c.is_read""",
    ):
        if (r["library_status"] or "active") != "active":
            shelved = when(r["shelved_at"])
            if shelved is None or when(r["discovered_at"]) <= shelved:
                continue
        story = found.get(r["id"], Story(r["id"], r["title"], 0, 0))
        found[r["id"]] = story._replace(
            new=story.new + is_new_chapter(r, since), unread=story.unread + 1
        )
    failing = rows(path, "SELECT count(*) FROM stories WHERE status IN ('error', 'auth_required')")
    return sorted(found.values(), key=lambda s: (-s.new, s.title.lower())), failing[0][0]


def articles(path, since):
    """Unread Readeck articles, from the hub's copy of Readeck's list."""
    out = []
    for r in rows(
        path,
        """SELECT l.spoke_ref, l.spoke_state, l.created_at, i.title, s.status
           FROM source_link l JOIN item i ON i.id = l.item_id LEFT JOIN state s ON s.item_id = i.id
           WHERE l.spoke = 'readeck' AND coalesce(l.native_status, 'active') = 'active'
             AND i.deleted_at IS NULL AND i.merged_into IS NULL
           ORDER BY l.created_at DESC""",
    ):
        progress = json.loads(r["spoke_state"] or "{}").get("read_progress") or 0
        if progress < 100 and r["status"] not in ("done", "dropped", "reference"):
            out.append(Entry(r["spoke_ref"], r["title"], when(r["created_at"]) >= since))
    return out


def papers(path, since):
    """Papers not started yet."""
    return [
        Entry(r["id"], r["title"], when(r["created_at"]) >= since)
        for r in rows(
            path,
            """SELECT i.id, i.title, i.created_at FROM item i JOIN state s ON s.item_id = i.id
               WHERE i.kind = 'paper' AND s.status IN ('inbox', 'queued')
                 AND i.deleted_at IS NULL AND i.merged_into IS NULL
               ORDER BY i.created_at DESC""",
        )
    ]


def build(hub, tracker, since):
    stories, failing = fiction(tracker, since)
    problems = []
    if failing:
        problems.append(f"{plural(failing, 'story', 'stories')} couldn't check for chapters")
    health = {r["spoke"]: r["health"] for r in rows(hub, "SELECT spoke, health FROM spoke_cursor")}
    if health.get("readeck") != "ok":
        problems.append("the article list may be out of date")
    unread = sum(s.unread for s in stories)
    return Digest(since, stories, unread, articles(hub, since), papers(hub, since), problems)


def plural(n, one, many=None):
    return f"{n} {one if n == 1 else many or one + 's'}"


def message(d, test=False):
    """(title, body): counts only, never a story, article or paper title."""
    updated = [s for s in d.stories if s.new]
    chapters = sum(s.new for s in updated)
    new_articles, new_papers = (sum(e.new for e in group) for group in (d.articles, d.papers))
    if chapters or new_articles or new_papers:
        title = "hope: what's new this week"
        lines = [
            f"{plural(chapters, 'new chapter')} in {plural(len(updated), 'story', 'stories')}"
            if chapters else "No new chapters",
            plural(len(d.articles), "unread article") + (f" ({new_articles} new)" if new_articles else ""),
            plural(len(d.papers), "paper") + " waiting" + (f" ({new_papers} new)" if new_papers else ""),
        ]
    else:
        title = "hope: a quiet week, nothing new"
        lines = [
            f"Still waiting: {plural(d.unread_chapters, 'unread chapter')}, "
            f"{plural(len(d.articles), 'article')}, {plural(len(d.papers), 'paper')}."
        ]
    lines += [f"Note: {p}." for p in d.problems]
    lines.append("Tap for the list.")
    return ("TEST - " if test else "") + title, "\n".join(lines)


def page(d, now, hub_url, fiction_url, readeck_url):
    def section(name, count, entries, empty):
        items = "".join(
            f'<li><a href="{html.escape(url)}">{html.escape(title)}</a>'
            f"{f' <b>{html.escape(note)}</b>' if note else ''}</li>\n"
            for url, title, note in entries
        )
        return f"<h2>{name} <small>{count}</small></h2>\n" + (
            f"<ul>\n{items}</ul>\n" if items else f"<p>{empty}</p>\n"
        )

    updated = [s for s in d.stories if s.new]
    body = section(
        "New chapters",
        sum(s.new for s in updated),
        [(f"{fiction_url}/stories/{s.id}", s.title, f"{s.new} new, {s.unread} unread") for s in updated],
        f"None this week. {plural(d.unread_chapters, 'older chapter')} unread.",
    )
    body += section(
        "Unread articles",
        len(d.articles),
        [(f"{readeck_url}/bookmarks/{a.ref}", a.title, "new" if a.new else "") for a in d.articles],
        "None.",
    )
    body += section(
        "Papers waiting",
        len(d.papers),
        [(f"{hub_url}/items/{p.ref}", p.title, "new" if p.new else "")
         for p in sorted(d.papers, key=lambda p: not p.new)],
        "None.",
    )
    notes = "".join(f"<p><b>Note:</b> {html.escape(p)}.</p>\n" for p in d.problems)
    span = f"{d.since.astimezone(IST):%a %d %b} to {now.astimezone(IST):%a %d %b %Y, %H:%M}"
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark"><title>What's new</title>
<style>
body {{ font: 1rem/1.5 system-ui, sans-serif; max-width: 42rem; margin: 0 auto; padding: 1rem; }}
ul {{ padding: 0; list-style: none; }} li {{ padding: .5rem 0; border-bottom: 1px solid #8884; }}
small, .span {{ opacity: .7; font-weight: normal; }} b {{ font-size: .85rem; }}
</style></head><body>
<h1>What's new</h1>
<p class="span">{span}</p>
{notes}{body}</body></html>
"""


def window_start(state, now):
    """The last message sent, at most MAX_WINDOW ago; a week ago the first time."""
    try:
        last = when(state.read_text().strip())
    except FileNotFoundError:
        last = None
    if last is None or last > now:
        return now - WEEK
    return max(last, now - MAX_WINDOW)


def main(argv=None):
    p = argparse.ArgumentParser()
    for name in ("hub", "fiction", "out", "state", "hub-url", "fiction-url", "readeck-url",
                 "page-url", "ntfy"):
        p.add_argument(f"--{name}", required=True)
    p.add_argument("--test", action="store_true")
    p.add_argument("--dry-run", action="store_true")
    a = p.parse_args(argv)

    now = datetime.now(UTC)
    state = Path(a.state)
    d = build(a.hub, a.fiction, window_start(state, now))
    text = page(d, now, a.hub_url, a.fiction_url, a.readeck_url)
    out = Path(a.out)
    (out / "index.html.new").write_text(text, encoding="utf-8")
    (out / "index.html.new").replace(out / "index.html")

    title, body = message(d, a.test)
    print(f"{title}\n{body}")
    if a.dry_run:
        return 0
    subprocess.run([a.ntfy, title, body, "ok", a.page_url], check=True)
    if not a.test:
        state.write_text(now.isoformat())
    return 0


if __name__ == "__main__":
    sys.exit(main())
