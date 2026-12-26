import json
from datetime import UTC, datetime, timedelta
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import schedule


def feed(**changes):
    item = {"certainty": "announced", "day": "2026-12-19",
            "scheduled_for": "2026-12-20T00:00:00Z",
            "url": "https://x.com/thsottiaux/status/2134162240869916889"}
    return {"schema_version": 1, "generated_at": "2026-12-19T05:45:00Z",
            "scheduled": {**item, **changes}}


def cache_feed(**changes):
    # Keep the publication time in the past, even before the example reset.
    payload = feed(day="2025-12-19", scheduled_for="2025-12-20T00:00:00Z")
    return {**payload, "generated_at": "2025-12-19T05:45:00Z", **changes}


def signals(*items, stale=False):
    return {"schema_version": 1, "generated_at": "2026-12-23T00:24:40Z",
            "x": {"items": list(items), "stale": stale}}


def signal(post="2134162240869916889", **changes):
    return {"t": "2026-12-19T05:41:43Z", "id": post, "url": "https://x.com/i/status/" + post,
            "text": "OK fine. Reset landing tomorrow by 4pm PST.", "resolved": False, **changes}


def response(payload):
    return subprocess.CompletedProcess([], 0, stdout=json.dumps(payload).encode())


class AnnouncementTests(unittest.TestCase):
    def setUp(self):
        self.post = signal("2136595292728484104", t="2026-12-25T22:49:48Z",
                           text="Mostly propagated. Second reset landing tomorrow by 4pm PST. Enjoy the holidays.")
        self.generated = "2026-12-26T13:09:01Z"
        self.raw = {**signals(self.post), "generated_at": self.generated}
        self.feed = {**feed(), "scheduled": None, "generated_at": self.generated}
        self.entry = {"checked": self.generated, "feed": self.feed}

    def result(self, **changes):
        raw = {**self.raw, "x": {**self.raw["x"], **changes}}
        return schedule.combined(self.entry, schedule.latest_signal(raw))

    def test_second_reset_is_relative_to_pacific_post_date(self):
        event = self.result()
        self.assertEqual(event["target"], schedule.millis(schedule.instant("2026-12-27T00:00:00Z")))
        self.assertEqual(event["expires"], schedule.millis(schedule.instant("2026-12-27T08:00:00Z")))
        self.assertEqual(event["day"], "2026-12-26")
        self.assertTrue(event["announcedDeadline"])
        self.assertEqual(event["post"], self.post["id"])
        self.assertEqual(event["signalPreview"], self.post["text"])
        self.assertNotIn("delivered", event)
        self.assertNotIn("newDelivery", event)

    def test_explicit_time_variants_and_pacific_date_boundaries(self):
        for stamp, text, target in [
            ("2026-12-19T05:41:43Z", "OK fine. Reset landing tomorrow by 4pm PST.", "2026-12-20T00:00:00Z"),
            ("2026-12-25T19:39:35Z", "Reset lands before 1pm PST today.", "2026-12-25T21:00:00Z"),
            ("2026-12-31T21:00:00Z", "Reset tomorrow by 12 AM PT", "2027-01-01T08:00:00Z"),
            ("2026-06-01T13:00:00Z", "Codex reset today at 12:30 PM PDT!", "2026-06-01T19:30:00Z"),
            ("2026-03-08T04:00:00Z", "Next reset will land tomorrow by 4pm PT", "2026-03-08T23:00:00Z")
        ]:
            with self.subTest(text=text):
                hint, deadline = schedule.post_timing(text, schedule.instant(stamp))
                self.assertTrue(hint)
                self.assertEqual(deadline, schedule.instant(target))

    def test_no_countdown_from_uncertain_or_conflicting_text(self):
        for text in ["Reset tomorrow", "Reset by 4pm PST", "Reset landing tomorrow by 4pm",
                     "Reset tomorrow by 13pm PST", "Reset tomorrow by 4:61pm PT",
                     "No reset tomorrow by 4pm PST.", "Maybe a reset tomorrow by 4pm PT.",
                     "Reset tomorrow by 4pm PT?", "Reset tomorrow by 4pm PDT.",
                     "Reset landing tomorrow by 4pm PT. Cancelled.",
                     "Reset tomorrow by 4pm PT. Another reset tomorrow at 5pm PT.",
                     "Code reset button works. Demo tomorrow by 4pm PT.",
                     "Reset lands today by 1pm PST.", "RT @other: Reset tomorrow by 4pm PT."]:
            with self.subTest(text=text):
                self.assertNotIn("target", self.result(items=[{**self.post, "text": text}]))
        for stamp, hour in [("2026-03-07T23:00:00Z", "2"), ("2026-10-31T22:00:00Z", "1")]:
            _, deadline = schedule.post_timing(f"Reset tomorrow by {hour}:30am PT", schedule.instant(stamp))
            self.assertIsNone(deadline)

    def test_later_status_and_stale_data_suppress_countdown(self):
        self.assertNotIn("target", self.result(stale=True))
        self.assertNotIn("target", self.result(items=[{**self.post, "resolved": True}]))
        for text in ["Reset delivered.", "Reset cancelled.", "Reset coming soon."]:
            newer = signal("456", t="2026-12-26T12:09:00Z", text=text)
            for items in [[self.post, newer], [newer, self.post]]:
                event = self.result(items=items)
                self.assertNotIn("target", event)
                self.assertNotIn("delivered", event)
        self.assertIn("signalUntil", self.result(items=[{**self.post, "text": "Mostly propagated. Next reset soon."}]))

    def test_structured_schedule_takes_precedence_and_can_supply_date_only(self):
        slot = feed(day="2026-12-26", scheduled_for=None,
                    url="https://x.com/thsottiaux/status/" + self.post["id"])["scheduled"]
        self.feed["scheduled"] = slot
        self.assertTrue(self.result()["announcedDeadline"])
        slot["scheduled_for"] = "2026-12-26T22:00:00Z"
        event = self.result()
        self.assertEqual(event["target"], schedule.millis(schedule.instant(slot["scheduled_for"])))
        self.assertNotIn("announcedDeadline", event)
        slot["scheduled_for"] = None
        slot["day"] = "2026-12-27"
        self.assertNotIn("target", self.result())

    def test_withdrawn_post_stays_withdrawn(self):
        slot = feed(day="2026-12-26", scheduled_for="2026-12-27T00:00:00Z",
                    url="https://x.com/thsottiaux/status/" + self.post["id"])["scheduled"]
        previous = {"feed": {**self.feed, "scheduled": slot}}
        with patch.object(schedule, "request", return_value=self.feed):
            for _ in range(2):
                previous = schedule.download(previous)
                self.assertEqual(previous["feed"]["withdrawnPost"], self.post["id"])
                self.assertNotIn("target", schedule.combined({**previous, "checked": self.generated},
                                                              schedule.latest_signal(self.raw)))

    def test_cache_round_trip_and_bad_deadline(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "signal.json"
            data = schedule.latest_signal(self.raw)
            schedule.save_cache(path, data)
            now = schedule.instant(self.generated)
            self.assertEqual(schedule.combined(self.entry, schedule.read_signal(path, now)), self.result())
            for invalid in [None, "2026-12-25T21:00:00Z", "2099-01-01T00:00:00Z"]:
                schedule.save_cache(path, {**data, "deadline": invalid})
                self.assertIsNone(schedule.read_signal(path, now))


class ScheduleTests(unittest.TestCase):
    def test_history_preserves_distinct_same_day_posts_and_survives_offline(self):
        def item(number, **changes):
            return {"date": "2025-12-18", "kind": "regular", "scope": "all",
                    "url": f"https://x.com/thsottiaux/status/{number}", **changes}
        rows = [item(1, summary="First post\n https://t.co/xyz"),
                item(2, kind="banked", scope="paid", summary="Other post"),
                item(2), item(3, url="https://example.org/status/3"), item(4, date="bad"),
                item(5, kind="unknown"), item(6, date="2023-03-02"), item(7, date="2027-01-01"),
                item(8, scope="<b>bad</b>", summary_unavailable=True, summary="missing"), None]
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            fetch.side_effect = [response(cache_feed(events=rows)), response(signals())]
            cache = Path(directory)
            result = schedule.load(cache, False)
            history = result["history"]
            self.assertEqual([row["post"] for row in history], ["1", "2", "8"])
            self.assertEqual(history[0]["summary"], "First post")
            self.assertEqual(history[1]["kind"], "banked")
            self.assertEqual(history[1]["scope"], "paid")
            self.assertIsNone(history[2]["scope"])
            self.assertEqual(history[2]["summary"], "")
            self.assertEqual(schedule.load(cache, True)["history"], history)
            self.assertEqual(fetch.call_count, 2)
            schedule.os.utime(cache / "lock", (0, 0))
            fetch.side_effect = subprocess.TimeoutExpired("curl", 15)
            self.assertEqual(schedule.load(cache, False)["history"], history)
            saved = schedule.read_json(cache / "feed.json")
            saved["feed"]["history"][1]["url"] = "<img src=x>"
            schedule.save_cache(cache / "feed.json", saved)
            self.assertEqual([r["post"] for r in schedule.load(cache, True)["history"]], ["1", "8"])

    def test_history_is_bounded_even_with_multibyte_summaries(self):
        rows = [{"date": "2025-12-18", "url": f"https://x.com/thsottiaux/status/{i}",
                 "kind": "regular", "summary": "😀" * 200} for i in range(160)]
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            fetch.side_effect = [response(cache_feed(events=rows)), response(signals())]
            cache = Path(directory)
            result = schedule.load(cache, False)
            self.assertEqual(len(result["history"]), 128)
            self.assertEqual(schedule.load(cache, True), result)
            self.assertLess((cache / "feed.json").stat().st_size, schedule.CACHE_LIMIT)

    def test_example_converts_to_epoch(self):
        event = schedule.schedule(feed())
        self.assertEqual(event["target"], 1797724800000)
        self.assertEqual(event["post"], "2134162240869916889")

    def test_day_only_survives_dst_without_a_countdown(self):
        payload = feed(day="2026-11-01", scheduled_for=None)
        event = schedule.schedule(payload)
        self.assertNotIn("target", event)
        self.assertEqual(event["expires"], int(schedule.instant("2026-11-02T08:00:00Z").timestamp()*1000))

    def test_hints_and_external_or_markup_urls_do_not_start_timers(self):
        for update in [{"certainty": "hinted"}, {"url": "https://x.com/other/status/12"},
                       {"url": "<img src='x'>"}, {"url": "https://x.com/thsottiaux/status/12?x=<b>"}]:
            with self.subTest(update=update):
                self.assertNotIn("post", schedule.schedule(feed(**update)))

    def test_rejects_impossible_and_ambiguous_times(self):
        for stamp in ["2026-12-19T16:00:00", "2026-02-30T12:00:00Z", "2099-12-20T00:00:00Z"]:
            with self.subTest(stamp=stamp), self.assertRaises(ValueError):
                schedule.schedule(feed(scheduled_for=stamp))

    def test_cache_cooldown_offline_and_withdrawal(self):
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            cache = Path(directory)
            self.assertNotIn("checked", schedule.load(cache, True))
            fetch.assert_not_called()
            fetch.side_effect = [response(cache_feed()), response(signals())]
            first = schedule.load(cache, False)
            self.assertFalse(first["failed"])
            self.assertIn("target", first)
            self.assertEqual(first, schedule.load(cache, False))
            self.assertEqual([call.args[0][-1] for call in fetch.call_args_list], [schedule.FEED, schedule.SIGNALS])
            schedule.os.utime(cache / "lock", (0, 0))
            fetch.side_effect = subprocess.TimeoutExpired("curl", 15)
            offline = {**first, "failed": True, "signalFailed": True}
            for cached in (False, True, False):
                self.assertEqual(schedule.load(cache, cached), offline)
            self.assertEqual(fetch.call_count, 4)
            schedule.os.utime(cache / "lock", (0, 0))
            archive = [{"url": "https://x.com/other/status/9"}, {"url": "<img>"},
                       {"url": "https://x.com/thsottiaux/status/123"}]
            fetch.side_effect = [response(cache_feed(scheduled=None, events=archive)), response(signals())]
            result = schedule.load(cache, False)
            self.assertNotIn("target", result)
            self.assertNotIn("post", result)
            self.assertEqual(result["archivePost"], "123")
            self.assertFalse(result["failed"])
            self.assertEqual(result, schedule.load(cache, True))

    def test_stale_response_cannot_revive_a_withdrawn_reset(self):
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            cache = Path(directory)
            fetch.side_effect = [response(cache_feed(scheduled=None)), response(signals())]
            clean = schedule.load(cache, False)
            self.assertFalse(clean["failed"])
            for payload in [cache_feed(generated_at="2025-12-19T05:44:59Z"),
                            cache_feed(generated_at="2099-12-19T05:45:00Z", scheduled=None),
                            cache_feed(schema_version=True)]:
                with self.subTest(payload=payload):
                    schedule.os.utime(cache / "lock", (0, 0))
                    fetch.side_effect = [response(payload), response(signals())]
                    self.assertEqual(schedule.load(cache, False), {**clean, "failed": True})
                    self.assertEqual(schedule.load(cache, True), {**clean, "failed": True})

    def test_invalid_cache_is_ignored_when_paused_and_repaired_on_refresh(self):
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            cache = Path(directory)
            future = {"checked": "2099-12-19T05:45:00Z", "feed": cache_feed()}
            for raw in ["{", "x" * (schedule.CACHE_LIMIT + 1), json.dumps(future)]:
                (cache / "feed.json").write_text(raw)
                self.assertNotIn("checked", schedule.load(cache, True))
            fetch.assert_not_called()
            fetch.side_effect = [response(cache_feed()), response(signals())]
            self.assertIn("target", schedule.load(cache, False))
            self.assertEqual(fetch.call_count, 2)

    def test_structured_hint_has_no_deadline(self):
        item = schedule.schedule(feed(certainty="hinted", day=None))
        self.assertIn("hintPost", item)
        self.assertNotIn("target", item)
        self.assertEqual(item["hintUntil"] - item["updated"], 36 * 3600000)

    def test_archive_and_newer_post_have_separate_dates(self):
        archive = {"date": "2026-12-11", "kind": "regular", "scope": "all",
                   "url": "https://x.com/thsottiaux/status/123", "ts": "2026-12-11T21:00:18Z"}
        raw = signals(signal(), signal("456", t="2026-12-12T04:09:55Z", text="Reset landed."))
        payload = {**feed(), "generated_at": raw["generated_at"], "scheduled": None, "events": [archive]}
        event = schedule.combined({"feed": payload, "checked": raw["generated_at"]}, schedule.latest_signal(raw))
        self.assertEqual(event["archiveDate"], "2026-12-11")
        self.assertEqual(event["archiveAt"], schedule.millis(schedule.instant(archive["ts"])))
        self.assertEqual(event["signalPreview"], signal()["text"])
        self.assertEqual(event["scope"], "all")
        self.assertEqual(event["archivePost"], "123")
        self.assertEqual(event["signalPost"], "2134162240869916889")
        self.assertLess(event["signalUntil"], event["checked"])
        self.assertNotIn("target", event)
        self.assertNotIn("delivered", event)

    def test_no_precise_count_up_from_a_date_only_record(self):
        raw = cache_feed(scheduled=None, events=[{"date": "2025-12-18", "url": "https://x.com/thsottiaux/status/1",
                                                 "summary": "An archived post", "summary_unavailable": True}])
        event = schedule.combined({"feed": raw, "checked": raw["generated_at"]}, None)
        self.assertIn("archiveDate", event)
        self.assertNotIn("archiveAt", event)
        self.assertNotIn("archivePreview", event)

    def test_post_excerpts_are_bounded_and_match_the_cached_feed(self):
        text = "Reset tomorrow.\n\u202e  A <b>post</b>   https://t.co/test"
        raw = cache_feed(scheduled=None, events=[{"date": "2025-12-18", "url": "https://x.com/thsottiaux/status/1",
                                                 "summary": "First post https://t.co/test"}])
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            fetch.side_effect = [response(raw), response(signals(signal(text=text)))]
            result = schedule.load(Path(directory), False)
            self.assertEqual(result["archivePreview"], "First post")
            self.assertEqual(result["signalPreview"], "Reset tomorrow. A <b>post</b>")
            self.assertEqual(result, schedule.load(Path(directory), True))
        self.assertLessEqual(len(schedule.preview("abc" * 300)), 160)
        self.assertTrue(schedule.preview("abc" * 300).endswith("…"))
        self.assertEqual(schedule.preview("a" * 5000), "")
        self.assertEqual(schedule.preview({}), "")

    def test_confirmation_window_survives_archiving_only_for_the_same_post(self):
        now = datetime.now(UTC)
        target = now.replace(microsecond=0)
        day = now.astimezone(schedule.PACIFIC).date().isoformat()
        before = feed(day=day, scheduled_for=target.isoformat())
        before["generated_at"] = now.isoformat()
        prior = {"feed": before, "checked": now.isoformat()}
        record = {"url": before["scheduled"]["url"], "date": day,
                  "announced_at": (now - timedelta(hours=1)).isoformat()}
        def refresh(*records):
            with patch.object(schedule, "request", return_value={**before, "scheduled": None, "events": list(records)}):
                return schedule.download(prior)
        pending = refresh(record)
        self.assertEqual(schedule.combined(pending, None)["target"], schedule.millis(target))
        self.assertIsNone(refresh()["feed"]["scheduled"])
        for change in [{"delivery_reported_delay": True}, {"delivered_at": now.isoformat()},
                       {"url": "https://x.com/thsottiaux/status/999"}]:
            self.assertIsNone(refresh({**record, **change})["feed"]["scheduled"])
        before["scheduled"]["scheduled_for"] = (now + timedelta(minutes=10)).isoformat()
        self.assertIsNone(refresh(record)["feed"]["scheduled"])

    def test_next_day_target_gets_a_confirmation_window(self):
        event = schedule.schedule(feed(scheduled_for="2026-12-20T09:00:00Z"))
        self.assertGreater(event["expires"], event["target"])

    def test_only_recognized_post_ids_and_fresh_upcoming_hints(self):
        for values in [dict(url="https://example.org"), dict(url="https://x.com/i/status/42"),
                       dict(id="<b>"), dict(t="2099-12-23T01:00:00Z"), dict(text="Presets tomorrow"),
                       dict(text="RT @someone: reset soon"), dict(t=None), dict(text="reset soon" * 120)]:
            with self.subTest(values=values):
                self.assertNotIn("id", schedule.latest_signal(signals(signal(**values))))
        for raw in [signals(signal(), stale=True), signals(signal(resolved=True)),
                    signals(signal(text="Reset landed today")), signals(signal(text="No reset tomorrow")),
                    signals(signal(text="There won’t be a reset today"))]:
            with self.subTest(raw=raw):
                self.assertFalse(schedule.latest_signal(raw)["hint"])
        self.assertTrue(schedule.latest_signal(signals(signal()))["hint"])

    def test_independent_feed_failures_retain_links_and_timers(self):
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            cache = Path(directory)
            timeout = subprocess.TimeoutExpired("curl", 15)
            fetch.side_effect = [timeout, response(signals(signal("333"))), response(cache_feed()), timeout]
            first = schedule.load(cache, False)
            self.assertTrue(first["failed"])
            self.assertEqual(first["signalPost"], "333")
            self.assertNotIn("target", first)
            self.assertNotIn("text", (cache / "signal.json").read_text())
            schedule.os.utime(cache / "lock", (0, 0))
            second = schedule.load(cache, False)
            self.assertFalse(second["failed"])
            self.assertTrue(second["signalFailed"])
            self.assertIn("target", second)
            self.assertEqual(second["signalPost"], "333")
            self.assertEqual(schedule.load(cache, True), second)

    def test_cached_startup_does_not_consume_the_refresh_cooldown(self):
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            cache = Path(directory)
            schedule.save_cache(cache / "feed.json", {"checked": cache_feed()["generated_at"],
                                                     "feed": cache_feed(scheduled=None)})
            self.assertNotIn("target", schedule.load(cache, True))
            fetch.assert_not_called()
            fetch.side_effect = [response(cache_feed()), response(signals())]
            self.assertIn("target", schedule.load(cache, False))

    def test_only_explicit_delay_or_delivery_replaces_an_announcement(self):
        payload = feed()
        record = {"date": "2026-12-19", "announced_at": "2026-12-19T05:40:00Z",
                  "url": payload["scheduled"]["url"]}
        def result(**fields):
            return schedule.combined({"feed": {**payload, "events": [{**record, **fields}]},
                                      "checked": payload["generated_at"]}, None)
        for timestamp in (None, "bad", "2026-12-19T05:39:00Z", "2026-12-19T06:45:00Z"):
            event = result(delivered_at=timestamp)
            self.assertNotIn("delivered", event)
            self.assertIn("target", event)
        delayed = result(delivery_reported_delay=True)
        self.assertIn("delayUntil", delayed)
        self.assertNotIn("target", delayed)
        delivered = result(delivered_at="2026-12-19T05:44:00Z", delivered_source_url="https://malicious.invalid")
        self.assertNotIn("target", delivered)
        self.assertEqual(delivered["deliveryPost"], delivered["archivePost"])
        self.assertEqual(delivered["deliveredUntil"] - delivered["delivered"], 30 * 60000)

    def test_delivery_is_reported_once_across_refreshes_and_monitors(self):
        now = datetime.now(UTC)
        event = {"url": "https://x.com/thsottiaux/status/111", "date": now.date().isoformat(),
                 "announced_at": (now - timedelta(minutes=15)).isoformat()}
        before = cache_feed(scheduled=None, generated_at=now.isoformat(), events=[event])
        delivered = {**event, "delivered_at": (now - timedelta(minutes=3)).isoformat(),
                     "delivered_source_url": "https://x.com/thsottiaux/status/222"}
        after = {**before, "events": [delivered]}
        with TemporaryDirectory() as directory, patch.object(schedule.subprocess, "run") as fetch:
            cache = Path(directory)
            fetch.side_effect = [response(p) for p in (before, signals(), after, signals(), after, signals(),
                                                       after, signals())]
            self.assertNotIn("newDelivery", schedule.load(cache, False))
            schedule.os.utime(cache / "lock", (0, 0))
            result = schedule.load(cache, False)
            self.assertTrue(result["newDelivery"])
            self.assertEqual(result["deliveryPost"], "222")
            self.assertNotIn("newDelivery", schedule.load(cache, True))
            self.assertNotIn("newDelivery", schedule.load(cache, False))
            schedule.os.utime(cache / "lock", (0, 0))
            self.assertNotIn("newDelivery", schedule.load(cache, False))
            self.assertNotIn("newDelivery", schedule.load(cache / "clean", False))


if __name__ == "__main__":
    unittest.main()
