import QtQuick
import QtQuick.Controls

// The notes open in this window, one tab each.
Rectangle {
    id: strip

    property var ui
    property var tabs: []
    property int current: 0
    property bool modified: false

    signal activated(int index)
    signal closeRequested(int index)
    signal openInHypeRequested(string path)
    signal copyUrlRequested(string path)

    color: ui.pageColor

    function title(path) {
        if (!path || path.length === 0)
            return qsTr("Untitled");
        var name = path.slice(path.lastIndexOf("/") + 1);
        return name.replace(/\.md$/i, "");
    }

    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: 1
        color: ui.mutedColor
        opacity: 0.2
    }

    ListView {
        id: list
        objectName: "tabList"
        anchors.fill: parent
        anchors.leftMargin: ui.scaledSize(8)
        anchors.rightMargin: ui.scaledSize(8)
        orientation: ListView.Horizontal
        clip: true
        spacing: ui.scaledSize(2)
        model: strip.tabs
        currentIndex: strip.current
        boundsBehavior: Flickable.StopAtBounds
        onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)

        delegate: Rectangle {
            id: tab
            required property var modelData
            required property int index
            readonly property bool active: index === strip.current
            width: Math.min(ui.scaledSize(220), label.implicitWidth + closeButton.width + ui.scaledSize(30))
            height: list.height
            color: active ? ui.panelColor : (hit.containsMouse ? Qt.alpha(ui.textColor, 0.05) : "transparent")
            radius: 6

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: parent.radius
                color: parent.color
            }

            Label {
                id: label
                anchors.left: parent.left
                anchors.leftMargin: ui.scaledSize(12)
                anchors.right: closeButton.left
                anchors.rightMargin: ui.scaledSize(6)
                anchors.verticalCenter: parent.verticalCenter
                text: (tab.active && strip.modified ? "• " : "") + strip.title(tab.modelData.path)
                color: ui.textColor
                opacity: tab.active ? 1 : 0.6
                font.pixelSize: ui.scaledSize(12)
                elide: Text.ElideRight
            }

            MouseArea {
                id: hit
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onClicked: function(mouse) {
                    if (mouse.button === Qt.MiddleButton)
                        strip.closeRequested(tab.index);
                    else if (mouse.button === Qt.RightButton) {
                        tabContextMenu.tabIndex = tab.index;
                        tabContextMenu.tabPath = tab.modelData.path || "";
                        tabContextMenu.popup(tab, mouse.x, mouse.y);
                    } else
                        strip.activated(tab.index);
                }
            }

            FooterIconButton {
                id: closeButton
                anchors.right: parent.right
                anchors.rightMargin: ui.scaledSize(8)
                anchors.verticalCenter: parent.verticalCenter
                size: ui.scaledSize(12)
                iconName: "close"
                iconColor: ui.mutedColor
                visible: strip.tabs.length > 1 && (tab.active || hit.containsMouse || containsMouseHint.containsMouse)
                onClicked: strip.closeRequested(tab.index)
                MouseArea {
                    id: containsMouseHint
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.NoButton
                }
            }
        }
    }

    Menu {
        id: tabContextMenu
        property int tabIndex: -1
        property string tabPath: ""
        readonly property bool isMarkdown: /\.(md|markdown)$/i.test(tabPath)
        readonly property bool hasPath: tabPath.length > 0

        MenuItem {
            text: qsTr("Copy URL")
            visible: tabContextMenu.hasPath
            height: visible ? implicitHeight : 0
            onTriggered: strip.copyUrlRequested(tabContextMenu.tabPath)
        }
        MenuItem {
            text: qsTr("Open in Hype")
            visible: tabContextMenu.isMarkdown
            height: visible ? implicitHeight : 0
            onTriggered: strip.openInHypeRequested(tabContextMenu.tabPath)
        }
        MenuItem {
            text: qsTr("Close Tab")
            visible: strip.tabs.length > 1
            height: visible ? implicitHeight : 0
            onTriggered: strip.closeRequested(tabContextMenu.tabIndex)
        }
    }
}
