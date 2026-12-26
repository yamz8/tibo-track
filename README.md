# Tibo Track

Track Codex resets, one Tibo post at a time.

Tibo Track puts a countdown on the right of your [Omarchy](https://omarchy.org/) bar. Open it to see the deadline in your time zone, read [Tibo’s announcement](https://x.com/thsottiaux), or set a reminder.

<p align="center">
  <img src="docs/countdown.gif" width="485" alt="Tibo Track showing a Sunday deadline as the flip clock rolls from 08:15:00 to 08:14:59">
</p>

## Install

```sh
omarchy plugin add https://github.com/yamz8/omarchy-tibo-track.git --enable
```

Choose **right** if Omarchy asks where to put the widget. Tested on Omarchy 4.6.3 with Quickshell, Python 3.11 or newer, curl, the system time zone database, and Omarchy’s built-in reminder and notification tools. No API key or X login is required.

## Read the clock

- **Deadline** means the reset may arrive earlier. Hover over the heading for the full local date and time.
- **Awaiting confirmation** means the clock reached zero. The panel turns green when the feed confirms delivery. Open the source post to check which accounts qualify.
- **Since reset announcement** counts up in days, hours, and minutes when there is no upcoming reset and a previous announcement is available. A hint or a date without a time gets a label instead of a guessed countdown.

This is an independent community plugin. It tracks public announcements and cannot see your personal Codex usage or verify that your account has reset.

## Use the panel

| Control | What it does |
| --- | --- |
| Open post | Hover to preview the post when available. Click to open it on X. |
| Alarm clock | Set a reminder 15 or 5 minutes before the deadline, at the deadline, or at a custom offset. Click a saved reminder to cancel it. |
| History | Browse 12 weeks of regular and banked resets. Hover over a day for details or click to open a post. A day with two posts lets you pick one. |
| Checked time | Click to pause or resume automatic checks. Hover for the last check and feed update times. |
| Refresh | Check now. Checks within one minute share a cached result. |
| Bell | Turn desktop notifications for newly confirmed deliveries on or off. The bell is off by default. |

<p align="center">
  <img src="docs/reminders.png" width="47%" alt="Reminder options for an announced deadline">
  <img src="docs/history.png" width="47%" alt="Twelve-week calendar of regular and banked resets">
</p>

**Reminders** use Omarchy’s native timers, which work in whole minutes. The plugin rounds up, so a reminder can arrive up to a minute late. Pick a time at least one minute away. Saved reminders keep their original time if the announcement changes. You can cancel and reschedule them in the alarm menu.

**Confirmation notifications** depend on the next successful check. With automatic checks paused, use Refresh to check for delivery. A first installation or a cached read does not send a backlog of alerts.

## Data and privacy

The plugin checks the [reset schedule](https://codexreset.ai/api/v1/resets.json) and [public post signals](https://codexreset.ai/api/v1/signals.json) from [codexreset.ai](https://codexreset.ai/) on startup and every 10 minutes by default. It can also recognize explicit Pacific-time deadlines in recent posts. The countdown ticks locally between checks. Feed delays, edits, or missing posts can affect what you see.

The last successful results are kept under `$XDG_CACHE_HOME/yamz8.tibo-track` (normally `~/.cache/yamz8.tibo-track`). The plugin stores receipts for reminders it creates in `$XDG_RUNTIME_DIR/yamz8.tibo-track`. It only cancels reminders it can verify against those receipts.

## Manage

| Action | Command |
| --- | --- |
| Open from a shortcut | `omarchy-shell shell summon yamz8.tibo-track` |
| Update | `omarchy plugin update yamz8.tibo-track` |
| Disable | `omarchy plugin disable yamz8.tibo-track` |
| Remove | `omarchy plugin remove yamz8.tibo-track` |

## Languages and development

The panel follows Omarchy’s language setting. It ships with English, Brazilian Portuguese, French, German, Hebrew, Japanese, Mexican Spanish, and Simplified Chinese. To add a language, copy [the English catalog](i18n/en.json) using the Omarchy locale code and preserve the placeholders.

Run the checks from the repository root with Python, Node.js, and Omarchy installed.

```sh
python3 -B -m unittest discover -s tests
node tests/display.cjs
omarchy plugin validate .
```

[Changelog](CHANGELOG.md) · [MIT license](LICENSE)
