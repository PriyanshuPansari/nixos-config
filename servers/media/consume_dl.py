"""consume-dl: runs the jobs in the spool and is the only writer of the YouTube folder.

A job is ``queue/<id>.json``: {"action": "save", "url": ...} (optional "audio": true) or
{"action": "delete" | "keep", "video": "<11 character id>"}. Its answer is ``done/<id>.json``
with "ok" and either the file's details or "error". The hub writes jobs, and so does
``save-video``; neither runs yt-dlp itself.
"""

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
from xml.sax.saxutils import escape

SPOOL = Path(os.environ.get("CONSUME_DL_SPOOL", "/var/spool/consume-dl"))
MEDIA = Path(os.environ.get("CONSUME_DL_MEDIA", "/srv/media/youtube"))
MAX_BYTES = int(os.environ.get("CONSUME_DL_MAX_GB", "300")) * 10**9
HOST_FREE = int(os.environ.get("CONSUME_DL_HOST_FREE_GB", "100")) * 10**9
MEDIA_FREE = 5 * 10**9
YTDLP = os.environ.get("CONSUME_DL_YTDLP", "yt-dlp")
VIDEO_ID = re.compile(r"[A-Za-z0-9_-]{11}")
JOB_ID = re.compile(r"[A-Za-z0-9_-]{1,64}")
HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"}
SAVED = (".mp4", ".m4a")


class JobError(Exception):
    """Goes back to whoever asked, in plain words."""


def video_id(url: str) -> str:
    """The id of a YouTube address. The address itself is never handed to yt-dlp."""
    parts = urlsplit(str(url).strip())
    host, path = (parts.hostname or "").lower(), parts.path.strip("/").split("/")
    found = ""
    if parts.scheme in ("http", "https"):
        if host == "youtu.be":
            found = path[0]
        elif host in HOSTS and path[0] == "watch":
            found = parse_qs(parts.query).get("v", [""])[0]
        elif host in HOSTS and len(path) > 1 and path[0] in ("shorts", "live", "embed"):
            found = path[1]
    if not VIDEO_ID.fullmatch(found):
        raise JobError("That is not the address of one YouTube video.")
    return found


def files_of(video: str) -> list[Path]:
    """Every file of a saved video, sidecars included."""
    mark = f"[{video}]"
    return [
        p for top in ("cache", "keep") for p in (MEDIA / top).glob("*/*")
        if mark in p.name and p.is_file() and not p.is_symlink()
    ]


def saved_file(video: str, audio: bool = False) -> Path | None:
    kinds = (".m4a",) if audio else (".mp4",)
    return next((p for p in files_of(video) if p.suffix in kinds), None)


def used() -> int:
    total = 0
    for folder, _, names in os.walk(MEDIA):
        for name in names:
            total += os.lstat(os.path.join(folder, name)).st_blocks * 512
    return total


def check_space() -> None:
    if shutil.disk_usage("/").free < HOST_FREE:
        raise JobError("hope's disk is too full to save more videos.")
    if used() >= MAX_BYTES or shutil.disk_usage(MEDIA).free < MEDIA_FREE:
        raise JobError("The space for videos is used up. Delete some first.")


def command(video: str, audio: bool) -> list[str]:
    if audio:
        what = ["-f", "ba[ext=m4a]/ba", "-x", "--audio-format", "m4a"]
    else:
        # H.264 + AAC in MP4 plays as it is on every phone, so hope converts nothing.
        # YouTube has it up to 1080p; 720p is the plan's limit.
        what = [
            "-f", "bv*[height<=720]+ba/b[height<=720]", "-S", "res:720,vcodec:h264,acodec:aac",
            "--merge-output-format", "mp4", "--remux-video", "mp4",
            "--write-subs", "--write-auto-subs", "--sub-langs", "en", "--convert-subs", "srt",
        ]
    return [
        YTDLP, "--ignore-config", "--no-playlist", "--no-progress", "--no-cache-dir", *what,
        "--sponsorblock-mark", "all", "--embed-metadata", "--embed-chapters",
        "--write-thumbnail", "--convert-thumbnails", "jpg", "--write-info-json",
        "--match-filter", "!is_live & !is_upcoming",
        "--sleep-requests", "1", "--limit-rate", "3M", "--retries", "5", "--socket-timeout", "30",
        "--max-filesize", "10G", "--no-mtime", "--no-simulate",
        "--paths", f"home:{MEDIA / '.incoming'}",
        "--output", "%(channel,uploader|Unknown channel).80B/%(title).120B [%(id)s].%(ext)s",
        "--windows-filenames", "--print", "after_move:filepath",
        "--", f"https://www.youtube.com/watch?v={video}",
    ]


def reason(stderr: str) -> str:
    """yt-dlp's last error line, without its colour codes and bug-report advice."""
    lines = [ln for ln in stderr.splitlines() if ln.startswith("ERROR:")]
    if not lines:
        return "YouTube did not give a file for this video."
    text = re.sub(r"\x1b\[[0-9;]*m", "", lines[-1][6:])
    return text.split("; please report this issue")[0].strip()[:500]


def nfo(info: dict) -> str:
    """Jellyfin's local metadata, so it asks no film database about a YouTube video."""
    day = str(info.get("upload_date") or "")
    date = f"{day[:4]}-{day[4:6]}-{day[6:8]}" if re.fullmatch(r"\d{8}", day) else ""
    clean = lambda v: escape(re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f]", "", str(v or "")))  # noqa: E731
    rows = [
        ("title", info.get("title")), ("plot", str(info.get("description") or "")[:5000]),
        ("studio", info.get("channel") or info.get("uploader")), ("premiered", date),
        ("year", date[:4]),
    ]
    body = "".join(f"  <{k}>{clean(v)}</{k}>\n" for k, v in rows if v)
    ident = f'  <uniqueid type="youtube" default="true">{clean(info.get("id"))}</uniqueid>\n'
    return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<movie>\n{body}{ident}  <lockdata>true</lockdata>\n</movie>\n'


def describe(path: Path, video: str) -> dict:
    info = {}
    try:
        info = json.loads(path.with_suffix(".info.json").read_text())
    except (OSError, ValueError):
        pass
    return {
        "video": video, "path": str(path), "size": path.stat().st_size,
        "title": info.get("title") or path.stem, "channel": info.get("channel"),
        "duration": info.get("duration"),
    }


def save(job: dict) -> dict:
    video, audio = video_id(job.get("url", "")), bool(job.get("audio"))
    have = saved_file(video, audio)
    if have is not None:
        return {**describe(have, video), "already": True}
    check_space()
    incoming = MEDIA / ".incoming"
    shutil.rmtree(incoming, ignore_errors=True)
    incoming.mkdir(mode=0o700)
    try:
        run = subprocess.run(command(video, audio), capture_output=True, text=True, timeout=3 * 3600)
    except subprocess.TimeoutExpired:
        raise JobError("The download took more than three hours, so it was stopped.") from None
    sys.stderr.write(run.stderr[-4000:])
    printed = [Path(ln) for ln in run.stdout.splitlines() if ln.strip()]
    # A missing subtitle makes yt-dlp report failure; the video itself is what counts.
    path = next((p for p in printed if p.suffix in SAVED and p.is_file() and incoming in p.parents), None)
    if path is None:
        raise JobError(reason(run.stderr))
    try:
        info = json.loads(path.with_suffix(".info.json").read_text())
    except (OSError, ValueError):
        info = {"id": video, "title": path.stem}
    path.with_suffix(".nfo").write_text(nfo(info))
    target = MEDIA / "cache" / path.parent.name
    target.mkdir(mode=0o2750, exist_ok=True)
    # The video goes last: Jellyfin then finds its title and picture already there.
    for part in sorted(path.parent.iterdir(), key=lambda p: p == path):
        os.chmod(part, 0o640)
        shutil.chown(part, group=MEDIA.stat().st_gid)
        os.replace(part, target / part.name)
    shutil.rmtree(incoming, ignore_errors=True)
    return describe(target / path.name, video)


def wanted(job: dict) -> tuple[str, list[Path]]:
    video = str(job.get("video") or "")
    if not VIDEO_ID.fullmatch(video):
        raise JobError("No such video.")
    return video, files_of(video)


def tidy(folders: set[Path]) -> None:
    for folder in folders:
        if not any(folder.iterdir()):
            folder.rmdir()


def delete(job: dict) -> dict:
    video, files = wanted(job)
    for path in files:
        path.unlink()
    tidy({p.parent for p in files})
    return {"video": video, "deleted": len(files)}


def keep(job: dict) -> dict:
    video, files = wanted(job)
    if not files:
        raise JobError("That video is not saved.")
    for path in files:
        target = MEDIA / "keep" / path.parent.name
        target.mkdir(mode=0o2750, exist_ok=True)
        os.replace(path, target / path.name)
    tidy({p.parent for p in files if p.parent.exists()})
    return {"video": video, "kept": True}


ACTIONS = {"save": save, "delete": delete, "keep": keep}


def run_job(path: Path) -> None:
    answer: dict = {"id": path.stem}
    try:
        try:
            job = json.loads(path.read_text())
            action = ACTIONS[job["action"]]
        except (OSError, ValueError, KeyError, TypeError):
            raise JobError("The job could not be read.") from None
        answer |= action(job) | {"ok": True}
    except JobError as exc:
        answer |= {"ok": False, "error": str(exc)}
    except Exception as exc:  # one bad job must not block the queue
        answer |= {"ok": False, "error": f"{type(exc).__name__}: {exc}"}
    part = SPOOL / "done" / f".{path.stem}.part"
    part.write_text(json.dumps(answer, ensure_ascii=False))
    os.chmod(part, 0o660)
    os.replace(part, SPOOL / "done" / path.name)
    path.unlink(missing_ok=True)
    print(f"{path.stem}: {'ok' if answer['ok'] else answer['error']}", flush=True)


def main() -> None:
    while True:
        jobs = sorted((SPOOL / "queue").glob("*.json"), key=lambda p: p.lstat().st_mtime)
        if not jobs:
            return
        if JOB_ID.fullmatch(jobs[0].stem) and jobs[0].is_file() and not jobs[0].is_symlink():
            run_job(jobs[0])
        else:
            jobs[0].unlink()


if __name__ == "__main__":
    main()
