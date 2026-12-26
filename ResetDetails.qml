import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Display.js" as Display

Item {
    id: details
    required property var eventData
    required property double now
    required property var strings
    required property bool panelOpen
    required property bool automatic
    required property bool notifyOnDelivery
    required property bool busy
    property string clockPattern: ""
    readonly property var locale: Qt.locale(Commons.I18n.formatLocale)
    readonly property string timePattern: clockPattern || locale.timeFormat(Locale.ShortFormat)
    // Keep a 12-hour time and its day period together when the title wraps.
    readonly property string headerTimePattern: timePattern.replace(/ /g, "\u00a0")
    readonly property string dateTimePattern: locale.dateFormat(Locale.ShortFormat) + " " + timePattern
    property bool manualCheck: false
    property bool historyOpen: false
    readonly property bool hasHistory: Array.isArray(eventData.history)
    readonly property bool choosing: historyOpen && !!historyLoader.item && historyLoader.item.selected >= 0
    readonly property bool postDeadline: phase === "timed" && eventData.announcedDeadline === true
    readonly property int actionSize: Math.round(Math.max(Style.space(width < Style.space(260) ? 25 : 27),
        Style.font.icon + Style.space(10))) | 1
    readonly property int actionSpacing: Style.space(3)
    readonly property string phase: Display.phase(eventData, now)
    readonly property int remaining: Display.remainingSeconds(eventData.target, now)
    readonly property int elapsed: Display.elapsedSeconds(eventData.archiveAt, now)
    readonly property bool countUp: phase === "recorded" && elapsed >= 0
    readonly property string announcementDate: countUp
        ? new Date(eventData.archiveAt).toLocaleDateString(locale, "MMM d") : ""
    readonly property string statusText: {
        if (postDeadline) return strings.t("deadlineLocal").arg(
            new Date(eventData.target).toLocaleString(locale, "ddd " + headerTimePattern))
        if (phase === "timed") return localDeadline(eventData.target)
        if (phase === "day") return strings.t("dayOnly").arg(pacificDay(eventData.day))
        if (countUp) return strings.t("since")
        if (phase === "recorded") return strings.t("recorded").arg(pacificDay(eventData.archiveDate, true))
        if (phase === "delivered") return strings.t("delivered").arg(updatedStamp(eventData.delivered))
        return strings.t(busy && phase === "unchecked" ? "checking" : phase)
    }
    readonly property string deadlineInfo: postDeadline ? strings.t("announcedDeadline").arg(
        new Date(eventData.target).toLocaleString(locale, "ddd, MMM d " + timePattern)) : ""
    readonly property color confirmedColor: Qt.hsla(0.38, 0.48,
        Commons.Color.popups.background.hslLightness > 0.5 ? 0.31 : 0.68, 1)
    readonly property string profileUrl: "https://x.com/thsottiaux"
    readonly property var post: Display.postAction(eventData, phase)
    signal refresh()
    signal toggleAutomatic()
    signal visit(string url)
    signal toggleDelivery()
    signal dismiss()
    implicitHeight: clockView.implicitHeight

    function resetActions() {
        historyOpen = false
        reminders.reset()
        manualCheck = false
        checkFeedback.stop()
    }
    function toggleHistory() {
        if (choosing) {
            historyLoader.item.selected = -1
            return
        }
        reminders.reset()
        historyOpen = !historyOpen
    }
    onHasHistoryChanged: if (!hasHistory) historyOpen = false
    onPanelOpenChanged: if (!panelOpen) historyOpen = false
    Keys.onEscapePressed: {
        if (historyOpen) toggleHistory()
        else if (reminders.expanded) reminders.back()
        else dismiss()
    }
    onBusyChanged: {
        if (!busy && manualCheck) {
            manualCheck = false
            checkFeedback.restart()
        }
    }
    function localTime(ms) {
        return new Date(ms).toLocaleString(locale, dateTimePattern)
    }
    function updatedStamp(ms) {
        const date = new Date(ms)
        return date.toDateString() === new Date(now).toDateString()
            ? date.toLocaleTimeString(locale, timePattern)
            : localTime(ms)
    }
    function localDeadline(ms) {
        const date = new Date(ms)
        const today = new Date(now)
        const tomorrow = new Date(now)
        tomorrow.setDate(today.getDate() + 1)
        const time = date.toLocaleTimeString(locale, headerTimePattern)
        if (date.toDateString() === today.toDateString()) return strings.t("todayLocal").arg(time)
        if (date.toDateString() === tomorrow.toDateString()) return strings.t("tomorrowLocal").arg(time)
        return strings.t("resetDate").arg(localTime(ms))
    }
    function pacificDay(day, shortDate) {
        const parts = day.split("-").map(Number)
        const date = new Date(parts[0], parts[1] - 1, parts[2], 12)
        return date.toLocaleDateString(locale, parts[0] === new Date(now).getFullYear()
            ? (shortDate ? "MMM d" : "ddd, MMM d") : Locale.ShortFormat)
    }
    function recordInfo() {
        const scope = eventData.scope
        const audience = ["all", "paid", "affected"].indexOf(scope) >= 0 ? strings.t(scope) : scope
        const lines = []
        if (countUp) lines.push(strings.t("announced").arg(localTime(eventData.archiveAt)))
        if (audience) lines.push(eventData.kind === "banked" || eventData.kind === "regular"
            ? strings.t(eventData.kind).arg(audience) : audience)
        return lines.join("\n")
    }

    component Label: Text {
        width: parent.width
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
    }
    component ActionIcon: PanelActionButton {
        required property string actionName
        property string excerpt: ""
        property bool pointerOver: false
        onHovered: over => pointerOver = over
        onClicked: if (pointerOver) details.forceActiveFocus()
        foreground: Commons.Color.popups.text
        size: details.actionSize
        radius: Style.space(5)
        fontSize: Style.font.icon
        focusable: true
        tooltipText: Display.literal(excerpt ? "" : actionName)
        Accessible.role: Accessible.Button
        Accessible.name: actionName
        Accessible.description: Display.literal(excerpt)
        Accessible.onPressAction: if (enabled) clicked()
    }
    Timer { id: checkFeedback; interval: 2200 }
    function checkStatus(compact) {
        if (busy) return strings.t("checkingShort")
        if (eventData.failed)
            return !compact && eventData.checked && phase !== "offline"
                ? strings.t("cached").arg(updatedStamp(eventData.checked)) : strings.t("refreshFailed")
        if (checkFeedback.running && eventData.checked && now - eventData.checked < 60000)
            return strings.t("justChecked")
        if (!automatic) return strings.t("paused")
        if (eventData.signalFailed) return strings.t("signalsFailed")
        return eventData.checked ? strings.t("checked").arg(updatedStamp(eventData.checked)) : strings.t("autoChecks")
    }

    component FooterLink: Label {
        required property string hint
        property string tip: hint
        signal activate()
        width: implicitWidth
        wrapMode: Text.NoWrap
        activeFocusOnTab: true
        font.underline: linkHover.hovered || activeFocus
        color: font.underline ? Commons.Color.accent : Commons.Color.popups.text
        opacity: font.underline ? 1 : 0.75
        font.pixelSize: Style.font.bodySmall
        Accessible.role: Accessible.Link
        Accessible.name: hint
        Accessible.onPressAction: activate()
        Keys.onReturnPressed: activate()
        Keys.onEnterPressed: activate()
        Keys.onSpacePressed: activate()
        HoverHandler { id: linkHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: parent.activate() }
        PanelToolTip {
            visible: linkHover.hovered && parent.tip !== parent.text
            text: Display.literal(parent.tip)
        }
    }

    // Both views share the clock's natural size, including on narrow bars.
    Column {
        id: clockView
        width: parent.width
        spacing: Style.space(6)
        enabled: !details.historyOpen
        opacity: details.historyOpen ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }

        GridLayout {
            width: parent.width
            columns: width >= Style.space(210) ? 2 : 1
            columnSpacing: Style.space(6)
            rowSpacing: Style.space(4)
            Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.minimumHeight: details.actionSize
                verticalAlignment: Text.AlignVCenter
                font.pixelSize: Style.font.subtitle
                font.weight: Font.Medium
                color: details.phase === "delivered" ? details.confirmedColor
                    : details.phase === "awaiting" ? Commons.Color.accent
                    : details.phase === "hinted" || details.phase === "delayed" ? Commons.Color.warning : Commons.Color.popups.text
                text: details.statusText
                HoverHandler { id: statusHover }
                PanelToolTip {
                    visible: !details.historyOpen && statusHover.hovered && text.length > 0
                        && (details.postDeadline || ["recorded", "delivered", "delayed"].indexOf(details.phase) >= 0)
                    text: Display.literal(details.postDeadline ? details.deadlineInfo : details.recordInfo())
                }
            }
            Row {
                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                spacing: details.actionSpacing
                ActionIcon {
                    id: postButton
                    iconText: "󰏌"
                    actionName: details.post.key === "signalPost"
                        ? details.strings.t("signalPost").arg(details.updatedStamp(details.eventData.signalAt))
                        : details.strings.t(details.post.key)
                    excerpt: Display.postPreview(details.eventData, details.post)
                    onClicked: details.visit(details.post.url)
                    PanelToolTip {
                        id: preview
                        parent: details
                        x: clock.x
                        y: clock.y
                        width: clock.width
                        height: clock.height
                        visible: details.panelOpen && !details.historyOpen && postButton.visible && postButton.pointerOver && postButton.excerpt !== ""
                        text: Display.literal(postButton.excerpt)
                        background: Rectangle {
                            readonly property color paper: Util.mix(Commons.Color.popups.background, Commons.Color.accent, 0.095)
                            color: Qt.rgba(paper.r, paper.g, paper.b, 1)
                            radius: Style.space(7)
                            border.color: Util.mix(color, Commons.Color.popups.text, 0.13)
                        }
                        contentItem: Item {
                            Column {
                                anchors.centerIn: parent
                                width: parent.width - Style.space(26)
                                spacing: Style.space(6)
                                Label {
                                    id: previewTitle
                                    color: Commons.Color.accent
                                    font.weight: Font.DemiBold
                                    font.pixelSize: Style.font.bodySmall
                                    text: postButton.actionName
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }
                                Label {
                                    height: Math.min(implicitHeight, Math.max(0, preview.height - previewTitle.height - Style.space(22)))
                                    text: preview.text
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }
                ActionIcon {
                    iconText: reminders.saved.length ? "󰀡" : "󰀤"
                    actionName: details.strings.t(reminders.expanded ? "closeReminders" : "reminders")
                    foreground: reminders.saved.length || reminders.expanded
                        ? Commons.Color.accent : Commons.Color.popups.text
                    Accessible.expanded: reminders.expanded
                    onClicked: reminders.toggle()
                }
                ActionIcon {
                    iconText: "󰋚"
                    enabled: details.hasHistory
                    actionName: details.strings.t("historyHint")
                    onClicked: details.toggleHistory()
                }
            }
        }
        Row {
            id: clock
            width: parent.width
            spacing: Style.space(7)
            readonly property bool hasDays: details.countUp || details.remaining >= 86400
            readonly property int parts: hasDays && !details.countUp ? 4 : 3
            // Keep the popup and footer still when the days column drops away.
            readonly property real threeColumnWidth: (width - spacing * 2) / 3
            readonly property int faceHeight: 2 * Math.ceil(Math.min(Style.font.displayLarge * 1.4,
                Math.max(Style.font.displayLarge, threeColumnWidth * 0.38)))
            readonly property bool waiting: details.phase === "awaiting"
            readonly property color idleInk: Util.mix(Commons.Color.popups.background, Commons.Color.popups.text, 0.82)
            property real pulse: 1
            SequentialAnimation {
                running: clock.waiting && details.panelOpen && !details.historyOpen && Style.duration(200) > 0
                loops: Animation.Infinite
                onStopped: clock.pulse = 1
                PauseAnimation { duration: Style.duration(1540) }
                NumberAnimation {
                    target: clock; property: "pulse"; from: 1; to: 0.86
                    duration: Style.duration(190); easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: clock; property: "pulse"; from: 0.86; to: 1
                    duration: Style.duration(270); easing.type: Easing.OutCubic
                }
            }
            readonly property real tileWidth: (width - spacing * (parts - 1)) / parts
            readonly property var units: tileWidth < Style.space(64)
                ? ["daysShort", "hoursShort", "minutesShort", "secondsShort"]
                : ["daysUnit", "hoursUnit", "minutesUnit", "secondsUnit"]
            Repeater {
                model: clock.parts
                FlapTile {
                    required property int index
                    readonly property int part: index + (clock.hasDays ? 0 : 1)
                    width: clock.tileWidth
                    faceHeight: clock.faceHeight
                    rollover: part === 0 ? -1 : part === 1 ? 23 : 59
                    animated: details.panelOpen && !details.historyOpen
                    ascending: details.countUp
                    digitOpacity: clock.waiting ? clock.pulse : 1
                    accent: part === 3 && details.phase === "timed"
                    ink: details.phase === "delivered" ? details.confirmedColor
                        : details.countUp ? clock.idleInk
                        : accent || clock.waiting ? Commons.Color.accent : Commons.Color.popups.text
                    value: details.countUp ? Display.clockPart(details.elapsed, part)
                        : details.phase === "delivered" || clock.waiting ? 0 : details.phase === "timed"
                        ? Display.clockPart(details.remaining, part) : -1
                    unit: details.strings.t(clock.units[part])
                }
            }
        }
        ResetReminders {
            id: reminders
            width: parent.width
            visible: expanded
            strings: details.strings
            now: details.now
            panelOpen: details.panelOpen && !details.historyOpen
            automatic: details.automatic
            notifyOnDelivery: details.notifyOnDelivery
            deadline: details.phase === "timed" ? details.eventData.target : 0
            deadlineText: deadline ? details.localTime(deadline) : ""
            postDeadline: details.postDeadline
            locale: details.locale
            timePattern: details.timePattern
            onToggleDelivery: details.toggleDelivery()
        }
        GridLayout {
            id: footer
            visible: !reminders.expanded
            width: parent.width
            readonly property bool compact: width < Style.space(260)
            readonly property bool fits: Math.ceil(source.implicitWidth) + checks.implicitWidth + columnSpacing <= width
            columns: fits ? 2 : 1
            rowSpacing: Style.space(2)
            columnSpacing: Style.space(compact ? 5 : 8)
            FooterLink {
                id: source
                visible: footer.fits || reminders.nextAlert !== ""
                Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
                Layout.maximumWidth: footer.width
                elide: Text.ElideRight
                text: reminders.nextAlert || details.strings.t("account")
                hint: details.strings.t(reminders.nextAlert ? "reminders" : "profile")
                onActivate: {
                    if (reminders.nextAlert) reminders.toggle()
                    else details.visit(details.profileUrl)
                }
            }
            RowLayout {
                id: checks
                Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                Layout.fillWidth: false
                Layout.maximumWidth: footer.width
                spacing: details.actionSpacing
                FooterLink {
                    Layout.minimumWidth: 0
                    Layout.fillWidth: true
                    Layout.rightMargin: footer.compact ? 0 : Style.space(2)
                    horizontalAlignment: Text.AlignRight
                    elide: Text.ElideRight
                    text: details.checkStatus(footer.compact)
                    hint: details.strings.t(details.automatic ? "autoOn" : "autoOff")
                    tip: hint + "\n" + (details.eventData.updated && details.eventData.checked
                        ? details.strings.t("lastCheck").arg(details.localTime(details.eventData.checked))
                            .arg(details.localTime(details.eventData.updated)) : details.strings.t("via"))
                    color: font.underline ? Commons.Color.accent
                        : details.eventData.failed ? Commons.Color.warning : Commons.Color.popups.text
                    opacity: font.underline || details.eventData.failed ? 1 : 0.75
                    Accessible.role: Accessible.CheckBox
                    Accessible.checkable: true
                    Accessible.checked: details.automatic
                    Accessible.description: text
                    onActivate: details.toggleAutomatic()
                }
                ActionIcon {
                    iconText: "󰑐"
                    actionName: details.strings.t("refresh")
                    enabled: !details.busy
                    onClicked: {
                        details.manualCheck = true
                        details.refresh()
                    }
                }
                ActionIcon {
                    iconText: details.notifyOnDelivery ? "󰂞" : "󰂜"
                    foreground: details.notifyOnDelivery ? Commons.Color.accent : Commons.Color.popups.text
                    actionName: details.strings.t(details.notifyOnDelivery ? "muteDelivery" : "deliveryToggle")
                    tooltipText: Display.literal(actionName + (details.automatic ? ""
                        : "\n" + details.strings.t("manualDelivery")))
                    Accessible.role: Accessible.CheckBox
                    Accessible.checkable: true
                    Accessible.checked: details.notifyOnDelivery
                    Accessible.description: details.automatic ? "" : details.strings.t("manualDelivery")
                    onClicked: details.toggleDelivery()
                }
            }
        }
    }
    Loader {
        id: historyLoader
        anchors.fill: parent
        opacity: details.historyOpen ? 1 : 0
        enabled: details.historyOpen && details.panelOpen
        active: details.historyOpen || opacity > 0
        Behavior on opacity { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
        sourceComponent: ResetHistory {
            entries: details.eventData.history || []
            today: Display.localDay(details.now)
            locale: details.locale
            strings: details.strings
            onVisit: url => details.visit(url)
            onGoBack: details.toggleHistory()
        }
    }
}
