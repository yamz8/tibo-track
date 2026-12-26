import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Display.js" as Display

Column {
    id: reminders
    required property var strings
    required property var locale
    required property string timePattern
    required property double deadline
    required property double now
    required property string deadlineText
    required property bool postDeadline
    required property bool panelOpen
    required property bool automatic
    required property bool notifyOnDelivery
    signal toggleDelivery()

    property bool expanded: false
    property bool editing: false
    property string feedback: ""
    property var saved: []
    readonly property var rows: Display.reminderRows(saved, deadline)
    readonly property int rowHeight: Math.max(Style.space(30), Style.font.body + Style.space(12))
    readonly property string nextAlert: !saved.length ? "" : saved.length === 1
        ? strings.t("nextAlert").arg(stamp(saved[0].at))
        : strings.t("moreAlerts").arg(stamp(saved[0].at)).arg(Commons.I18n.formatNumber(saved.length - 1))
    readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("reminders.py")).slice(7))
    readonly property bool submitting: worker.queued !== null || (worker.running && worker.action !== "list")

    function stamp(ms) {
        const when = new Date(ms)
        return when.toDateString() === new Date(now).toDateString()
            ? when.toLocaleTimeString(locale, timePattern)
            : when.toLocaleString(locale, "MMM d " + timePattern)
    }
    function reset() {
        expanded = false
        editing = false
        feedback = ""
        list.contentY = 0
    }
    function toggle() {
        if (expanded) reset()
        else {
            expanded = true
            refresh()
        }
    }
    function back() {
        if (editing) {
            editing = false
            feedback = ""
            custom.forceActiveFocus()
        } else reset()
    }
    function refresh() {
        if (panelOpen && !worker.running) request("list", [])
    }
    function request(action, args) {
        if (worker.running) {
            // A click can arrive while a background list refresh is in flight.
            if (worker.action === "list" && !worker.queued && action !== "list")
                worker.queued = {action, args}
            return
        }
        worker.action = action
        worker.command = ["python3", "-B", helper, action].concat(args)
        worker.running = true
    }
    function schedule(lead) {
        if (!Display.reminderMinutes(deadline, Date.now(), lead)) {
            feedback = "reminderTooLate"
            return
        }
        feedback = ""
        const message = strings.t(postDeadline ? "deadlineReminder" : "reminderMessage").arg(deadlineText)
        request("add", [String(deadline), String(lead), Display.literal(message)])
    }
    function editCustom() {
        editing = true
        input.text = String(Math.max(1, Math.min(10, Math.floor((deadline - Date.now()) / 60000) - 1)))
        input.forceActiveFocus()
        input.selectAll()
    }
    onDeadlineChanged: {
        editing = false
        feedback = ""
        if (panelOpen) refresh()
    }
    onEditingChanged: if (!editing && input.activeFocus) reminders.forceActiveFocus()
    onPanelOpenChanged: if (panelOpen) refresh()

    // Only reconcile pending native timers while the panel is on screen.
    Timer {
        interval: 15000
        running: reminders.panelOpen && reminders.saved.length > 0
        repeat: true
        onTriggered: reminders.refresh()
    }
    Timer {
        interval: 5000
        running: reminders.feedback !== ""
        onTriggered: reminders.feedback = ""
    }
    Process {
        id: worker
        property string action: ""
        property var queued: null
        stdout: StdioCollector { id: reply; waitForEnd: true }
        onExited: function(code) {
            try {
                if (code !== 0) throw new Error("Reminder command failed")
                const result = JSON.parse(reply.text)
                if (!Array.isArray(result) || result.length > 128) throw new Error("Invalid reminder list")
                if (JSON.stringify(result) !== JSON.stringify(reminders.saved)) reminders.saved = result
                if (action === "add") reminders.editing = false
                if (action !== "list" || reminders.feedback === "listFailed") reminders.feedback = ""
            } catch (e) {
                reminders.feedback = action === "list" ? "listFailed"
                    : action === "cancel" ? "cancelFailed" : "reminderFailed"
                if (action !== "list") Qt.callLater(reminders.refresh)
            }
            if (queued) {
                const next = queued
                queued = null
                if (next.action !== "add" || Number(next.args[0]) === reminders.deadline)
                    Qt.callLater(reminders.request, next.action, next.args)
            }
        }
    }

    component Caption: Text {
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        color: Commons.Color.popups.text
        textFormat: Text.PlainText
        elide: Text.ElideRight
        anchors.verticalCenter: parent.verticalCenter
    }
    component ReminderRow: CursorSurface {
        id: row
        readonly property bool hovered: over.hovered
        signal activate()
        width: reminders.width
        height: reminders.rowHeight
        borderSpec: Border.none()
        foreground: Commons.Color.popups.text
        hasCursor: enabled && (hovered || activeFocus)
        fill: activeFocus ? Style.focusFillFor(foreground, accent) : Style.hoverFillFor(foreground, accent)
        opacity: enabled ? 1 : 0.42
        activeFocusOnTab: enabled
        Accessible.role: Accessible.Button
        Accessible.onPressAction: if (enabled) activate()
        Keys.onReturnPressed: activate()
        Keys.onEnterPressed: activate()
        Keys.onSpacePressed: activate()
        HoverHandler { id: over; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: row.activate() }
    }
    component Option: ReminderRow {
        id: option
        required property string title
        required property string hint
        required property string symbol
        property string atTime: ""
        property bool checked: false
        Accessible.name: hint
        Caption {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(3)
            anchors.right: time.left
            anchors.rightMargin: Style.space(6)
            text: option.title
        }
        Caption {
            id: time
            anchors.right: icon.left
            anchors.rightMargin: Style.space(12)
            color: option.checked ? Commons.Color.accent : Commons.Color.popups.text
            opacity: option.checked ? 1 : 0.72
            text: option.atTime
            font.pixelSize: reminders.width < Style.space(280) ? Style.font.bodySmall : Style.font.body
        }
        Caption {
            id: icon
            anchors.right: parent.right
            width: Style.space(20)
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: Style.font.subtitle
            color: option.checked ? Commons.Color.accent : Commons.Color.popups.text
            text: option.checked ? (cancelHover.hovered ? "×" : "✓") : option.symbol
            HoverHandler { id: cancelHover; enabled: option.checked; cursorShape: Qt.PointingHandCursor }
        }
        PanelToolTip {
            visible: option.checked && option.hovered
            text: Display.literal(option.hint)
        }
    }

    Flickable {
        id: list
        width: parent.width
        height: Math.min(contentHeight, reminders.rowHeight * 4)
        visible: height > 0
        contentHeight: choices.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        Column {
            id: choices
            width: list.width
            Repeater {
                model: reminders.rows
                Option {
                    required property var modelData
                    checked: !!modelData.timer
                    title: modelData.deadline !== reminders.deadline ? reminders.strings.t("previousReset")
                        : modelData.lead === 0 ? reminders.strings.t(reminders.postDeadline ? "atDeadline" : "atReset")
                        : reminders.strings.t("beforeReset").arg(Commons.I18n.formatNumber(modelData.lead))
                    atTime: reminders.stamp(modelData.at)
                    symbol: "+"
                    hint: reminders.strings.t(checked ? "cancelAt" : "addAt").arg(atTime)
                    enabled: !reminders.submitting && (checked || Display.reminderMinutes(reminders.deadline,
                        reminders.now, modelData.lead) > 0)
                    onActiveFocusChanged: if (activeFocus) {
                        if (y < list.contentY) list.contentY = y
                        if (y + height > list.contentY + list.height) list.contentY = y + height - list.height
                    }
                    onActivate: {
                        if (checked) reminders.request("cancel", [modelData.timer])
                        else reminders.schedule(modelData.lead)
                    }
                }
            }
        }
    }
    Option {
        id: custom
        visible: reminders.deadline > 0 && !reminders.editing
        enabled: !reminders.submitting && Display.reminderMinutes(reminders.deadline, reminders.now, 1) > 0
        title: reminders.strings.t("customReminder")
        hint: title
        symbol: Commons.I18n.rightToLeft ? "‹" : "›"
        onActivate: reminders.editCustom()
    }
    Item {
        id: editor
        width: parent.width
        height: reminders.rowHeight
        visible: reminders.editing && reminders.deadline > 0
        readonly property int lead: Number(input.text)
        readonly property bool valid: lead > 0 && Display.reminderMinutes(reminders.deadline, reminders.now, lead) > 0
        function submit() {
            if (valid) reminders.schedule(lead)
            else reminders.feedback = "reminderTooLate"
        }
        TextField {
            id: input
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(34 + 8 * Math.max(0, text.length - 2))
            height: parent.height - Style.space(5)
            foreground: Commons.Color.popups.text
            horizontalPadding: Style.space(3)
            verticalPadding: 0
            horizontalAlignment: TextInput.AlignHCenter
            inputMethodHints: Qt.ImhDigitsOnly
            validator: RegularExpressionValidator { regularExpression: /[0-9]{0,6}/ }
            Accessible.name: reminders.strings.t("minutesBefore")
            onTextEdited: reminders.feedback = ""
            onAccepted: editor.submit()
            Keys.onEscapePressed: reminders.back()
        }
        Caption {
            anchors.left: input.right
            anchors.leftMargin: Style.space(6)
            anchors.right: proposed.left
            anchors.rightMargin: Style.space(4)
            text: reminders.strings.t("minutesBefore")
        }
        Caption {
            id: proposed
            anchors.right: submitButton.left
            anchors.rightMargin: Style.space(8)
            opacity: 0.72
            text: editor.valid ? reminders.stamp(reminders.deadline - editor.lead * 60000) : ""
            font.pixelSize: reminders.width < Style.space(280) ? Style.font.bodySmall : Style.font.body
        }
        PanelActionButton {
            id: submitButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            size: reminders.rowHeight - Style.space(4)
            iconText: "↵"
            enabled: !reminders.submitting && editor.valid
            foreground: Commons.Color.popups.text
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: reminders.strings.t("addAt").arg(proposed.text)
            onClicked: editor.submit()
        }
    }
    ReminderRow {
        id: delivery
        visible: !reminders.deadline || reminders.notifyOnDelivery
        Accessible.role: Accessible.CheckBox
        Accessible.name: deliveryLabel.text
        Accessible.description: reminders.automatic ? "" : reminders.strings.t("manualDelivery")
        Accessible.checkable: true
        Accessible.checked: reminders.notifyOnDelivery
        onActivate: reminders.toggleDelivery()
        Caption {
            id: deliveryLabel
            anchors.left: parent.left
            anchors.leftMargin: Style.space(3)
            anchors.right: deliverySwitch.left
            anchors.rightMargin: Style.space(8)
            text: reminders.strings.t(reminders.width < Style.space(300) ? "deliveryShort" : "deliveryToggle")
        }
        ToggleSwitch {
            id: deliverySwitch
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: Style.space(3)
            interactive: false
            foreground: delivery.foreground
            trackHeight: Style.space(16)
            checked: reminders.notifyOnDelivery
        }
    }
    Text {
        visible: delivery.visible && !reminders.automatic
        width: parent.width
        leftPadding: Style.space(3)
        rightPadding: leftPadding
        color: Commons.Color.popups.text
        opacity: 0.72
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: reminders.strings.t("manualDelivery")
    }
    Text {
        width: parent.width
        visible: reminders.feedback !== ""
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        color: Commons.Color.warning
        text: reminders.feedback ? reminders.strings.t(reminders.feedback) : ""
    }
}
