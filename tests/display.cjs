const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

const display = vm.createContext({})
vm.runInContext(fs.readFileSync(path.join(__dirname, "../Display.js"), "utf8"), display)

assert.equal(display.phase({checked: 1}, 100), "empty")
assert.equal(display.phase({failed: true}, 100), "offline")
assert.equal(display.phase({target: 101}, 100), "timed")
assert.equal(display.phase({target: 100}, 100), "elapsed")
const fromPost = {announcedDeadline: true, signalPost: "2136595292728484104", post: "2136595292728484104",
    target: Date.UTC(2026, 11, 27), expires: Date.UTC(2026, 11, 27, 8), signalPreview: "Second reset landing tomorrow."}
assert.equal(display.phase(fromPost, fromPost.target - 1), "timed")
assert.equal(display.phase(fromPost, fromPost.target), "awaiting")
assert.equal(display.phase(fromPost, fromPost.expires), "elapsed")
const deadlineLink = display.postAction(fromPost, "timed")
assert.equal(deadlineLink.url, "https://x.com/thsottiaux/status/2136595292728484104")
assert.equal(display.postPreview(fromPost, deadlineLink), fromPost.signalPreview)
assert.equal(display.phase({day: "2026-12-19", expires: 200}, 100), "day")
assert.equal(display.phase({day: "2026-12-19", expires: 100}, 100), "elapsed")
const archived = {checked: 5, archiveDate: "2026-12-11", archivePost: "123"}
const hinted = {...archived, signalPost: "2134162240869916889", signalUntil: 200}
const delayed = {...archived, delayUntil: 205}
const landed = {...hinted, delivered: 99, deliveredUntil: 210, deliveryPost: "345"}
for (const [data, expected, expires, key] of [
    [archived, "recorded", 0, "archivePost"],
    [hinted, "hinted", 200, "signalPost"],
    [{...archived, hintPost: "234", hintUntil: 170}, "hinted", 170, "hintPost"],
    [delayed, "delayed", 205, "archivePost"],
    [landed, "delivered", 210, "deliveryPost"],
    [{...archived, post: "111", target: 100, expires: 220}, "awaiting", 220, "post"],
    [{...hinted, post: "111", target: 120}, "timed", 0, "post"],
    [{...hinted, post: "111", day: "2026-12-19", expires: 220}, "day", 220, "post"]
]) {
    const current = display.phase(data, 100)
    assert.equal(current, expected)
    assert.equal(display.stateExpiry(data, current), expires)
    assert.equal(display.postAction(data, current).key, key)
    if (expires && current !== "day") assert.equal(display.phase(data, expires), "recorded")
}
assert.equal(display.postAction(hinted, "recorded").url, "https://x.com/i/status/2134162240869916889")
assert.equal(display.postAction({...hinted, signalPost: "123?x=1"}, "hinted").url, "https://x.com/thsottiaux/status/123")
assert.equal(display.postAction({}, "offline").url, "https://x.com/thsottiaux")
assert.equal(display.phase({...archived, delivered: 101, deliveredUntil: 110}, 100), "recorded")
assert.equal(display.phase({...archived, failed: true}, 100), "offline")
const postData = {...hinted, archivePreview: "Archive", signalPreview: "<img src=x> & reset"}
function excerpt(data, state) {
    return display.literal(display.postPreview(data, display.postAction(data, state)))
}
assert.equal(excerpt(postData, "hinted"), "‹img src=x› ＆ reset")
assert.equal(excerpt({...postData, post: "222"}, "timed"), "")
assert.equal(excerpt({...postData, post: postData.signalPost}, "awaiting"), "‹img src=x› ＆ reset")
assert.equal(excerpt({...postData, deliveryPost: "333"}, "delivered"), "")
assert.equal(excerpt({...postData, signalPost: undefined}, "recorded"), "Archive")
assert.equal(excerpt({}, "empty"), "")
for (const start of [null, 0, undefined, NaN, 10001]) assert.equal(display.elapsedSeconds(start, 10000), -1)
for (const [ms, digits, next] of [
    [0, [0, 0, 0], 60000], [59999, [0, 0, 0], 16], [60000, [0, 0, 1], 60000],
    [86399000, [0, 23, 59], 1000], [86400000, [1, 0, 0], 60000],
    [977431000, [11, 7, 30], 29000]
]) {
    const seconds = display.elapsedSeconds(12345, 12345 + ms)
    assert.deepEqual([0, 1, 2].map(part => display.clockPart(seconds, part)), digits)
    assert.equal(display.nextMinute(12345, 12345 + ms), next)
}
assert.equal(display.clockPattern(null), "")
assert.equal(display.clockPattern({center: [{id: "omarchy.clock", format: "dddd HH:mm"}]}), "HH:mm")
assert.equal(display.clockPattern({right: [{id: "omarchy.clock", format: "h:mm:ss AP"}]}), "h:mm AP")
assert.equal(display.clockPattern({left: [{id: "omarchy.clock", format: "d MMMM 'W'ww yyyy"}]}), "")
assert.equal(display.clockPattern({center: [{id: "omarchy.clock", format: "'AP' HH:mm"}]}), "HH:mm")
assert.equal(display.clockPattern({center: [{id: "omarchy.clock", format: "h:mm AP", verticalFormat: "HH\nmm"}]}, true), "HH:mm")
assert.equal(display.literal("<img src=x>&lt;b&gt;"), "‹img src=x›＆lt;b＆gt;")
assert.equal(display.postUrl("2134162240869916889"), "https://x.com/thsottiaux/status/2134162240869916889")
for (const id of [undefined, 123, "<b>", "12#x", "999999999999999999999", "https://example.org"]) {
    assert.equal(display.postUrl(id), "")
}
for (const [seconds, expected] of [[0, [0, 0, 0, 0]], [59, [0, 0, 0, 59]], [60, [0, 0, 1, 0]],
                                    [3600, [0, 1, 0, 0]], [86400, [1, 0, 0, 0]], [93784, [1, 2, 3, 4]]]) {
    assert.deepEqual([0, 1, 2, 3].map(part => display.clockPart(seconds, part)), expected)
}
const deadline = 1900000000000
const labels = require("../i18n/en.json")
function template(text) {
    return {arg: value => template(text.replace(/%\d/, value)), toString: () => text}
}
const strings = {t: key => template(labels[key])}
for (const [ms, expected, nextTick] of [
    [86400000, "1d 00h", 1000], [86370000, "23h 59m", 31000],
    [8178000, "2h 16m", 19000], [3600000, "1h 00m", 1000], [3599000, "59m", 60000],
    [130200, "02m", 11200], [60000, "01m", 1000], [59000, "59s", 1000],
    [30500, "31s", 500], [10000, "10s", 1000], [9000, "09s", 1000], [500, "01s", 500]
]) {
    const now = deadline - ms
    const seconds = display.remainingSeconds(deadline, now)
    assert.equal(String(display.countdown(seconds, strings, String)), expected)
    assert.equal(display.tickInterval(deadline, now, false), nextTick)
    assert.equal(display.tickInterval(deadline, now, true), (ms % 1000) || 1000)
}
assert.equal(String(display.countdown(9, strings, n => "٠١٢٣٤٥٦٧٨٩"[n])), "٠٩s")
for (const [text,zero,expected] of [
    ["7h 53m", "0", [["7", "h"], ["53", "m"]]],
    ["09s", "0", [["09", "s"]]],
    ["1日 07時間", "0", [["1", "日"], ["07", "時間"]]],
    ["۷h ۰۳m", "۰", [["۷", "h"], ["۰۳", "m"]]],
    ["৭h ০৩m", "০", [["৭", "h"], ["০৩", "m"]]]
]) {
    assert.deepEqual(Array.from(display.durationFields(text, zero), f => [f.digits, f.unit]), expected)
}
assert.equal(display.remainingSeconds(undefined, deadline), 0)
assert.equal(display.remainingSeconds(deadline, deadline), 0)
assert.equal(display.tickInterval(deadline, deadline - 1, true), 16)

for (const [remainingMs, lead, expected] of [
    [60 * 60000, 0, 60], [60 * 60000, 5, 55], [60 * 60000, 15, 45],
    [89900, 0, 2], [90100, 0, 2], [59999, 0, 0], [5 * 60000, 5, 0],
    [6 * 60000, 5, 1], [0, 0, 0], [-1000, 0, 0], [3600000, -1, 0],
    [600000, 8, 2], [600000, 8.5, 0], [600000, NaN, 0], [600000, "8", 0]
]) {
    assert.equal(display.reminderMinutes(deadline, deadline - remainingMs, lead), expected)
}
assert.equal(display.reminderMinutes(NaN, deadline, 0), 0)
const custom = {timer: "custom", deadline, lead: 8, at: deadline - 480000}
const preset = {timer: "saved", deadline, lead: 5, at: deadline - 300000}
const choices = display.reminderRows([preset, custom], deadline)
assert.deepEqual(Array.from(choices, item => item.lead), [15, 8, 5, 0])
assert.equal(choices[2].timer, "saved")
assert.equal(display.reminderRows([preset], deadline + 3600000).length, 4)
assert.equal(display.reminderRows([], 0).length, 0)
assert.equal(display.reminderRows([custom], 0)[0].timer, "custom")
const today = Date.UTC(2026, 11, 23)
const archiveRow = {date: "2026-10-07", kind: "regular", post: "123"}
const history = display.calendar([
    archiveRow, archiveRow, {...archiveRow, post: "456", kind: "banked"},
    {...archiveRow, date: "2026-10-01", post: "789"},
    {...archiveRow, date: "2026-12-23", post: "333"},
    {...archiveRow, date: "2026-09-30", post: "1234"},
    {...archiveRow, date: "2026-12-24", post: "12345"},
    {...archiveRow, post: "<b>"}, null
], today)
assert.equal(history.days.length, 84)
assert.equal(history.days[0].key, "2026-10-01")
assert.equal(history.days[0].row, 3)
assert.equal(history.days[83].key, "2026-12-23")
assert.equal(history.days[83].row, 2)
assert.equal(history.days[6].items.length, 2)
assert.equal(history.banked, 1)
assert.equal(history.regular, 3)
assert.equal(display.historyExcerpt("", 35), "")
assert.equal(display.historyExcerpt("  One\nreset\tfor all. ", 35), "One reset for all.")
assert.equal(display.historyExcerpt("There is news and the reset has landed and more is coming soon", 30),
    "…the reset has landed…")
assert.equal(display.historyExcerpt("A long introduction! No reset today.", 22), "…No reset today.")
assert.equal(display.historyExcerpt("This post has no room left", 12), "This post…")
assert.equal(display.historyExcerpt("👀👀👀👀👀", 4), "👀👀👀…")
assert.equal(display.localDay(new Date(2026, 11, 23, 23, 59, 59).getTime()), today)
for (let n = 0; n < 366; n++) {
    const end = Date.UTC(2024, 0, 1 + n)
    const cal = display.calendar([], end)
    assert.equal(cal.days[83].key, new Date(end).toISOString().slice(0, 10))
    assert.equal(new Set(cal.days.map(day => day.key)).size, 84)
    assert.equal(cal.days[83].column, cal.columns - 1)
    assert.ok(cal.columns === 12 || cal.columns === 13)
    assert.ok(cal.months.every((m, i) => m.column <= cal.columns - 2 &&
        (i === 0 || m.column >= cal.months[i - 1].column + 2)))
}
for (const file of ["TiboTrack.qml", "ResetDetails.qml", "ResetReminders.qml", "ResetHistory.qml"]) {
    const qml = fs.readFileSync(path.join(__dirname, "..", file), "utf8")
    for (const line of qml.split("\n").filter(line => /tooltipText:/.test(line))) {
        assert.match(line, /tooltipText: Display\.literal\(/)
    }
    for (const block of qml.matchAll(/PanelToolTip\s*\{([^}]*)\}/g)) {
        assert.match(block[1], /text: Display\.literal\(/)
    }
    if (file === "ResetReminders.qml") {
        assert.match(qml, /strings\.t\(postDeadline \? "deadlineReminder" : "reminderMessage"\)/)
        assert.match(qml, /String\(lead\), Display\.literal\(message\)/)
        assert.doesNotMatch(qml, /--interactive|reminder.*clear/)
    }
    if (file === "TiboTrack.qml") {
        assert.match(qml, /!readingCache && root\.liveEvent\.newDelivery && root\.setting\("notifyOnDelivery", false\)/)
        assert.match(qml, /Display\.literal\(stringsCatalog\.t\("title"\)\), Display\.literal\(stringsCatalog\.t\("deliveryNotice"\)\)/)
    }
}
