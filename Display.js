// Shared shell controls can render rich text. Keep their labels literal.
function literal(value) {
    return String(value).replace(/&/g, "＆").replace(/</g, "‹").replace(/>/g, "›")
}

function phase(event, now) {
    if (event.target && event.target > now) return "timed"
    if (event.target && event.expires > now) return "awaiting"
    if (event.day && event.expires > now) return "day"
    if (event.delivered <= now && event.deliveredUntil > now) return "delivered"
    if (event.hintUntil > now || event.signalUntil > now) return "hinted"
    if (event.delayUntil > now) return "delayed"
    if (event.failed) return "offline"
    if (event.archiveDate) return "recorded"
    if (event.target || event.day) return "elapsed"
    return event.checked ? "empty" : "unchecked"
}

function stateExpiry(event, current) {
    switch (current) {
    case "day":
    case "awaiting": return event.expires
    case "delivered": return event.deliveredUntil
    case "hinted": return event.hintUntil || event.signalUntil
    case "delayed": return event.delayUntil
    default: return 0
    }
}

function postUrl(id, signal) {
    return typeof id === "string" && /^[0-9]{1,20}$/.test(id)
        ? (signal ? "https://x.com/i/status/" : "https://x.com/thsottiaux/status/") + id : ""
}

// Use UTC for calendar arithmetic only. The archive supplies calendar dates,
// and the final square represents the viewer's local day, including across DST.
function localDay(now) {
    const date = new Date(now)
    return Date.UTC(date.getFullYear(), date.getMonth(), date.getDate())
}

function calendar(records, today) {
    const dayMs = 86400000
    const start = today - 83 * dayMs
    const offset = (new Date(start).getUTCDay() + 6) % 7
    const columns = Math.ceil((offset + 84) / 7)
    const days = [], months = []
    const byDate = new Map()
    for (let i = 0; i < 84; ++i) {
        const date = new Date(start + i * dayMs)
        const column = Math.floor((i + offset) / 7)
        const key = date.toISOString().slice(0, 10)
        const cell = {key, column, row: (i + offset) % 7, items: []}
        byDate.set(key, cell)
        days.push(cell)
        if (i === 0 || date.getUTCDate() === 1) {
            // Avoid colliding month names on the two partial weeks.
            const labelColumn = Math.min(column + (i && cell.row >= 4 ? 1 : 0), columns - 2)
            if (months.length && labelColumn - months[months.length - 1].column < 2)
                months.pop()
            months.push({key, column: labelColumn})
        }
    }
    const seen = new Set()
    let regular = 0, banked = 0
    for (const item of records.slice(0, 128)) {
        if (!item || !postUrl(item.post) || seen.has(item.post)) continue
        const cell = byDate.get(item.date)
        if (!cell || (item.kind !== "banked" && item.kind !== "regular")) continue
        seen.add(item.post)
        cell.items.push(item)
        if (item.kind === "banked") ++banked
        else ++regular
    }
    return {days, months, columns, regular, banked}
}

// Prefer a complete clause about the reset when the post won't fit on one line.
function historyExcerpt(summary, limit) {
    const text = (summary || "").replace(/\s+/g, " ").trim()
    if (Array.from(text).length <= limit) return text
    const clauses = text.split(/(?:[.!?]\s+|\s+(?:and|but)\s+)/i)
    const clause = clauses.find(part => /\bresets?\b/i.test(part))
    if (clause && !text.startsWith(clause)) {
        const excerpt = "…" + clause + (text.endsWith(clause) ? "" : "…")
        if (Array.from(excerpt).length <= limit) return excerpt
    }
    const prefix = Array.from(text).slice(0, Math.max(0, limit - 1)).join("")
    return (prefix.replace(/\s+\S*$/, "") || prefix) + "…"
}

function postAction(event, current) {
    if (current === "delivered" && postUrl(event.deliveryPost))
        return {key: "deliveryPost", url: postUrl(event.deliveryPost)}
    if (["timed", "day", "awaiting", "elapsed"].indexOf(current) >= 0 && postUrl(event.post))
        return {key: "post", url: postUrl(event.post)}
    if (current === "hinted" && postUrl(event.hintPost))
        return {key: "hintPost", url: postUrl(event.hintPost)}
    if (current !== "delayed" && postUrl(event.signalPost))
        return {key: "signalPost", url: postUrl(event.signalPost, true)}
    if (postUrl(event.archivePost))
        return {key: "archivePost", url: postUrl(event.archivePost)}
    return {key: "profile", url: "https://x.com/thsottiaux"}
}

// Only preview the post the button will actually open. A newer signal may
// coexist with a different scheduled announcement or delivery confirmation.
function postPreview(event, action) {
    if (action.url === postUrl(event.signalPost, true) || action.url === postUrl(event.signalPost))
        return event.signalPreview || ""
    if (action.url === postUrl(event.archivePost)) return event.archivePreview || ""
    return ""
}

// Follow the bar clock's hour cycle without copying its day, seconds, or
// vertical line breaks. A date-only clock leaves the choice to the locale.
function clockPattern(layout, vertical) {
    for (const section of ["center", "left", "right"]) {
        const entries = layout && layout[section]
        if (!Array.isArray(entries)) continue
        const clock = entries.find(entry => entry && entry.id === "omarchy.clock")
        if (!clock) continue
        const format = String((vertical && clock.verticalFormat) || clock.format || "HH:mm")
            .replace(/'[^']*'?/g, "")
        if (!/[hH]/.test(format)) return ""
        return /ap/i.test(format) ? "h:mm AP" : "HH:mm"
    }
    return ""
}

function remainingSeconds(target, now) {
    return target > now ? Math.ceil((target - now) / 1000) : 0
}

function elapsedSeconds(start, now) {
    return Number.isFinite(start) && start > 0 && start <= now ? Math.floor((now - start) / 1000) : -1
}

function nextMinute(start, now) {
    return Math.max(16, 60000 - (now - start) % 60000)
}

// Wake when the displayed value changes. The closed bar drops the seconds
// field until the final minute, so 2:00 becomes 1m at 1:59, not at 1:00.
function tickInterval(target, now, opened) {
    const seconds = remainingSeconds(target, now)
    if (!seconds) return 60000
    const boundary = opened || seconds < 60 ? seconds : Math.floor(seconds / 60) * 60
    return Math.max(16, target - now - (boundary - 1) * 1000)
}

function clockPart(seconds, part) {
    switch (part) {
    case 0: return Math.floor(seconds / 86400)
    case 1: return Math.floor(seconds / 3600) % 24
    case 2: return Math.floor(seconds / 60) % 60
    default: return seconds % 60
    }
}

function reminderMinutes(deadline, now, leadMinutes) {
    if (!Number.isFinite(deadline) || !Number.isFinite(now)
            || !Number.isInteger(leadMinutes) || leadMinutes < 0 || leadMinutes > 999999)
        return 0
    const delay = (deadline - now) / 60000 - leadMinutes
    return delay >= 1 ? Math.ceil(delay) : 0
}

// A saved alert replaces its preset. Keep alerts for a changed announcement
// available for explicit removal, without silently moving them to a new date.
function reminderRows(saved, deadline) {
    const rows = saved.slice()
    if (deadline) {
        for (const lead of [15, 5, 0]) {
            if (!saved.some(row => row.deadline === deadline && row.lead === lead))
                rows.push({deadline, lead, at: deadline - lead * 60000})
        }
    }
    return rows.sort((a, b) => a.at - b.at)
}

function countdown(seconds, strings, number) {
    // Keep the bar and its anchored popup steady through 10 → 09 and 01m → 59s.
    function twoDigits(value) {
        return (value < 10 ? number(0) : "") + number(value)
    }
    if (seconds < 60) return strings.t("seconds").arg(twoDigits(seconds))
    const minutes = Math.floor(seconds / 60)
    if (minutes >= 1440)
        return strings.t("daysHours").arg(number(Math.floor(minutes / 1440))).arg(twoDigits(Math.floor(minutes / 60) % 24))
    if (minutes >= 60)
        return strings.t("hoursMinutes").arg(number(Math.floor(minutes / 60))).arg(twoDigits(minutes % 60))
    return strings.t("minutes").arg(twoDigits(minutes))
}

// Unit suffixes can contain several characters. Keep localized digits together.
function durationFields(text, zeroDigit) {
    const zero = (zeroDigit || "0").charCodeAt(0)
    return text.trim().split(/\s+/).map(word => {
        let i = 0
        while (i < word.length && word.charCodeAt(i) >= zero && word.charCodeAt(i) < zero + 10) ++i
        return {digits: word.slice(0, i), unit: word.slice(i)}
    })
}
