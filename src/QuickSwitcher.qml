import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Ctrl+O with a vault open: find a note by name as you type.
Popup {
    id: switcher

    property var ui
    property var vaultApi
    property var results: []

    signal chosen(string absolute, bool newTab)
    signal createRequested(string name, bool newTab)

    modal: true
    focus: true
    padding: ui.scaledSize(10)
    width: Math.min(ui.scaledSize(640), ui.width - 80)
    height: Math.min(ui.scaledSize(460), ui.height - 120)
    x: Math.round((ui.width - width) / 2)
    y: Math.round(ui.height * 0.12)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    readonly property string query: field.text.trim()
    readonly property bool offerCreate: query.length > 0 && !results.some(function(row) {
        return row.name.toLowerCase() === query.toLowerCase();
    })

    background: Rectangle {
        radius: 10
        color: ui.panelColor
        border.color: Qt.alpha(ui.textColor, 0.12)
    }

    Overlay.modal: Rectangle { color: Qt.alpha(ui.pageColor, 0.45) }

    function refresh() {
        results = vaultApi ? vaultApi.quickSwitch(field.text, 60) : [];
        list.currentIndex = results.length > 0 ? 0 : (offerCreate ? 0 : -1);
    }

    function accept(newTab) {
        if (list.currentIndex >= 0 && list.currentIndex < results.length)
            chosen(results[list.currentIndex].absolute, newTab);
        else if (offerCreate)
            createRequested(query, newTab);
        close();
    }

    onAboutToShow: {
        field.text = "";
        refresh();
        field.forceActiveFocus();
    }

    contentItem: ColumnLayout {
        spacing: ui.scaledSize(8)

        TextField {
            id: field
            objectName: "quickSwitcherField"
            Layout.fillWidth: true
            placeholderText: qsTr("Find or create a note…")
            font.pixelSize: ui.scaledSize(15)
            selectByMouse: true
            onTextChanged: switcher.refresh()
            Keys.onPressed: function(event) {
                var count = switcher.results.length + (switcher.offerCreate ? 1 : 0);
                if (event.key === Qt.Key_Down || (event.key === Qt.Key_N && event.modifiers & Qt.ControlModifier)) {
                    list.currentIndex = Math.min(count - 1, list.currentIndex + 1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Up || (event.key === Qt.Key_P && event.modifiers & Qt.ControlModifier)) {
                    list.currentIndex = Math.max(0, list.currentIndex - 1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    if (event.modifiers & Qt.ShiftModifier && switcher.query.length > 0) {
                        switcher.createRequested(switcher.query, (event.modifiers & Qt.ControlModifier) !== 0);
                        switcher.close();
                    } else {
                        switcher.accept((event.modifiers & Qt.ControlModifier) !== 0);
                    }
                    event.accepted = true;
                }
            }
        }

        ListView {
            id: list
            objectName: "quickSwitcherList"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: switcher.results.length + (switcher.offerCreate ? 1 : 0)
            highlightMoveDuration: 0
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: Rectangle {
                id: entry
                required property int index
                readonly property bool create: index >= switcher.results.length
                readonly property var row: create ? null : switcher.results[index]
                width: list.width
                height: ui.scaledSize(entry.row && entry.row.folder.length > 0 ? 44 : 32)
                radius: 6
                color: ListView.isCurrentItem ? Qt.alpha(backend.themeAccent, 0.22) : "transparent"

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: ui.scaledSize(10)
                    anchors.rightMargin: ui.scaledSize(10)
                    anchors.verticalCenter: parent.verticalCenter
                    Label {
                        width: parent.width
                        text: entry.create ? qsTr("Create “%1”").arg(switcher.query) : entry.row.name
                        textFormat: Text.PlainText
                        color: ui.textColor
                        font.pixelSize: ui.scaledSize(14)
                        font.italic: entry.create
                        elide: Text.ElideRight
                    }
                    Label {
                        width: parent.width
                        visible: !entry.create && entry.row.folder.length > 0
                        text: entry.create ? "" : entry.row.folder
                        color: ui.mutedColor
                        font.pixelSize: ui.scaledSize(11)
                        elide: Text.ElideMiddle
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    onClicked: function(mouse) {
                        list.currentIndex = entry.index;
                        switcher.accept(mouse.button === Qt.MiddleButton
                                        || (mouse.modifiers & Qt.ControlModifier) !== 0);
                    }
                }
            }
        }

        Label {
            Layout.fillWidth: true
            text: qsTr("↑↓ to move · Enter to open · Ctrl+Enter in a new tab · Shift+Enter to create")
            color: ui.mutedColor
            font.pixelSize: ui.scaledSize(11)
            elide: Text.ElideRight
        }
    }
}
