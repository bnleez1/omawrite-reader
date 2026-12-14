import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    objectName: "videoEmbeds"

    property var embeds: []
    property var cardYs: []
    property bool active: false
    property bool webEngineReady: false
    property color panelColor: "#181818"
    property color textColor: "#d0d0d0"
    property color mutedColor: "#8a8a8a"
    property color accentColor: "#428bca"
    property color borderColor: "#2a2a2a"
    property real textScale: 1.0

    signal openExternal(string url)
    signal fullscreenChanged(bool fullscreen)
    signal layoutRequested()

    function headerHeight() {
        return Math.round(36 * textScale);
    }

    function playerHeight() {
        return Math.max(200, Math.round(width * 9 / 16));
    }

    function cardHeights() {
        var result = [];
        var count = embeds ? embeds.length : 0;
        for (var i = 0; i < count; ++i) {
            var card = i < repeater.count ? repeater.itemAt(i) : null;
            var expanded = card ? card.expanded : true;
            result.push(headerHeight() + (expanded ? playerHeight() : 0));
        }
        return result;
    }

    function focusEmbed(index) {
        if (index < 0 || index >= repeater.count)
            return 0;
        var card = repeater.itemAt(index);
        if (!card)
            return 0;
        if (!card.expanded) {
            card.expanded = true;
            layoutRequested();
        }
        return card.y;
    }

    visible: active && embeds && embeds.length > 0
    onWidthChanged: if (visible) layoutRequested()
    onTextScaleChanged: if (visible) layoutRequested()

    Repeater {
        id: repeater
        model: root.embeds

        delegate: Rectangle {
            id: card
            property bool expanded: true
            readonly property var itemData: modelData
            readonly property real anchorY: index < root.cardYs.length ? Number(root.cardYs[index]) : -1
            readonly property string displayTitle: {
                var t = itemData.title ? String(itemData.title).trim() : "";
                var p = itemData.provider ? String(itemData.provider).trim() : "";
                if (t.length > 0 && p.length > 0 && t.toLowerCase().indexOf(p.toLowerCase()) < 0)
                    return p + " · " + t;
                return t.length > 0 ? t : p;
            }

            x: 0
            y: anchorY >= 0 ? Math.round(anchorY) : 0
            visible: anchorY >= 0
            width: root.width
            height: root.headerHeight() + (expanded ? root.playerHeight() : 0)
            radius: Math.round(6 * root.textScale)
            color: root.panelColor
            border.width: 1
            border.color: root.borderColor
            clip: true

            onExpandedChanged: root.layoutRequested()

            Column {
                id: cardColumn
                width: parent.width

                Item {
                    width: parent.width
                    height: root.headerHeight()

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Math.round(12 * root.textScale)
                        anchors.rightMargin: Math.round(8 * root.textScale)
                        spacing: Math.round(8 * root.textScale)

                        Label {
                            text: "▶"
                            color: root.accentColor
                            font.pixelSize: Math.round(12 * root.textScale)
                        }

                        Label {
                            Layout.fillWidth: true
                            text: card.displayTitle
                            color: root.textColor
                            font.pixelSize: Math.round(12 * root.textScale)
                            elide: Text.ElideRight
                        }

                        ToolButton {
                            text: qsTr("Open in Browser")
                            font.pixelSize: Math.round(11 * root.textScale)
                            implicitHeight: Math.round(26 * root.textScale)
                            contentItem: Label {
                                text: parent.text
                                font: parent.font
                                color: parent.hovered ? root.accentColor : root.mutedColor
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            background: Item {}
                            onClicked: root.openExternal(card.itemData.sourceUrl || card.itemData.embedUrl)
                        }

                        ToolButton {
                            text: card.expanded ? qsTr("Hide Video") : qsTr("Show Video")
                            font.pixelSize: Math.round(11 * root.textScale)
                            implicitHeight: Math.round(26 * root.textScale)
                            contentItem: Label {
                                text: parent.text
                                font: parent.font
                                color: parent.hovered ? root.accentColor : root.mutedColor
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            background: Item {}
                            onClicked: card.expanded = !card.expanded
                        }
                    }
                }

                Item {
                    width: parent.width
                    height: card.expanded ? root.playerHeight() : 0
                    visible: card.expanded
                    clip: true

                    Loader {
                        id: frameLoader
                        anchors.fill: parent
                        active: root.active && card.visible && card.expanded && root.webEngineReady
                        source: active ? "VideoWebFrame.qml" : ""
                        onLoaded: {
                            item.embedUrl = card.itemData.embedUrl;
                            item.frameBackground = root.panelColor;
                            item.fullscreenToggled.connect(function(fs) {
                                root.fullscreenChanged(fs);
                            });
                        }
                    }

                    Label {
                        anchors.centerIn: parent
                        visible: !root.webEngineReady
                        text: qsTr("Embedded video requires Qt WebEngine.")
                        color: root.mutedColor
                        font.pixelSize: Math.round(12 * root.textScale)
                    }
                }
            }
        }
    }
}
