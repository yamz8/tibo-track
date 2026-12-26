"""Read the CodexReset schedule and explicit deadlines in Tibo's posts."""
import fcntl
import json
import os
from datetime import UTC, date, datetime, time, timedelta
from pathlib import Path
import re
import subprocess
import sys
from tempfile import NamedTemporaryFile
from zoneinfo import ZoneInfo

FEED = "https://codexreset.ai/api/v1/resets.json"
SIGNALS = "https://codexreset.ai/api/v1/signals.json"
LIMIT = 512 * 1024
CACHE_LIMIT = 128 * 1024
SCOPES = ("all", "paid", "affected", "Plus+Pro", "Business", "Plus+Pro+Business", "Go+Plus+Pro+Business")
CLOCK_SKEW = timedelta(minutes=5)
HINT_LIFETIME = timedelta(hours=36)
DELIVERY_LIFETIME = timedelta(minutes=30)
INVALID = (ValueError, TypeError, KeyError, OverflowError, RecursionError, OSError, subprocess.SubprocessError)
PACIFIC = ZoneInfo("America/Los_Angeles")
POST = re.compile(r"https://(?:x|twitter)\.com/thsottiaux/status/([0-9]{1,20})", re.I)
SIGNAL_POST = re.compile(r"https://x\.com/(?:i|thsottiaux)/status/([0-9]{1,20})", re.I)
RESET_WORD = re.compile(r"\bresets?\b", re.I)
UPCOMING = re.compile(r"\b(?:lands?|landing|coming|tomorrow|today|soon|tonight|promised|later|EOD)\b", re.I)
EXCLUDE_HINT = re.compile(
    r"\b(?:landed|done|propagated|delivered|no|not|won['’]t|can['’]t|never)\b", re.I)
RETRACTION = re.compile(r"\b(?:cancell?ed|called off|delayed|postponed|scratch that|never mind)\b", re.I)
# Match a complete assertion, not a time elsewhere in a post about resets.
DEADLINE = re.compile(
    r"(?:(?:a|the|another|next|first|second|third|codex|banked|regular|usage)\s+){0,4}reset"
    r"(?:\s+(?:(?:is\s+)?(?:landing|coming)|(?:will\s+)?land|lands))?\s+"
    r"(?:(?P<day>today|tonight|tomorrow)\s+)?(?:by|before|at)\s+"
    r"(?P<hour>0?[1-9]|1[0-2])(?::(?P<minute>[0-5][0-9]))?\s*(?P<period>am|pm)\s+"
    r"(?P<zone>PST|PDT|PT|Pacific(?: time)?)(?:\s+(?P<after>today|tonight|tomorrow))?", re.I)
INSTANT = re.compile(r"20\d\d-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,6})?(?:Z|\+00:00)")


def instant(value):
    if not isinstance(value, str) or not INSTANT.fullmatch(value):
        raise ValueError("Expected a UTC timestamp")
    return datetime.fromisoformat(value)


def millis(stamp):
    return int(stamp.timestamp() * 1000)


def post_id(url, pattern=POST):
    match = isinstance(url, str) and len(url) <= 200 and pattern.fullmatch(url)
    return match[1] if match else None


def preview(value):
    """Keep a short excerpt without tracking links, control characters or bidi overrides."""
    if not isinstance(value, str) or len(value) > 4096:
        return ""
    plain = "".join(ch if ch.isprintable() else " " for ch in value)
    plain = " ".join(re.sub(r"https?://\S+", "", plain, flags=re.I).split())
    if len(plain) > 160:
        end = plain.rfind(" ", 120, 160)
        plain = plain[:end if end > 0 else 159] + "…"
    return plain


def schedule(feed):
    if type(feed["schema_version"]) is not int or feed["schema_version"] != 1:
        raise ValueError("Unknown feed version")
    generated = instant(feed["generated_at"])
    result = {"updated": millis(generated)}
    item = feed["scheduled"]
    if item is None:
        return result
    if not isinstance(item, dict) or item.get("certainty") not in ("announced", "hinted"):
        raise ValueError("Unrecognized schedule")
    link = item["url"]
    if not isinstance(link, str) or len(link) > 200:
        raise ValueError("Invalid post URL")
    post = post_id(link)
    if not post:
        return result
    if item["certainty"] == "hinted":
        announced = instant(item.get("announced_at") or feed["generated_at"])
        if announced <= generated + CLOCK_SKEW:
            until = announced + HINT_LIFETIME
            if item.get("day"):
                day = date.fromisoformat(item["day"])
                until = min(until, datetime.combine(day + timedelta(days=1), time.min, PACIFIC))
            result.update(hintPost=post, hintUntil=millis(until))
        return result
    day = date.fromisoformat(item["day"])
    if abs((day - generated.astimezone(PACIFIC).date()).days) > 366:
        raise ValueError("Date outside schedule range")
    end_of_day = datetime.combine(day + timedelta(days=1), time.min, PACIFIC)
    result.update(post=post, day=day.isoformat(), expires=millis(end_of_day))
    if item["scheduled_for"] is not None:
        target = instant(item["scheduled_for"])
        if abs((day - target.astimezone(PACIFIC).date()).days) > 1:
            raise ValueError("Inconsistent schedule")
        result["target"] = millis(target)
        # A next-day time can be later than the end of the announcement day.
        if target >= end_of_day:
            result["expires"] = millis(end_of_day + timedelta(days=1))
    return result


def read_json(path):
    with path.open("rb") as cached:
        raw = cached.read(CACHE_LIMIT + 1)
    if len(raw) > CACHE_LIMIT:
        raise ValueError("Cache too large")
    entry = json.loads(raw)
    if not isinstance(entry, dict):
        raise ValueError("Invalid cache")
    return entry


def read_cache(path, now):
    try:
        entry = read_json(path)
        schedule(entry["feed"])
        checked = instant(entry["checked"])
        if checked > now + CLOCK_SKEW or instant(entry["feed"]["generated_at"]) > checked + CLOCK_SKEW:
            return None
        return entry
    except INVALID:
        return None


def latest_record(feed):
    """Reduce the newest Tibo event. Its recorded date is not proof of delivery."""
    events = feed.get("events")
    if not isinstance(events, list):
        return {}
    generated = instant(feed["generated_at"])
    for item in events[:128]:
        if not isinstance(item, dict) or not post_id(item.get("url")):
            continue
        record = {"url": item["url"]}
        try:
            day = date.fromisoformat(item["date"])
            if not 2000 <= day.year <= 2099 or day > generated.astimezone(PACIFIC).date() + timedelta(days=1):
                continue
            record["date"] = day.isoformat()
            if item.get("summary_unavailable") is not True and item.get("summary"):
                record["summary"] = preview(item["summary"])
            if item.get("kind") in ("banked", "regular"):
                record["kind"] = item["kind"]
            if item.get("scope") in SCOPES:
                record["scope"] = item["scope"]
            announced = instant(item.get("announced_at") or item.get("ts"))
            if announced > generated + CLOCK_SKEW:
                continue
            record["announced_at"] = announced.isoformat()
            if item.get("delivered_at"):
                delivered = instant(item["delivered_at"])
                if announced <= delivered <= generated:
                    record["delivered_at"] = delivered.isoformat()
                    if post_id(item.get("delivered_source_url")):
                        record["delivered_source_url"] = item["delivered_source_url"]
            elif item.get("delivery_reported_delay") is True:
                record["delivery_reported_delay"] = True
        except INVALID:
            # Older archive entries can have a date but no precise timestamps.
            pass
        return record
    return {}


def history_records(items, generated):
    """Retain dated posts for 12 weeks, with a margin for timezone differences."""
    records = []
    seen = set()
    if not isinstance(items, list):
        return records
    for item in items[:128]:
        if not isinstance(item, dict) or item.get("kind") not in ("regular", "banked"):
            continue
        post = post_id(item.get("url"))
        if not post or post in seen:
            continue
        try:
            day = date.fromisoformat(item["date"])
        except (KeyError, TypeError, ValueError):
            continue
        if not -1 <= (generated.date() - day).days <= 85:
            continue
        seen.add(post)
        record = {"date": day.isoformat(), "kind": item["kind"], "url": item["url"]}
        if item.get("scope") in SCOPES:
            record["scope"] = item["scope"]
        if item.get("summary_unavailable") is not True:
            record["summary"] = preview(item.get("summary"))
        records.append(record)
    return records


def request(url, previous):
    response = subprocess.run(
        ["curl", "-q", "--fail", "--silent", "--max-time", "12",
         "--max-filesize", str(LIMIT), url], check=True, capture_output=True, timeout=15)
    if len(response.stdout) > LIMIT:
        raise ValueError("Feed too large")
    feed = json.loads(response.stdout)
    if not isinstance(feed, dict) or type(feed["schema_version"]) is not int or feed["schema_version"] != 1:
        raise ValueError("Unknown feed version")
    generated = instant(feed["generated_at"])
    if generated > datetime.now(UTC) + CLOCK_SKEW:
        raise ValueError("Feed timestamp is in the future")
    # A stale mirror must not resurrect a withdrawn reset or erase a newer one.
    if previous and generated < instant(previous["generated_at"]):
        raise ValueError("Feed is older than the saved schedule")
    return feed


def download(previous):
    feed = request(FEED, previous and previous["feed"])
    parsed = schedule(feed)

    # Cache the schedule, latest delivery metadata and bounded calendar excerpts.
    reduced = {"schema_version": 1, "generated_at": feed["generated_at"], "scheduled": None}
    if "post" in parsed or "hintPost" in parsed:
        timing = "scheduled_for" if "post" in parsed else "announced_at"
        reduced["scheduled"] = {key: feed["scheduled"].get(key) for key in ("certainty", "url", "day", timing)}
    record = latest_record(feed)
    reduced["events"] = [record]
    if isinstance(feed.get("events"), list):
        reduced["history"] = history_records(feed["events"], instant(feed["generated_at"]))
    checked = datetime.now(UTC)
    # A post can move into the archive before delivery is confirmed. Keep
    # only its remaining confirmation window, never a withdrawn countdown.
    if previous and feed["scheduled"] is None:
        prior = schedule(previous["feed"])
        if (record.get("announced_at") and not record.get("delivered_at")
                and not record.get("delivery_reported_delay")
                and prior.get("target") and prior["post"] == post_id(record["url"])
                and prior["target"] <= millis(checked) < prior["expires"]):
            reduced["scheduled"] = previous["feed"]["scheduled"]
        # A withdrawn schedule must not be recreated by the same old X post.
        withdrawn = prior.get("post") or previous["feed"].get("withdrawnPost")
        if withdrawn and reduced["scheduled"] is None:
            reduced["withdrawnPost"] = withdrawn
    return {"checked": checked.isoformat(), "feed": reduced}


def post_timing(text, posted):
    """Read relative days in the author's Pacific time, never at fetch time."""
    hint = False
    deadlines = set()
    for sentence in re.split(r"(?<=[.!?;])\s+|[\r\n]+", text.strip()):
        mentions_reset = RESET_WORD.search(sentence)
        if RETRACTION.search(sentence) or (mentions_reset and EXCLUDE_HINT.search(sentence)):
            # A later correction can retract an announcement. A completion
            # in an earlier sentence can't suppress the next announcement.
            hint = False
            deadlines.clear()
            continue
        if not mentions_reset or sentence.endswith("?"):
            continue
        hint = hint or bool(UPCOMING.search(sentence))
        match = DEADLINE.fullmatch(sentence.strip().rstrip(".!;"))
        if not match or bool(match["day"]) == bool(match["after"]):
            continue
        day = posted.astimezone(PACIFIC).date()
        if (match["day"] or match["after"]).lower() == "tomorrow":
            day += timedelta(days=1)
        hour = int(match["hour"]) % 12 + (12 if match["period"].lower() == "pm" else 0)
        target = datetime.combine(day, time(hour, int(match["minute"] or 0)), PACIFIC)
        # Do not guess through a skipped/repeated hour or a conflicting zone.
        zone = match["zone"].upper()
        if target.utcoffset() != target.replace(fold=1).utcoffset():
            continue
        if zone in ("PST", "PDT") and target.tzname() != zone:
            continue
        if target > posted:
            deadlines.add(target.astimezone(UTC))
    return hint, next(iter(deadlines)) if len(deadlines) == 1 else None


def latest_signal(feed):
    """Only a fresh, unresolved post can supply a deadline, never delivery."""
    generated = instant(feed["generated_at"])
    source = feed["x"]
    if not isinstance(source, dict) or not isinstance(source.get("items"), list):
        raise ValueError("Invalid X signals")
    result = {"generated_at": feed["generated_at"]}
    newest = None
    for item in source["items"][-128:]:
        if not isinstance(item, dict):
            continue
        post = post_id(item.get("url"), SIGNAL_POST)
        text = item.get("text")
        if not post or post != item.get("id") or not isinstance(text, str) or len(text) > 1024:
            continue
        if not RESET_WORD.search(text) or text.lstrip().startswith("RT @"):
            continue
        try:
            stamp = instant(item.get("t"))
        except ValueError:
            continue
        if stamp > generated + CLOCK_SKEW or (newest and stamp <= newest):
            continue
        newest = stamp
        result = dict(generated_at=feed["generated_at"], id=post, t=stamp.isoformat(),
                      hint=False, preview=preview(text))
        if source.get("stale") is False and item.get("resolved") is False:
            result["hint"], deadline = post_timing(text, stamp)
            if deadline:
                result["deadline"] = deadline.isoformat()
    return result


def read_signal(path, now):
    try:
        data = read_json(path)
        generated = instant(data["generated_at"])
        if generated > now + CLOCK_SKEW:
            return None
        if "id" in data:
            if not re.fullmatch(r"[0-9]{1,20}", data["id"]) or instant(data["t"]) > generated + CLOCK_SKEW:
                return None
            if "deadline" in data:
                posted = instant(data["t"])
                if not posted < instant(data["deadline"]) <= posted + timedelta(hours=49):
                    return None
        return data
    except INVALID:
        return None


def apply_post_timing(event, signal):
    """A post can fill a missing time only when the scheduled day and post agree."""
    if signal.get("hint") is not True:
        return
    post = signal["id"]
    if "deadline" not in signal:
        if post != event.get("post") and event["signalAt"] >= event.get("hintUntil", 0):
            event.pop("hintPost", None)
            event.pop("hintUntil", None)
            event["signalUntil"] = millis(instant(signal["t"]) + HINT_LIFETIME)
        return

    target = instant(signal["deadline"])
    day = target.astimezone(PACIFIC).date()
    if event.get("post", post) != post or event.get("hintPost", post) != post:
        return
    if "target" in event:
        # Only apply the deadline wording if both sources agree on the time.
        if event["target"] == millis(target):
            event["announcedDeadline"] = True
        return
    if event.get("day", day.isoformat()) != day.isoformat():
        return

    event.pop("hintPost", None)
    event.pop("hintUntil", None)
    event["signalUntil"] = millis(target)
    expires = datetime.combine(day + timedelta(days=1), time.min, PACIFIC)
    if expires > instant(signal["generated_at"]) and millis(expires) > event.get("checked", 0):
        event.update(post=post, day=day.isoformat(), target=millis(target),
                     expires=millis(expires), announcedDeadline=True)


def combined(entry, signal):
    event = {}
    latest = 0
    if entry:
        feed = entry["feed"]
        record = latest_record(feed)
        event = schedule(feed)
        archived = post_id(record.get("url")) or entry.get("archivePost")
        if isinstance(archived, str) and re.fullmatch(r"[0-9]{1,20}", archived):
            event["archivePost"] = archived
            if archived == event.get("hintPost") or (archived == event.get("post") and
                    (record.get("delivered_at") or record.get("delivery_reported_delay"))):
                # An explicit result supersedes its own still-listed announcement.
                event = {"updated": event["updated"], "archivePost": archived}
        event["checked"] = millis(instant(entry["checked"]))
        if isinstance(feed.get("history"), list):
            event["history"] = [
                {"date": item["date"], "kind": item["kind"], "post": post_id(item["url"]),
                 "scope": item.get("scope"), "summary": item.get("summary", "")}
                for item in history_records(feed["history"], instant(feed["generated_at"]))
            ]
        if "date" in record:
            event["archiveDate"] = record["date"]
            if record.get("summary"):
                event["archivePreview"] = record["summary"]
            event["kind"] = record.get("kind")
            event["scope"] = record.get("scope")
        if "announced_at" in record:
            announced = instant(record["announced_at"])
            latest = millis(announced)
            event["archiveAt"] = latest
            if record.get("delivered_at"):
                delivered = instant(record["delivered_at"])
                latest = millis(delivered)
                event.update(delivered=latest, deliveredUntil=millis(delivered + DELIVERY_LIFETIME),
                             deliveryPost=post_id(record.get("delivered_source_url")) or archived)
            elif record.get("delivery_reported_delay"):
                event["delayUntil"] = millis(announced + timedelta(days=2))

    if signal and signal.get("id") and signal["id"] != event.get("archivePost"):
        stamp = instant(signal["t"])
        if millis(stamp) > latest:
            event.update(signalPost=signal["id"], signalAt=millis(stamp))
            excerpt = preview(signal.get("preview"))
            if excerpt:
                event["signalPreview"] = excerpt
            if entry and signal["id"] == entry["feed"].get("withdrawnPost"):
                return event
            apply_post_timing(event, signal)
    return event


def save_cache(path, entry):
    payload = json.dumps(entry, ensure_ascii=False).encode("utf-8")
    if len(payload) > CACHE_LIMIT:
        raise ValueError("Schedule too large")
    tmp = NamedTemporaryFile(mode="wb", dir=path.parent, delete=False)
    try:
        with tmp:
            tmp.write(payload)
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def load(directory, cached_only):
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = directory / "feed.json"
    signal_path = directory / "signal.json"
    # Multiple bars and shell reloads share a result and the one-minute cooldown.
    with (directory / "lock").open("a+b") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        now = datetime.now(UTC)
        entry = read_cache(path, now)
        signal = read_signal(signal_path, now)
        new_delivery = False
        elapsed = now.timestamp() - os.fstat(lock.fileno()).st_mtime
        lock.seek(0)
        status = lock.read(16)
        failed = status.startswith(b"error")
        signal_failed = status.endswith(b":signals")
        # A cache-only launch can create an empty lock without checking either feed.
        if not cached_only and (not status or not 0 <= elapsed < 60 or (entry is None and not failed)):
            try:
                fresh = download(entry)
                record = fresh["feed"]["events"][0]
                # Only the lock holder seeing a new confirmation can notify.
                # The first run, cached reads and monitor peers stay silent.
                previous = latest_record(entry["feed"]) if entry else {}
                save_cache(path, fresh)
                new_delivery = bool(entry and record.get("delivered_at") and
                                    (record["url"] != previous.get("url") or not previous.get("delivered_at")))
                entry = fresh
                failed = False
            except INVALID:
                failed = True
            try:
                fresh_signal = latest_signal(request(SIGNALS, signal))
                save_cache(signal_path, fresh_signal)
                signal = fresh_signal
                signal_failed = False
            except INVALID:
                signal_failed = True
            lock.seek(0)
            lock.truncate()
            lock.write((b"error" if failed else b"ok") + (b":signals" if signal_failed else b""))
            lock.flush()
        event = combined(entry, signal)
        event["failed"] = failed
        if signal_failed:
            event["signalFailed"] = True
        if new_delivery and "delivered" in event and event["delivered"] <= millis(datetime.now(UTC)) < event["deliveredUntil"]:
            event["newDelivery"] = True
        return event


if __name__ == "__main__":
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "yamz8.tibo-track"
    print(json.dumps(load(cache, "--cached" in sys.argv)))
