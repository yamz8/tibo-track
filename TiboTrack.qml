import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Display.js" as Display

BarWidget {
    id: root
    moduleName: "yamz8.tibo-track"
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    property bool opened: false
    property var liveEvent: ({})
    property double now: Date.now()
    readonly property bool automatic: setting("autoRefresh", true) === true
    readonly property string phase: Display.phase(liveEvent, now)
    readonly property bool timed: phase === "timed"
    readonly property double expires: Display.stateExpiry(liveEvent, phase)
    readonly property string durationText: Display.countdown(
        Display.remainingSeconds(liveEvent.target, now), stringsCatalog,
        function(value) { return Commons.I18n.formatNumber(value) })
    readonly property string icon: "󰔛"
    readonly property string scriptPath: decodeURIComponent(String(Qt.resolvedUrl("schedule.py")).slice(7))

    function open() {
        if (opened) return
        details.resetActions()
        now = Date.now()
        opened = true
    }
    function close() {
        opened = false
        // Schedule the next bar tick from the actual close time.
        now = Date.now()
    }
    function refresh() { fetch(false) }
    function loadSchedule() {
        if (bar) fetch(!automatic)
    }
    // The bar injects settings after attaching itself. Wait for both before
    // deciding whether startup may contact the feed.
    onBarChanged: if (bar) Qt.callLater(loadSchedule)
    onAutomaticChanged: if (bar && automatic) Qt.callLater(loadSchedule)

    function fetch(cachedOnly) {
        if (fetcher.running) return
        fetcher.readingCache = cachedOnly
        fetcher.command = ["python3", root.scriptPath].concat(cachedOnly ? ["--cached"] : [])
        fetcher.running = true
    }
    Translations { id: stringsCatalog; directory: Qt.resolvedUrl("i18n") }

    Timer {
        interval: 600000
        repeat: true
        running: root.bar !== null && root.automatic
        onTriggered: root.refresh()
    }

    Process {
        id: fetcher
        property bool readingCache: false
        stdout: StdioCollector { id: output; waitForEnd: true }
        onExited: function(code) {
            root.now = Date.now()
            try {
                if (code !== 0) throw new Error("Feed helper failed")
                root.liveEvent = JSON.parse(output.text)
                if (!readingCache && root.liveEvent.newDelivery && root.setting("notifyOnDelivery", false) === true) {
                    Quickshell.execDetached(["omarchy", "notification", "send", "-g", root.icon,
                        Display.literal(stringsCatalog.t("title")), Display.literal(stringsCatalog.t("deliveryNotice")),
                        "--exec", "omarchy-shell", "shell", "summon", root.moduleName])
                }
            } catch (e) {
                root.liveEvent = Object.assign({}, root.liveEvent, {failed: true})
            }
            if (readingCache && root.automatic) Qt.callLater(root.loadSchedule)
        }
    }

    Timer {
        running: root.timed || root.expires > root.now || (root.opened && (details.countUp || details.historyOpen))
        repeat: true
        interval: root.timed ? Display.tickInterval(root.liveEvent.target, root.now, root.opened)
            : details.countUp ? Display.nextMinute(root.liveEvent.archiveAt, root.now)
            : root.expires ? Math.max(16, Math.min(60000, root.expires - root.now)) : 60000
        onTriggered: root.now = Date.now()
    }

    WidgetButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        readonly property bool showTimer: root.timed && !root.vertical
        labelVisible: !showTimer
        fixedWidth: showTimer ? Math.ceil(timerLabel.implicitWidth + 2 * scaledHorizontalMargin) : -1
        text: root.timed ? root.icon + (root.vertical ? "\n" : " ") + Display.literal(
            root.vertical ? root.durationText.replace(/\s+/g, "\n") : root.durationText)
            : root.vertical ? root.icon : root.icon + " " + Display.literal(stringsCatalog.t(
                root.phase === "hinted" ? "hintShort" : root.phase === "delivered" ? "landedShort"
                : root.phase === "awaiting" ? "waitingShort"
                : root.phase === "delayed" ? "delayShort" : "shortName"))
        active: root.timed || root.expires > root.now
        activeColor: root.phase === "delivered" ? details.confirmedColor
            : root.phase === "hinted" || root.phase === "delayed" ? Commons.Color.warning
            : root.timed && details.remaining < 60 ? Commons.Color.urgent : Commons.Color.accent
        Accessible.role: Accessible.Button
        Accessible.name: stringsCatalog.t("barTooltip").arg(stringsCatalog.t("title")).arg(
            root.timed ? root.durationText : details.statusText)
        Accessible.onPressAction: triggerPress(Qt.LeftButton)
        pressFeedbackButtons: Qt.LeftButton
        tooltipText: Display.literal(stringsCatalog.t("barTooltip").arg(stringsCatalog.t("title"))
            .arg(details.postDeadline ? details.deadlineInfo
                 : details.countUp ? stringsCatalog.t("recorded").arg(details.announcementDate)
                                 : details.statusText))
        onPressed: function(mouseButton) {
            if (mouseButton === Qt.LeftButton) {
                if (root.opened) root.close()
                else root.open()
            }
        }

        Row {
            id: timerLabel
            visible: button.showTimer
            anchors.centerIn: parent
            height: button.height
            spacing: Style.spacing.sm
            scale: button.pressScale
            readonly property var fields: button.showTimer
                ? Display.durationFields(root.durationText, Commons.I18n.zeroDigit) : []

            OpticalGlyph {
                width: Style.bar.iconCanvas
                height: timerLabel.height
                text: root.icon
                fontFamily: button.fontFamily
                fontSize: button.fontSize
                paintedSize: Style.bar.iconSize
                color: button.activeColor
            }
            Repeater {
                model: timerLabel.fields.length
                Row {
                    required property int index
                    readonly property var field: timerLabel.fields[index]
                    height: timerLabel.height
                    spacing: Style.space(1)
                    FontMetrics { id: metrics; font: figures.font }
                    Text {
                        id: figures
                        text: parent.field ? parent.field.digits : ""
                        textFormat: Text.PlainText
                        font.family: button.fontFamily
                        font.pixelSize: button.fontSize
                        font.weight: Font.DemiBold
                        font.features: ({"tnum": 1})
                        color: button.activeColor
                        renderType: Text.QtRendering
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: (metrics.descent - metrics.ascent + metrics.tightBoundingRect("0").height) / 2
                    }
                    Text {
                        anchors.baseline: figures.baseline
                        text: parent.field ? parent.field.unit : ""
                        textFormat: Text.PlainText
                        font.family: button.fontFamily
                        font.pixelSize: Math.round(button.fontSize * 0.85)
                        color: button.foreground
                        opacity: 0.85
                        renderType: Text.QtRendering
                    }
                }
            }
        }
    }

    KeyboardPanel {
        id: popup
        anchorItem: root
        bar: root.bar
        owner: root
        open: root.opened
        focusTarget: details
        padding: Style.spacing.controlPaddingY
        contentWidth: fittedContentWidth(Style.space(388))
        contentHeight: fittedContentHeight(details.implicitHeight)
        ResetDetails {
            id: details
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Math.max(0, Style.spacing.controlPaddingX - popup.padding)
            eventData: root.liveEvent
            clockPattern: Display.clockPattern(root.bar && root.bar.layoutConfig, root.vertical)
            onDismiss: root.close()
            now: root.now
            strings: stringsCatalog
            busy: fetcher.running
            automatic: root.automatic
            notifyOnDelivery: root.setting("notifyOnDelivery", false) === true
            panelOpen: root.opened
            onRefresh: root.broadcast("refresh")
            onToggleAutomatic: {
                if (root.bar && root.bar.shell)
                    root.bar.shell.updateEntryInline(root.moduleName, Object.assign({}, root.settings, {autoRefresh: !root.automatic}))
            }
            onToggleDelivery: {
                if (root.bar && root.bar.shell)
                    root.bar.shell.updateEntryInline(root.moduleName, Object.assign({}, root.settings, {notifyOnDelivery: !details.notifyOnDelivery}))
            }
            onVisit: function(url) {
                Qt.openUrlExternally(url)
                root.close()
            }
        }
    }
}
