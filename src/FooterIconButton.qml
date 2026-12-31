import QtQuick
import QtQuick.Controls
import QtQuick.Window

Item {
    id: control

    property string iconName
    property color iconColor: "#666666"
    property string tooltip
    property color tooltipColor: "#22221f"
    property color tooltipTextColor: "#d0d0d0"
    // The icons are drawn on a 16-pixel grid and scaled to this size.
    property real size: 16
    property bool interactive: true
    property bool hovered: false

    signal clicked()

    width: size
    height: size

    // Its own tooltip, since Material's is always the same dark grey.
    ToolTip {
        id: tip
        visible: (hitArea.containsMouse || control.hovered) && control.tooltip.length > 0
        text: control.tooltip
        background: Rectangle {
            radius: 4
            color: control.tooltipColor
        }
        contentItem: Text {
            text: tip.text
            font: tip.font
            color: control.tooltipTextColor
        }
    }

    Canvas {
        id: iconCanvas

        // Canvas rasterizes one surface pixel per logical pixel and gets
        // upscaled blurry on hidpi screens. Draw at the physical size and
        // scale the item back down so surface pixels match screen pixels.
        readonly property real dpr: Screen.devicePixelRatio
        width: control.width * dpr
        height: control.height * dpr
        transformOrigin: Item.TopLeft
        scale: 1 / dpr
        onDprChanged: requestPaint()

        onPaint: {
            var context = getContext("2d");
            context.setTransform(1, 0, 0, 1, 0, 0);
            context.clearRect(0, 0, width, height);
            var unit = dpr * control.size / 16;
            context.setTransform(unit, 0, 0, unit, 0, 0);
            context.strokeStyle = control.iconColor;
            context.lineWidth = 1.4;
            context.lineCap = "round";
            context.lineJoin = "round";
            context.beginPath();
            if (control.iconName === "save") {
                context.moveTo(2.5, 2.5);
                context.lineTo(10.5, 2.5);
                context.lineTo(13.5, 5.5);
                context.lineTo(13.5, 13.5);
                context.lineTo(2.5, 13.5);
                context.closePath();
                context.moveTo(5.5, 2.5);
                context.lineTo(5.5, 6);
                context.lineTo(10, 6);
                context.lineTo(10, 2.5);
                context.moveTo(4.5, 13.5);
                context.lineTo(4.5, 9.5);
                context.lineTo(11.5, 9.5);
                context.lineTo(11.5, 13.5);
            } else if (control.iconName === "font") {
                context.moveTo(3, 13.5);
                context.lineTo(8, 2.5);
                context.lineTo(13, 13.5);
                context.moveTo(5, 9.5);
                context.lineTo(11, 9.5);
            } else if (control.iconName === "read") {
                // An open book.
                context.moveTo(8, 4.5);
                context.bezierCurveTo(6.5, 3.2, 4.5, 3, 2, 3.5);
                context.lineTo(2, 12.5);
                context.bezierCurveTo(4.5, 12, 6.5, 12.2, 8, 13.5);
                context.bezierCurveTo(9.5, 12.2, 11.5, 12, 14, 12.5);
                context.lineTo(14, 3.5);
                context.bezierCurveTo(11.5, 3, 9.5, 3.2, 8, 4.5);
                context.lineTo(8, 13.5);
            } else if (control.iconName === "edit") {
                // A pencil.
                context.moveTo(2.5, 13.5);
                context.lineTo(3.2, 10.6);
                context.lineTo(10.8, 3);
                context.lineTo(13, 5.2);
                context.lineTo(5.4, 12.8);
                context.closePath();
                context.moveTo(9.3, 4.5);
                context.lineTo(11.5, 6.7);
            } else if (control.iconName === "panel-left" || control.iconName === "panel-right") {
                // A window with its side panel ruled off.
                context.moveTo(2.5, 3);
                context.lineTo(13.5, 3);
                context.lineTo(13.5, 13);
                context.lineTo(2.5, 13);
                context.closePath();
                var edge = control.iconName === "panel-left" ? 6.5 : 9.5;
                context.moveTo(edge, 3);
                context.lineTo(edge, 13);
            } else if (control.iconName === "files") {
                // Two stacked pages.
                context.moveTo(5.5, 2.5);
                context.lineTo(13.5, 2.5);
                context.lineTo(13.5, 11);
                context.moveTo(2.5, 5);
                context.lineTo(11, 5);
                context.lineTo(11, 13.5);
                context.lineTo(2.5, 13.5);
                context.closePath();
            } else if (control.iconName === "search") {
                context.arc(7, 7, 4.2, 0, Math.PI * 2);
                context.moveTo(10.2, 10.2);
                context.lineTo(13.8, 13.8);
            } else if (control.iconName === "vault-tools") {
                context.rect(2.5, 4.5, 11, 9);
                context.moveTo(2.5, 7.5);
                context.lineTo(13.5, 7.5);
                context.moveTo(5.5, 2.5);
                context.lineTo(5.5, 5.5);
                context.moveTo(10.5, 2.5);
                context.lineTo(10.5, 5.5);
            } else if (control.iconName === "table") {
                context.rect(2.5, 3.5, 11, 9);
                context.moveTo(2.5, 6.5);
                context.lineTo(13.5, 6.5);
                context.moveTo(2.5, 9.5);
                context.lineTo(13.5, 9.5);
                context.moveTo(8, 3.5);
                context.lineTo(8, 12.5);
            } else if (control.iconName === "recent") {
                context.arc(8, 8, 5.5, 0, Math.PI * 2);
                context.moveTo(8, 4.7);
                context.lineTo(8, 8);
                context.lineTo(10.5, 9.5);
            } else if (control.iconName === "template") {
                context.rect(3, 2.5, 10, 11);
                context.moveTo(5, 5.5);
                context.lineTo(11, 5.5);
                context.moveTo(5, 8);
                context.lineTo(11, 8);
                context.moveTo(5, 10.5);
                context.lineTo(8, 10.5);
            } else if (control.iconName === "bookmark") {
                context.moveTo(4, 2.5);
                context.lineTo(12, 2.5);
                context.lineTo(12, 13.5);
                context.lineTo(8, 10.5);
                context.lineTo(4, 13.5);
                context.closePath();
            } else if (control.iconName === "new-note") {
                // A page with a plus.
                context.moveTo(9.5, 2.5);
                context.lineTo(3, 2.5);
                context.lineTo(3, 13.5);
                context.lineTo(13, 13.5);
                context.lineTo(13, 6);
                context.moveTo(12.5, 1.5);
                context.lineTo(12.5, 5.5);
                context.moveTo(10.5, 3.5);
                context.lineTo(14.5, 3.5);
            } else if (control.iconName === "new-folder") {
                context.moveTo(2.5, 13);
                context.lineTo(2.5, 3.5);
                context.lineTo(6.5, 3.5);
                context.lineTo(8.5, 5.5);
                context.lineTo(13.5, 5.5);
                context.lineTo(13.5, 13);
                context.closePath();
                context.moveTo(8, 7.5);
                context.lineTo(8, 11.5);
                context.moveTo(6, 9.5);
                context.lineTo(10, 9.5);
            } else if (control.iconName === "collapse") {
                // Two chevrons closing on a line.
                context.moveTo(5, 2.5);
                context.lineTo(8, 5.5);
                context.lineTo(11, 2.5);
                context.moveTo(5, 13.5);
                context.lineTo(8, 10.5);
                context.lineTo(11, 13.5);
                context.moveTo(3, 8);
                context.lineTo(13, 8);
            } else if (control.iconName === "expand") {
                // Two chevrons opening from a line.
                context.moveTo(5, 5.5);
                context.lineTo(8, 2.5);
                context.lineTo(11, 5.5);
                context.moveTo(5, 10.5);
                context.lineTo(8, 13.5);
                context.lineTo(11, 10.5);
                context.moveTo(3, 8);
                context.lineTo(13, 8);
            } else if (control.iconName === "outline") {
                context.moveTo(2.5, 3.5);
                context.lineTo(13.5, 3.5);
                context.moveTo(5.5, 8);
                context.lineTo(13.5, 8);
                context.moveTo(8.5, 12.5);
                context.lineTo(13.5, 12.5);
            } else if (control.iconName === "links") {
                // Two chain links.
                context.moveTo(7, 5);
                context.lineTo(8.6, 3.4);
                context.bezierCurveTo(10, 2, 12.6, 2, 13.4, 3.4);
                context.bezierCurveTo(14.2, 4.6, 14, 6.2, 12.6, 7.4);
                context.lineTo(11, 9);
                context.moveTo(9, 11);
                context.lineTo(7.4, 12.6);
                context.bezierCurveTo(6, 14, 3.4, 14, 2.6, 12.6);
                context.bezierCurveTo(1.8, 11.4, 2, 9.8, 3.4, 8.6);
                context.lineTo(5, 7);
                context.moveTo(6, 10);
                context.lineTo(10, 6);
            } else if (control.iconName === "properties") {
                // A tag.
                context.moveTo(2.5, 2.5);
                context.lineTo(8, 2.5);
                context.lineTo(13.5, 8);
                context.lineTo(8, 13.5);
                context.lineTo(2.5, 8);
                context.closePath();
                context.moveTo(6, 5.2);
                context.arc(5.4, 5.4, 0.8, 0, Math.PI * 2);
            } else if (control.iconName === "tasks") {
                // A checkbox with a check mark.
                context.moveTo(2.5, 3.5);
                context.lineTo(13.5, 3.5);
                context.lineTo(13.5, 13.5);
                context.lineTo(2.5, 13.5);
                context.closePath();
                context.moveTo(5.2, 8.6);
                context.lineTo(7.2, 10.6);
                context.lineTo(11, 6.4);
            } else if (control.iconName === "hype") {
                // A presentation slide on a stand with a play triangle.
                context.rect(2, 3, 12, 8);
                context.moveTo(8, 11);
                context.lineTo(8, 13.5);
                context.moveTo(5.5, 13.5);
                context.lineTo(10.5, 13.5);
                context.moveTo(6.8, 5.2);
                context.lineTo(10.2, 7);
                context.lineTo(6.8, 8.8);
                context.closePath();
            } else if (control.iconName === "close") {
                context.moveTo(4, 4);
                context.lineTo(12, 12);
                context.moveTo(12, 4);
                context.lineTo(4, 12);
            } else {
                context.moveTo(2.5, 13);
                context.lineTo(2.5, 3.5);
                context.lineTo(6.5, 3.5);
                context.lineTo(8.5, 5.5);
                context.lineTo(13.5, 5.5);
                context.lineTo(13.5, 13);
                context.closePath();
            }
            context.stroke();
        }

        Connections {
            target: control
            function onIconColorChanged() { iconCanvas.requestPaint(); }
            function onIconNameChanged() { iconCanvas.requestPaint(); }
            function onSizeChanged() { iconCanvas.requestPaint(); }
        }
    }

    MouseArea {
        id: hitArea
        visible: control.interactive
        enabled: control.interactive
        anchors.centerIn: parent
        width: control.size * 1.75
        height: control.size * 1.75
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: control.clicked()
    }
}
