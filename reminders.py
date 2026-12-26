"""Track only the native timers that Tibo Track successfully created."""
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from tempfile import NamedTemporaryFile

TIMER = re.compile(r"omarchy-reminder-([1-9][0-9]{0,5})m-([0-9]{10})\.timer")
MINUTE = 60_000
MAX_RECORDS = 128


def native(*args):
    return subprocess.run(["omarchy-reminder", *args], check=True, timeout=10,
                          capture_output=True, text=True).stdout


def pending():
    raw = native("show", "--json")
    if len(raw) > 1024 * 1024:
        raise ValueError("Oversized reminder list")
    rows = json.loads(raw)["reminders"]
    if not isinstance(rows, list) or len(rows) > 2048:
        raise ValueError("Invalid reminder list")
    return {row["timer"]: row for row in rows if isinstance(row, dict)
            and isinstance(row.get("timer"), str) and TIMER.fullmatch(row["timer"])
            and type(row.get("at")) is int and isinstance(row.get("message"), str)}


def read_records(path):
    if not path.exists():
        return {}
    if path.stat().st_size > 256 * 1024:
        raise ValueError("Oversized reminder file")
    records = json.loads(path.read_text())
    if not isinstance(records, dict) or len(records) > MAX_RECORDS:
        raise ValueError("Invalid reminder file")
    return records


def save_records(path, records):
    with NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as tmp:
        json.dump(records, tmp, ensure_ascii=False)
    os.replace(tmp.name, path)


def owned(records, active):
    # Never adopt an existing reminder based only on its text or its due time.
    result = {}
    for timer, record in records.items():
        row = active.get(timer)
        if not row or not isinstance(record, dict) or not TIMER.fullmatch(timer):
            continue
        deadline, lead = record.get("deadline"), record.get("lead")
        if (type(deadline) is int and type(lead) is int and 0 <= lead <= 999999
                and record.get("message") and row["message"] == record["message"]
                and row["at"] == record.get("at")):
            result[timer] = record
    return result


def add(records, active, deadline, lead, message):
    if any(r["deadline"] == deadline and r["lead"] == lead for r in records.values()):
        return
    if (len(records) >= MAX_RECORDS or not 0 <= lead <= 999999
            or not 0 < len(message) <= 200 or any(ch in message for ch in "<>&\r\n")):
        raise ValueError("Invalid reminder")
    started = time.time()
    delay = deadline - int(started * 1000) - lead * MINUTE
    if not MINUTE <= delay <= 368 * 1440 * MINUTE:
        raise ValueError("Invalid reminder time")
    # The native API takes whole minutes. Never ring before the requested time.
    minutes = (delay + MINUTE - 1) // MINUTE
    if f"omarchy-reminder-{minutes}m-{int(started)}.timer" in active:
        raise ValueError("Native timer name already in use")
    native(str(minutes), message)
    finished = int(time.time())
    new = pending()
    candidates = [timer for timer, row in new.items() if timer not in active
                  and row["message"] == message
                  and (match := TIMER.fullmatch(timer)) and int(match[1]) == minutes
                  and int(started) <= int(match[2]) <= finished]
    if len(candidates) != 1:
        raise ValueError("Could not identify the new timer")
    timer = candidates[0]
    records[timer] = dict(deadline=deadline, lead=lead, at=new[timer]["at"], message=message)


def cancel(records, timer):
    # Omarchy's 'clear' cancels everyone's reminders. Stop only a single,
    # freshly verified timer from our own receipt file, never a service or glob.
    if not TIMER.fullmatch(timer) or timer not in records:
        raise ValueError("Unknown reminder")
    subprocess.run(["systemctl", "--user", "stop", "--", timer], check=True, timeout=5,
                   capture_output=True)
    del records[timer]
    subprocess.run(["omarchy-shell", "-q", "omarchy.indicators", "refresh"],
                   timeout=5, capture_output=True)


def run(directory, action, *args):
    directory.mkdir(mode=0o700, exist_ok=True)
    path = directory / "reminders.json"
    # Bars on different monitors share one list and one check-and-create lock.
    with (directory / "reminders.lock").open("a+b") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        previous = read_records(path)
        active = pending() if previous or action == "add" else {}
        records = owned(previous, active)
        if action == "add":
            deadline, lead, message = args
            add(records, active, int(deadline), int(lead), message)
        elif action == "cancel":
            cancel(records, *args)
        elif action != "list":
            raise ValueError("Unknown action")
        if previous != records:
            save_records(path, records)
        return sorted([dict(timer=timer, deadline=r["deadline"], lead=r["lead"], at=r["at"] * 1000)
                       for timer, r in records.items()], key=lambda item: item["at"])


if __name__ == "__main__":
    try:
        print(json.dumps(run(Path(os.environ["XDG_RUNTIME_DIR"]) / "yamz8.tibo-track", *sys.argv[1:])))
    except (OSError, KeyError, TypeError, ValueError, RecursionError, subprocess.SubprocessError):
        sys.exit(1)
