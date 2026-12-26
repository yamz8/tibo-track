import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Display.js" as Display

Item {
    id: history
    required property var entries
    required property double today
    required property var strings
    required property var locale
    signal visit(string url)
    signal goBack()
    readonly property var calendar: Display.calendar(entries, today)
    readonly property int total: calendar.regular + calendar.banked
    readonly property string rangeText: strings.t("historyRange")
        .arg(formatDay(calendar.days[0].key)).arg(formatDay(calendar.days[83].key))
    readonly property color regular: Commons.Color.accent
    readonly property color banked: Qt.hsla((regular.hslHue + 0.41) % 1, 0.47,
        paper.hslLightness > 0.5 ? 0.31 : 0.64, 1)
    readonly property color neutral: Util.mix(paper, Commons.Color.popups.text, 0.125)
    readonly property color subdued: Util.mix(paper, Commons.Color.popups.text, 0.67)
    readonly property bool compact: width < Style.space(275)
    property int selected: -1
    property int hovered: -1
    property int focused: -1
    property string highlightKind: ""
    readonly property int highlighted: hovered >= 0 ? hovered : focused
    readonly property var highlightedDay: highlighted >= 0 && calendar.days[highlighted].items.length
        ? calendar.days[highlighted] : null

    readonly property color paper: Commons.Color.popups.background
    Accessible.name: strings.t("history")
    onCalendarChanged: {
        if (selected >= 0 && calendar.days[selected].items.length < 2) selected = -1
    }
    onTodayChanged: selected = -1
    onSelectedChanged: {
        hovered = -1
        focused = -1
        highlightKind = ""
    }

    function formatDay(key, format) {
        const p = key.split("-").map(Number)
        return new Date(p[0], p[1] - 1, p[2], 12).toLocaleDateString(locale, format || "MMM d")
    }
    function audience(item) {
        const scope = item.scope
        return ["all", "paid", "affected"].indexOf(scope) >= 0
            ? strings.t(scope) : scope ? scope.replace(/\+/g, ", ") : strings.t("unknownScope")
    }
    function describe(item) {
        return strings.t(item.kind).arg(audience(item))
    }
    function shortDescription(item) {
        return strings.t("historyDay").arg(strings.t(item.kind === "banked" ? "bankedLabel" : "regularLabel"))
            .arg(audience(item))
    }
    function resetCount(count) {
        return strings.tn("historyAmount", count).arg(Commons.I18n.formatNumber(count))
    }
    function tip(index) {
        if (index < 0) return ""
        const day = calendar.days[index]
        const date = formatDay(day.key, "ddd, MMM d")
        if (!day.items.length) return date + " · " + strings.t("noRecords")
        const lines = day.items.map(item => describe(item) + "\n" + (item.summary || strings.t("announcementMissing")))
        return date + "\n" + lines.join("\n")
    }
    function openPost(item) {
        const url = Display.postUrl(item.post)
        if (url) visit(url)
    }
    function activateDay(index) {
        const items = calendar.days[index].items
        if (items.length === 1) openPost(items[0])
        else if (items.length > 1) selected = index
    }

    component Copy: Text {
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        color: Commons.Color.popups.text
        textFormat: Text.PlainText
    }
    component PostText: Column {
        required property var post
        property bool emphasized: false
        readonly property color tint: post.kind === "banked" ? history.banked : history.regular
        spacing: Style.space(2)
        Copy {
            width: parent.width
            color: parent.tint
            font.weight: Font.Medium
            text: history.describe(parent.post)
            elide: Text.ElideRight
        }
        Copy {
            width: parent.width
            opacity: parent.emphasized ? 0.94 : 0.82
            text: parent.post.summary || history.strings.t("announcementMissing")
            wrapMode: Text.Wrap
            maximumLineCount: 1
            elide: Text.ElideRight
        }
    }
    Item {
        id: back
        anchors.left: parent.left
        anchors.leftMargin: -Style.space(6)
        y: -Style.space(4)
        width: Style.space(24)
        height: Style.space(23)
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: history.strings.t(history.selected < 0 ? "backToClock" : "backToHistory")
        Accessible.onPressAction: history.goBack()
        Keys.onReturnPressed: history.goBack()
        Keys.onEnterPressed: history.goBack()
        Keys.onSpacePressed: history.goBack()
        HoverHandler { id: backHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: history.goBack() }
        Copy {
            anchors.centerIn: parent
            text: Commons.I18n.rightToLeft ? "→" : "←"
            font.pixelSize: Style.space(15)
            color: backHover.hovered || back.activeFocus ? Commons.Color.accent : Commons.Color.popups.text
        }
    }
    Item {
        id: overview
        anchors.fill: parent
        visible: history.selected < 0
        Item {
            id: grid
            anchors.right: parent.right
            anchors.rightMargin: -Style.space(3)
            readonly property int count: history.calendar.columns
            readonly property real stepX: width / grid.count
            readonly property real stepY: (height - topInset) / 7
            readonly property real topInset: Style.space(22)
            function columnX(column) {
                return Math.round(stepX * (LayoutMirroring.enabled ? count - column : column))
            }
            width: parent.width - Style.space(29)
            height: foot.y - Style.space(history.compact ? 8 : 14)
            Repeater {
                model: history.calendar.months
                Copy {
                    required property var modelData
                    x: grid.columnX(modelData.column) + (LayoutMirroring.enabled ? -width - Style.space(5) : Style.space(5))
                    y: grid.topInset - Style.space(21)
                    width: grid.stepX * 2
                    text: history.formatDay(modelData.key, "MMM")
                    font.pixelSize: Style.font.bodySmall
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Style.space(7)
                    color: history.subdued
                }
            }
            Repeater {
                model: 3
                Copy {
                    required property int index
                    anchors.right: grid.left
                    anchors.rightMargin: Style.space(7)
                    width: Style.space(26)
                    horizontalAlignment: Text.AlignLeft
                    y: Math.round(grid.topInset + (2 * index + 0.5) * grid.stepY - height / 2)
                    text: history.locale.dayName((2 * index + 1) % 7, Locale.ShortFormat)
                    font.pixelSize: Style.font.caption
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Style.space(7)
                    color: history.highlightedDay && history.highlightedDay.row === index * 2
                        ? Commons.Color.popups.text : history.subdued
                }
            }
            Repeater {
                model: history.calendar.days
                Item {
                    id: cell
                    required property int index
                    required property var modelData
                    readonly property int count: modelData.items.length
                    readonly property bool hot: count > 0 && history.highlighted === index
                    readonly property bool muted: history.highlightKind !== "" && count > 0
                        && !modelData.items.some(item => item.kind === history.highlightKind)
                    readonly property int start: grid.columnX(modelData.column)
                    readonly property int end: grid.columnX(modelData.column + 1)
                    x: Math.min(start, end)
                    y: Math.round(grid.topInset + grid.stepY * modelData.row)
                    width: Math.abs(end - start)
                    height: Math.round(grid.topInset + grid.stepY * (modelData.row + 1)) - y
                    activeFocusOnTab: count > 0
                    onActiveFocusChanged: {
                        if (activeFocus) history.focused = index
                        else if (history.focused === index) history.focused = -1
                    }
                    Accessible.role: count ? Accessible.Link : Accessible.StaticText
                    Accessible.name: Display.literal(history.tip(index))
                    Accessible.onPressAction: history.activateDay(index)
                    Keys.onReturnPressed: history.activateDay(index)
                    Keys.onEnterPressed: history.activateDay(index)
                    Keys.onSpacePressed: history.activateDay(index)
                    HoverHandler {
                        enabled: cell.count > 0
                        cursorShape: Qt.PointingHandCursor
                        onHoveredChanged: {
                            if (hovered) history.hovered = cell.index
                            else if (history.hovered === cell.index) history.hovered = -1
                        }
                    }
                    TapHandler { enabled: cell.count > 0; onTapped: history.activateDay(cell.index) }
                    Item {
                        anchors.centerIn: parent
                        width: Math.max(Style.space(4), Math.round(grid.stepX - Style.space(history.compact ? 5 : 9)))
                        opacity: cell.muted ? 0.24 : 1
                        Behavior on opacity { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
                        height: Math.max(Style.space(4), Math.round(grid.stepY - Style.space(history.compact ? 3 : 4)))
                        Rectangle {
                            anchors.fill: parent
                            radius: Style.space(3)
                            color: cell.count === 0 ? history.neutral : cell.count > 1 ? "transparent"
                                : cell.modelData.items[0].kind === "banked" ? history.banked : history.regular
                        }
                        Repeater {
                            model: cell.count > 1 ? 2 : 0
                            Rectangle {
                                required property int index
                                width: parent.width
                                height: Math.floor((parent.height - 1) / 2)
                                y: index === 0 ? 0 : parent.height - height
                                radius: Style.space(1)
                                readonly property string kind: cell.modelData.items[index].kind
                                color: kind === "banked" ? history.banked : history.regular
                                opacity: !cell.muted && history.highlightKind && history.highlightKind !== kind ? 0.24 : 1
                            }
                        }
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: cell.hot ? -1 : 0
                            radius: Style.space(3)
                            color: "transparent"
                            border.width: 1
                            border.color: Commons.Color.popups.text
                            visible: cell.hot || cell.index === 83
                        }
                    }
                }
            }
        }
        // Wait for the pointer to settle before replacing the summary.
        Timer {
            id: dwell
            interval: 250
            readonly property var candidate: history.highlightedDay
            property var preview: null
            onCandidateChanged: {
                preview = null
                if (candidate) restart()
                else stop()
            }
            onTriggered: preview = candidate
        }
        Item {
            id: foot
            width: parent.width
            height: Math.max(Style.space(37), heading.implicitHeight + metrics.height + Style.space(4))
            anchors.bottom: parent.bottom
            readonly property var day: dwell.preview
            readonly property var post: day && day.items.length === 1 ? day.items[0] : null
            onDayChanged: reveal.restart()
            NumberAnimation {
                id: reveal
                target: foot
                property: "opacity"
                from: 0.45
                to: 1
                duration: Style.duration(110)
                easing.type: Easing.OutCubic
            }
            Copy {
                id: stamp
                anchors.right: parent.right
                anchors.baseline: heading.baseline
                width: Math.min(implicitWidth, parent.width * 0.5)
                elide: Text.ElideRight
                text: foot.day ? history.formatDay(foot.day.key, "ddd, MMM d") : history.rangeText
                color: history.subdued
            }
            Copy {
                id: heading
                anchors.left: parent.left
                anchors.right: stamp.left
                anchors.rightMargin: Style.space(6)
                font.pixelSize: history.compact ? Style.font.body : Style.font.subtitle
                font.weight: Font.Medium
                color: !foot.post ? Commons.Color.popups.text
                    : foot.post.kind === "banked" ? history.banked : history.regular
                text: foot.post ? history.shortDescription(foot.post)
                    : history.resetCount(foot.day ? foot.day.items.length : history.total)
                elide: Text.ElideRight
            }
            Row {
                id: keyRow
                anchors.bottom: parent.bottom
                spacing: Style.space(history.compact ? 14 : 24)
                visible: !foot.day
                // Ignore incidental hover while the view opens.
                Timer { id: entering; interval: 100; running: true }
                Repeater {
                    model: 2
                    Row {
                        id: legend
                        required property int index
                        readonly property string kind: index ? "banked" : "regular"
                        readonly property int amount: index ? history.calendar.banked : history.calendar.regular
                        spacing: Style.space(7)
                        opacity: history.highlightKind && history.highlightKind !== kind ? 0.52 : 1
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Style.space(7)
                            height: width
                            radius: width / 2
                            color: legend.index ? history.banked : history.regular
                        }
                        Copy {
                            width: Math.min(implicitWidth, (foot.width - keyRow.spacing) / 2 - Style.space(14))
                            text: history.strings.tn(legend.index ? "bankedCount" : "regularCount", legend.amount)
                                .arg(Commons.I18n.formatNumber(legend.amount))
                            opacity: 0.82
                            elide: Text.ElideRight
                        }
                        HoverHandler {
                            enabled: legend.amount > 0
                            onHoveredChanged: {
                                if (hovered && !entering.running) history.highlightKind = legend.kind
                                else if (history.highlightKind === legend.kind) history.highlightKind = ""
                            }
                        }
                    }
                }
            }
            FontMetrics {
                id: metrics
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
            }
            Copy {
                anchors.bottom: parent.bottom
                width: parent.width
                opacity: 0.85
                elide: Text.ElideRight
                text: {
                    if (!foot.day) return ""
                    if (!foot.post) {
                        const items = foot.day.items
                        if (items.length !== 2 || history.compact) return history.strings.t("choosePost")
                        return history.strings.t("splitSummary").arg(history.shortDescription(items[0]))
                            .arg(history.shortDescription(items[1]))
                    }
                    const limit = Math.floor(width / metrics.advanceWidth("0"))
                    return Display.historyExcerpt(foot.post.summary, limit) || history.strings.t("announcementMissing")
                }
            }
        }
    }
    Copy {
        visible: history.selected >= 0
        anchors.left: parent.left
        anchors.leftMargin: Style.space(28)
        text: visible ? history.formatDay(history.calendar.days[history.selected].key, "ddd, MMM d") : ""
        font.pixelSize: Style.font.subtitle
        font.weight: Font.Medium
    }
    // Distinct links for dates with more than one reset.
    ListView {
        id: choices
        anchors.fill: parent
        anchors.topMargin: Style.space(25)
        visible: history.selected >= 0
        clip: true
        model: visible ? history.calendar.days[history.selected].items : []
        boundsBehavior: Flickable.StopAtBounds
        delegate: Rectangle {
            id: option
            required property int index
            required property var modelData
            readonly property bool hotRow: optionHover.hovered || activeFocus
            width: ListView.view.width
            height: ListView.view.height / 2
            activeFocusOnTab: true
            radius: Style.space(4)
            color: hotRow ? Util.mix(history.paper, description.tint, 0.10) : "transparent"
            Behavior on color { ColorAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }
            Accessible.role: Accessible.Link
            Accessible.name: Display.literal(history.describe(modelData) + " " + modelData.summary)
            Accessible.onPressAction: history.openPost(modelData)
            Keys.onReturnPressed: history.openPost(modelData)
            Keys.onEnterPressed: history.openPost(modelData)
            Keys.onSpacePressed: history.openPost(modelData)
            HoverHandler { id: optionHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: history.openPost(option.modelData) }
            Rectangle {
                visible: option.index > 0
                height: 1
                x: Style.space(8)
                width: parent.width - x * 2
                color: history.neutral
            }
            Rectangle {
                anchors.left: parent.left
                anchors.leftMargin: Style.space(9)
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(3)
                height: description.height - Style.space(4)
                radius: width / 2
                color: description.tint
            }
            PostText {
                id: description
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: Style.space(21)
                anchors.right: parent.right
                anchors.rightMargin: Style.space(34)
                post: option.modelData
                emphasized: option.hotRow
            }
            Copy {
                anchors.right: parent.right
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                color: option.hotRow ? description.tint : history.subdued
                text: "↗"
                font.pixelSize: Style.font.subtitle
            }
        }
    }
}
