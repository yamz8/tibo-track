import QtQuick
import qs.Commons
import qs.Commons as Commons

Rectangle {
    id: tile
    required property int value
    required property string unit
    required property bool animated
    required property bool accent
    required property int faceHeight
    required property int rollover
    property bool ascending: false
    property real digitOpacity: 1
    property int lastValue: -1
    property int previous: -1
    property real angle: 180
    readonly property bool canFlip: animated && flipOut.duration > 0
    required property color ink
    readonly property color paper: Util.mix(Commons.Color.popups.background, Commons.Color.accent,
        value < 0 ? 0.06 : accent ? 0.14 : 0.095)
    readonly property color upperPaper: Util.mix(paper, Commons.Color.popups.text, 0.022)
    color: paper
    radius: Style.space(7)
    implicitHeight: faceHeight + caption.implicitHeight + Style.space(10)
    Accessible.role: Accessible.StaticText
    Accessible.name: digits(value) + " " + unit

    function digits(value) {
        if (value < 0) return "––"
        return (value < 10 ? Commons.I18n.formatNumber(0) : "") + Commons.I18n.formatNumber(value)
    }
    Component.onCompleted: lastValue = value
    onCanFlipChanged: if (!canFlip) flip.stop()
    onValueChanged: {
        const tick = ascending
            ? value === lastValue + 1 || (value === 0 && lastValue === rollover)
            : value === lastValue - 1 || (lastValue === 0 && value === rollover)
        if (lastValue >= 0 && value >= 0 && tick && canFlip) {
            previous = lastValue
            flip.restart()
        } else {
            flip.stop()
        }
        lastValue = value
    }
    SequentialAnimation {
        id: flip
        onStopped: tile.angle = 180
        // The outgoing flap turns at constant speed. OutCubic starts at
        // three times its average speed, so 1:3 keeps the hinge continuous.
        NumberAnimation {
            id: flipOut
            target: tile
            property: "angle"
            from: 0
            to: 90
            duration: Style.duration(65)
            easing.type: Easing.Linear
        }
        NumberAnimation {
            target: tile
            property: "angle"
            from: 90
            to: 180
            duration: Style.duration(195)
            easing.type: Easing.OutCubic
        }
    }

    component Numeral: Text {
        required property int number
        x: tile.radius
        width: Math.max(1, face.width - 2 * x)
        height: tile.faceHeight
        text: tile.digits(number)
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        font.family: Style.font.family
        font.features: ({ "tnum": 1 })
        font.pixelSize: Math.min(Style.font.displayLarge * (number < 0 ? 1.4 : 2), face.width * 0.61)
        minimumPixelSize: Math.min(Style.font.body, font.pixelSize)
        fontSizeMode: Text.HorizontalFit
        font.weight: Font.DemiBold
        color: number < 0 ? Util.mix(tile.paper, tile.ink, 0.62) : tile.ink
        opacity: tile.digitOpacity
        Accessible.ignored: true
    }
    component Half: Rectangle {
        required property bool lower
        required property int number
        property real shade: 0
        width: face.width
        height: tile.faceHeight / 2
        y: lower ? height : 0
        clip: true
        color: lower ? tile.paper : tile.upperPaper
        Numeral {
            number: parent.number
            y: parent.lower ? -parent.height : 0
            opacity: tile.digitOpacity * (1 - parent.shade)
        }
    }

    Item {
        id: face
        width: parent.width
        height: tile.faceHeight
        Rectangle {
            width: parent.width
            height: parent.height / 2
            topLeftRadius: tile.radius
            topRightRadius: tile.radius
            color: tile.upperPaper
        }
        // Paint one uninterrupted numeral at rest, even at fractional display scales.
        Numeral { number: tile.value }
        // Leave the card edge and any unchanged tens digit perfectly still.
        Item {
            id: flap
            visible: flip.running
            clip: true
            readonly property bool onesOnly: tile.value < 100
                && Math.floor(tile.previous / 10) === Math.floor(tile.value / 10)
            x: onesOnly ? face.width / 2 : tile.radius
            width: face.width - x - tile.radius
            height: face.height
            Half { x: -flap.x; lower: true; number: tile.previous }
            Half {
                x: -flap.x
                lower: tile.angle >= 90
                number: lower ? tile.value : tile.previous
                shade: 0.3 * Math.sin(tile.angle * Math.PI / 180)
                transform: Rotation {
                    origin.x: flap.x + flap.width / 2
                    origin.y: tile.angle < 90 ? tile.faceHeight / 2 : 0
                    axis { x: 1; y: 0; z: 0 }
                    angle: tile.angle < 90 ? -tile.angle : 180 - tile.angle
                }
            }
        }
    }
    Text {
        id: caption
        anchors.top: face.bottom
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: tile.unit
        textFormat: Text.PlainText
        color: tile.ink
        opacity: tile.accent ? 1 : 0.82
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.capitalization: Font.AllUppercase
        font.letterSpacing: Style.space(1)
        Accessible.ignored: true
    }
    Rectangle {
        anchors.fill: parent
        radius: tile.radius
        color: "transparent"
        border.width: 1
        border.color: Util.mix(tile.upperPaper, tile.ink, tile.accent ? 0.22 : 0.10)
    }
}
