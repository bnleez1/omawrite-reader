import QtQuick
import QtQuick.Controls

// The notes a [[link]] being typed could lead to. The editor keeps the
// keyboard and steers this list with the arrow keys.
Popup {
    id: completer

    property var ui
    property var vaultApi
    property var results: []
    property int currentIndex: 0
    // Where "[[" starts in the document.
    property int anchorStart: -1

    focus: false
    modal: false
    padding: ui.scaledSize(4)
    width: ui.scaledSize(320)
    height: Math.min(ui.scaledSize(260), list.contentHeight + 2 * padding)
    closePolicy: Popup.CloseOnPressOutside | Popup.CloseOnEscape
    visible: false
    // No fade: window shortcuts wait while a popup is still on screen.
    enter: null
    exit: null

    background: Rectangle {
        radius: 8
        color: ui.panelColor
        border.color: Qt.alpha(ui.textColor, 0.15)
    }

    function update(query) {
        results = vaultApi ? vaultApi.linkCompletions(query, 12) : [];
        currentIndex = 0;
        if (results.length === 0)
            close();
        else if (!visible)
            open();
    }

    function move(step) {
        if (results.length > 0)
            currentIndex = (currentIndex + step + results.length) % results.length;
        list.positionViewAtIndex(currentIndex, ListView.Contain);
    }

    function current() {
        return currentIndex >= 0 && currentIndex < results.length ? results[currentIndex] : null;
    }

    signal picked(var row)

    contentItem: ListView {
        id: list
        objectName: "linkCompletions"
        clip: true
        model: completer.results
        boundsBehavior: Flickable.StopAtBounds

        delegate: Rectangle {
            id: entry
            required property var modelData
            required property int index
            width: list.width
            height: ui.scaledSize(28)
            radius: 5
            color: index === completer.currentIndex ? Qt.alpha(backend.themeAccent, 0.22) : "transparent"
            Label {
                anchors.left: parent.left
                anchors.right: folderLabel.left
                anchors.leftMargin: ui.scaledSize(8)
                anchors.rightMargin: ui.scaledSize(6)
                anchors.verticalCenter: parent.verticalCenter
                text: entry.modelData.name
                textFormat: Text.PlainText
                color: ui.textColor
                font.pixelSize: ui.scaledSize(13)
                elide: Text.ElideRight
            }
            Label {
                id: folderLabel
                anchors.right: parent.right
                anchors.rightMargin: ui.scaledSize(8)
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, parent.width / 2.5)
                text: entry.modelData.folder
                color: ui.mutedColor
                font.pixelSize: ui.scaledSize(11)
                elide: Text.ElideLeft
            }
            MouseArea {
                anchors.fill: parent
                onClicked: completer.picked(entry.modelData)
            }
        }
    }
}
