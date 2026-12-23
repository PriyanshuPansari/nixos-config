"""save-video URL [--audio]: ask consume-dl to save a YouTube video, and wait for it."""

import json
import os
import sys
import time
import uuid
from pathlib import Path

SPOOL = Path(os.environ.get("CONSUME_DL_SPOOL", "/var/spool/consume-dl"))


def main() -> int:
    args = [a for a in sys.argv[1:] if a != "--audio"]
    if len(args) != 1 or args[0].startswith("-"):
        print("usage: save-video URL [--audio]", file=sys.stderr)
        return 2
    name = f"cli-{uuid.uuid4().hex}"
    part = SPOOL / "queue" / f".{name}.part"
    part.write_text(json.dumps({"action": "save", "url": args[0], "audio": "--audio" in sys.argv}))
    os.chmod(part, 0o660)
    os.replace(part, SPOOL / "queue" / f"{name}.json")
    print("Saving. You can close this; it carries on by itself.", flush=True)
    done = SPOOL / "done" / f"{name}.json"
    try:
        while not done.exists():
            time.sleep(1)
    except KeyboardInterrupt:
        return 0
    answer = json.loads(done.read_text())
    if not answer["ok"]:
        print(f"Not saved: {answer['error']}")
        return 1
    print(f"{'Already saved' if answer.get('already') else 'Saved'}: {answer['title']} ({answer['size'] / 1e6:.0f} MB)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
