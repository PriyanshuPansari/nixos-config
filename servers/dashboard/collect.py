"""Writes what the dashboard on hope's screen shows, as one JavaScript file.

    collect.py --digest digest.py --hub DB --fiction DB --backups DIR --out FILE
               [--service UNIT[,UNIT]=NAME]...

Counts come from the weekly digest's own code, so the screen and the Saturday message agree.
Anyone in the room can read the screen: fanfiction appears as counts only, never as titles,
and notes and handwriting are never read. Databases are opened read-only.
"""

import argparse
import importlib.util
import json
import shutil
import sqlite3
import subprocess
import sys
import time
from datetime import UTC, datetime, timedelta
from pathlib import Path

DISK_FULL = 90  # percent, as in alerts.nix
BACKUP_LATE = 27 * 3600  # nightly at 03:30


def read_only(path, sql):
    """Rows of a query on a live database, without being able to write a byte next to it.

    While its app runs, the -wal and -shm files exist and a read-only open works. With the app
    stopped they are gone and SQLite would have to create them: then nobody is writing and
    the file is complete, so read it as immutable.
    """
    def run(option):
        con = sqlite3.connect(f"file:{path}?{option}", uri=True, timeout=5)
        con.row_factory = sqlite3.Row
        try:
            return con.execute(sql).fetchall()
        finally:
            con.close()

    try:
        return run("mode=ro")
    except sqlite3.OperationalError:
        if Path(f"{path}-wal").exists():
            raise
        return run("immutable=1")


def load_digest(path):
    spec = importlib.util.spec_from_file_location("digest", path)
    digest = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(digest)
    digest.rows = read_only  # it normally works on copies; this reads the live files
    return digest


def now_reading(hub, limit=6):
    """Books and papers in progress, last read first. web_fiction is left out on purpose."""
    out = []
    for r in read_only(
        hub,
        """SELECT i.id, i.title, p.unit, p.value, p.total, max(p.at) AS last,
                  (SELECT group_concat(name, ', ') FROM
                     (SELECT c.name FROM item_creator ic JOIN creator c ON c.id = ic.creator_id
                      WHERE ic.item_id = i.id AND ic.role = 'author' ORDER BY ic.position LIMIT 3)
                  ) AS authors
           FROM item i JOIN state s ON s.item_id = i.id LEFT JOIN progress p ON p.item_id = i.id
           WHERE i.kind IN ('book', 'paper') AND s.status = 'in_progress'
             AND i.deleted_at IS NULL AND i.merged_into IS NULL
           GROUP BY i.id ORDER BY last IS NULL, last DESC, s.updated_at DESC""",
    )[:limit]:
        percent = None
        if r["value"] is not None:
            if r["unit"] == "percent":
                percent = r["value"]
            elif r["total"]:
                percent = 100 * r["value"] / r["total"]
        out.append({
            "title": r["title"],
            "by": r["authors"] or "",
            "percent": None if percent is None else max(0, min(100, round(percent))),
        })
    return out


def reading(digest, hub, fiction, now):
    """(what to show, problems). New means the last seven days."""
    d = digest.build(hub, fiction, now - timedelta(days=7))
    stories = sum(1 for s in d.stories if s.unread)

    def new(n):
        return f"{n} new this week" if n else ""

    counts = [
        {"n": d.unread_chapters, "label": "unread chapters" if d.unread_chapters != 1 else "unread chapter",
         "note": ", ".join(filter(None, [
             f"in {digest.plural(stories, 'story', 'stories')}" if stories else "",
             new(sum(s.new for s in d.stories))]))},
        {"n": len(d.articles), "label": "unread articles" if len(d.articles) != 1 else "unread article",
         "note": new(sum(a.new for a in d.articles))},
        {"n": len(d.papers), "label": "papers waiting" if len(d.papers) != 1 else "paper waiting",
         "note": new(sum(p.new for p in d.papers))},
    ]
    return {"now": now_reading(hub), "counts": counts}, [p[0].upper() + p[1:] for p in d.problems]


def todo(hub, limit=8):
    """Open to-dos from the hub's dashboard_todo view, which leaves out private ones.
    None (no card) until the hub has that view."""
    if not read_only(hub, "SELECT 1 FROM sqlite_master WHERE name = 'dashboard_todo'"):
        return None
    items = [r["text"] for r in read_only(hub, "SELECT text FROM dashboard_todo ORDER BY position")]
    return {"items": items[:limit], "total": len(items)}


def systemctl(*args):
    return subprocess.run(["systemctl", *args], capture_output=True, text=True, timeout=20).stdout


def services(specs):
    out = []
    for spec in specs:
        units, name = spec.split("=", 1)
        states = systemctl("is-active", *units.split(",")).split()
        out.append({"name": name, "ok": bool(states) and all(s == "active" for s in states)})
    return out


def server(backups, now):
    """(facts, alerts)"""
    facts, alerts = [], []
    disk = shutil.disk_usage("/")
    used = round(100 * disk.used / (disk.used + disk.free))
    facts.append(f"Disk {used}% used, {disk.free // 10**9} GB free")
    if used >= DISK_FULL:
        alerts.append({"level": "bad", "text": "Disk nearly full"})

    # "Nightly copy", not "backup": it is on the same disk (snapshots.nix).
    last = max((f.stat().st_mtime for f in Path(backups).glob("consume-2*.db")), default=None)
    if last is None or now.timestamp() - last > BACKUP_LATE:
        alerts.append({"level": "bad", "text": "Last night's copy is missing"})
    else:
        facts.append(f"Nightly copy made {datetime.fromtimestamp(last):%a %H:%M}")

    up = float(Path("/proc/uptime").read_text().split()[0])
    facts.append(f"Up {int(up // 86400)} days" if up >= 2 * 86400 else f"Up {int(up // 3600)} hours")
    failed = [line.split()[0] for line in systemctl("--failed", "--no-legend", "--plain").splitlines() if line]
    alerts += [{"level": "bad", "text": f"{u.removesuffix('.service')} failed"} for u in failed[:3]]
    if len(failed) > 3:
        alerts.append({"level": "bad", "text": f"{len(failed) - 3} more failed"})
    return facts, alerts


def main(argv=None):
    p = argparse.ArgumentParser()
    for name in ("digest", "hub", "fiction", "backups", "out"):
        p.add_argument(f"--{name}", required=True)
    p.add_argument("--service", action="append", default=[])
    a = p.parse_args(argv)

    now = datetime.now(UTC)
    facts, alerts = server(a.backups, now)
    data = {"at": int(time.time()), "services": services(a.service), "facts": facts, "alerts": alerts}
    try:
        data["reading"], problems = reading(load_digest(a.digest), a.hub, a.fiction, now)
        alerts += [{"level": "warn", "text": t} for t in problems]
        data["todo"] = todo(a.hub)
    except (sqlite3.Error, OSError) as e:  # the server half is still worth showing
        print(f"<4>reading list: {e}", file=sys.stderr)  # <4>: a warning, or LogLevelMax hides it
        data.setdefault("reading", None)

    out = Path(a.out)
    tmp = out.with_suffix(".new")
    tmp.write_text(f"hope({json.dumps(data)});\n", encoding="utf-8")
    tmp.replace(out)


if __name__ == "__main__":
    main()
