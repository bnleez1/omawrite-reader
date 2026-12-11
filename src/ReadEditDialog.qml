import QtQuick
import QtQuick.Controls

// Asks before the first edit in read mode, which saves the document back as
// plain Markdown and so drops any HTML formatting it was written with.
Dialog {
    id: root

    property bool darkMode: true
    property color pageColor: darkMode ? "#101010" : "#f4f4f4"
    property color textColor: darkMode ? "#d0d0d0" : "#42464c"
    property color strongTextColor: darkMode ? "#eeeeee" : "#222324"
    property color activeButtonColor: "#428bca"
    property color activeButtonLabelColor: "#ffffff"
    property int containerWidth: 520
    property int containerHeight: 320
    property real textScale: 1

    signal editRequested()

    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    width: Math.min(Math.max(520, dialogButtons.implicitWidth + 40), containerWidth - 48)
    x: Math.round((containerWidth - width) / 2)
    y: Math.round((containerHeight - height) / 2)
    padding: 20

    onOpened: editButton.forceActiveFocus()

    Overlay.modal: Rectangle {
        color: Qt.rgba(root.pageColor.r, root.pageColor.g, root.pageColor.b, 0.8)
    }

    background: Rectangle {
        color: root.darkMode ? "#1a1a1a" : "#ffffff"
        border.color: root.darkMode ? "#343434" : "#d8d8d8"
        radius: 0
    }

    contentItem: Column {
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true
        spacing: 12

        Label {
            text: qsTr("Edit in read mode?")
            color: root.strongTextColor
            font.family: "IBM Plex Mono"
            font.pixelSize: Math.round(16 * root.textScale)
            font.bold: true
        }

        Label {
            width: parent.width
            text: qsTr("Edits made here are saved as plain Markdown. HTML formatting in this file, such as font sizes and colors, will be removed.")
            color: root.textColor
            wrapMode: Text.Wrap
            font.family: "IBM Plex Mono"
            font.pixelSize: Math.round(13 * root.textScale)
        }
    }

    footer: Item {
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true
        implicitHeight: dialogButtons.implicitHeight + 20

        Row {
            id: dialogButtons
            anchors.right: parent.right
            anchors.rightMargin: 20
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            SquareDialogButton {
                id: cancelButton
                objectName: "readEditCancelButton"
                text: qsTr("Cancel")
                darkMode: root.darkMode
                textScale: root.textScale
                labelColor: root.textColor
                activeColor: root.activeButtonColor
                activeLabelColor: root.activeButtonLabelColor
                KeyNavigation.left: editButton
                KeyNavigation.right: editButton
                KeyNavigation.tab: editButton
                KeyNavigation.backtab: editButton
                onClicked: root.close()
            }

            SquareDialogButton {
                id: editButton
                objectName: "readEditConfirmButton"
                text: qsTr("Edit as Markdown")
                primary: true
                darkMode: root.darkMode
                textScale: root.textScale
                activeColor: root.activeButtonColor
                activeLabelColor: root.activeButtonLabelColor
                KeyNavigation.left: cancelButton
                KeyNavigation.right: cancelButton
                KeyNavigation.tab: cancelButton
                KeyNavigation.backtab: cancelButton
                onClicked: {
                    root.close();
                    root.editRequested();
                }
            }
        }
    }
}
