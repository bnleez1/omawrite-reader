import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Column {
    id: root
    objectName: "videoEmbeds"

    property var embeds: []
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

    function focusEmbed(index) {
        if (index < 0 || index >= repeater.count)
            return 0;
        var card = repeater.itemAt(index);
        if (!card)
            return 0;
        card.expanded = true;
        return card.y;
    }

    visible: active && embeds && embeds.length > 0
    spacing: Math.round(16 * textScale)

    Repeater {
        id: repeater
        model: root.embeds

        delegate: Rectangle {
            id: card
            property bool expanded: true
            readonly property var itemData: modelData
            readonly property string displayTitle: {
                var t = itemData.title ? String(itemData.title).trim() : "";
                var p = itemData.provider ? String(itemData.provider).trim() : "";
                if (t.length > 0 && p.length > 0 && t.toLowerCase().indexOf(p.toLowerCase()) < 0)
                    return p + " · " + t;
                return t.length > 0 ? t : p;
            }

            width: root.width
            height: cardColumn.implicitHeight
            radius: Math.round(6 * root.textScale)
            color: root.panelColor
            border.width: 1
            border.color: root.borderColor
            clip: true

            Column {
                id: cardColumn
                width: parent.width

                Item {
                    width: parent.width
                    height: Math.round(36 * root.textScale)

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
                    height: card.expanded ? Math.max(200, Math.round(width * 9 / 16)) : 0
                    visible: card.expanded
                    clip: true

                    Loader {
                        id: frameLoader
                        anchors.fill: parent
                        active: root.active && card.expanded && root.webEngineReady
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
