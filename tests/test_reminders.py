import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import reminders


class ReminderTest(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name)
        self.now = 1798054897
        self.deadline = self.now * 1000 + 59 * 60000 + 10_000
        self.message = "Codex reset scheduled for 16:00"
        self.timer = f"omarchy-reminder-45m-{self.now}.timer"
        self.other = f"omarchy-reminder-45m-{self.now - 1}.timer"
        self.active = {self.other: dict(timer=self.other, message=self.message, at=self.now + 2699)}
        self.calls = []
        timing = patch.object(reminders.time, "time", return_value=self.now)
        timing.start()
        self.addCleanup(timing.stop)
        commands = patch.object(reminders.subprocess, "run", side_effect=self.command)
        commands.start()
        self.addCleanup(commands.stop)

    def command(self, args, **kwargs):
        self.calls.append(args)
        if args == ["omarchy-reminder", "show", "--json"]:
            return subprocess.CompletedProcess(args, 0, json.dumps({"reminders": list(self.active.values())}))
        if args[0] == "omarchy-reminder" and args[1].isdigit():
            name = f"omarchy-reminder-{args[1]}m-{self.now}.timer"
            self.active[name] = dict(timer=name, message=args[2], at=self.now + int(args[1]) * 60)
        elif args[:3] == ["systemctl", "--user", "stop"]:
            self.assertEqual(args[3:], ["--", self.timer])
            del self.active[self.timer]
        else:
            self.assertEqual(args, ["omarchy-shell", "-q", "omarchy.indicators", "refresh"])
        return subprocess.CompletedProcess(args, 0, "")

    def add(self, lead=15):
        return reminders.run(self.path, "add", str(self.deadline), str(lead), self.message)

    def test_rounds_up_and_keeps_only_the_new_native_timer(self):
        result = self.add()
        self.assertEqual(result, [dict(timer=self.timer, at=(self.now + 2700) * 1000,
                                       deadline=self.deadline, lead=15)])
        self.assertIn(["omarchy-reminder", "45", self.message], self.calls)
        self.assertEqual(reminders.run(self.path, "list"), result)
        self.assertEqual(self.add(), result)
        self.assertEqual(self.calls.count(["omarchy-reminder", "45", self.message]), 1)

    def test_custom_with_same_text_and_single_cancel(self):
        self.add()
        saved = self.add(8)
        self.assertEqual([r["lead"] for r in saved], [15, 8])
        self.assertEqual(reminders.run(self.path, "cancel", self.timer), saved[1:])
        self.assertIn(self.other, self.active)
        self.assertIn(saved[1]["timer"], self.active)
        self.assertEqual(self.calls[-1], ["omarchy-shell", "-q", "omarchy.indicators", "refresh"])

    def test_no_mass_cancellation_or_adoption_by_message(self):
        self.add()
        for timer in ("*", "omarchy-reminder-*.timer", "--all", self.other, self.timer + ".service"):
            with self.assertRaises(ValueError):
                reminders.run(self.path, "cancel", timer)
        self.assertFalse(any(c[0] == "systemctl" for c in self.calls))

    def test_recheck_before_cancel(self):
        self.add()
        self.active[self.timer]["message"] = "Unrelated reminder"
        with self.assertRaises(ValueError):
            reminders.run(self.path, "cancel", self.timer)
        self.assertIn(self.timer, self.active)
        self.assertFalse(any(c[0] == "systemctl" for c in self.calls))
        self.assertEqual(reminders.run(self.path, "list"), [])

    def test_expired_or_cleared_outside_the_panel(self):
        self.add()
        del self.active[self.timer]
        self.assertEqual(reminders.run(self.path, "list"), [])
        self.assertEqual(reminders.read_records(self.path / "reminders.json"), {})

    def test_invalid_times_and_unsafe_text_do_not_create(self):
        for lead in (-1, 59, 1000000):
            with self.assertRaises(ValueError):
                self.add(lead)
        self.message = '<img src="bad">'
        with self.assertRaises(ValueError):
            self.add()
        self.assertEqual(list(self.active), [self.other])

    def test_existing_timer_name_collision(self):
        self.active[self.timer] = dict(timer=self.timer, at=self.now + 2700, message="Different")
        with self.assertRaises(ValueError):
            self.add()
        self.assertEqual(self.active[self.timer]["message"], "Different")

    def test_ambiguous_or_missing_receipt_cannot_be_cancelled(self):
        with patch.object(reminders, "pending", return_value={}):
            with self.assertRaises(ValueError):
                self.add()
        self.assertEqual(reminders.run(self.path, "list"), [])
        with self.assertRaises(ValueError):
            reminders.run(self.path, "cancel", self.timer)
        self.assertIn(self.timer, self.active)
