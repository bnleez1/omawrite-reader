import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Asks for a name (a new note or folder), or only for a yes (moving to trash).
Popup {
    id: prompt

    property var ui
    property string title
    property string message
    property string acceptText: qsTr("Create")
    property bool askName: true
    property string initialText
    // What the answer is for, kept by whoever opened the prompt.
    property var context: ({})

    signal accepted(string text, var context)

    modal: true
    focus: true
    padding: ui.scaledSize(18)
    width: Math.min(ui.scaledSize(420), ui.width - 80)
    x: Math.round((ui.width - width) / 2)
    y: Math.round(ui.height * 0.2)
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside

    background: Rectangle {
        radius: 10
        color: ui.panelColor
        border.color: Qt.alpha(ui.textColor, 0.12)
    }
    Overlay.modal: Rectangle { color: Qt.alpha(ui.pageColor, 0.45) }

    function ask(titleText, messageText, withName, initial, acceptLabel, extra) {
        title = titleText;
        message = messageText;
        askName = withName;
        initialText = initial || "";
        acceptText = acceptLabel || qsTr("Create");
        context = extra || {};
        open();
    }

    function finish() {
        if (askName && field.text.trim().length === 0)
            return;
        var text = field.text.trim();
        var extra = context;
        close();
        accepted(text, extra);
    }

    onAboutToShow: {
        field.text = initialText;
        if (askName) {
            field.forceActiveFocus();
            field.selectAll();
        } else {
            acceptButton.forceActiveFocus();
        }
    }

    contentItem: ColumnLayout {
        spacing: ui.scaledSize(12)

        Label {
            Layout.fillWidth: true
            text: prompt.title
            color: ui.textColor
            font.pixelSize: ui.scaledSize(16)
            font.bold: true
            wrapMode: Text.Wrap
        }
        Label {
            Layout.fillWidth: true
            visible: prompt.message.length > 0
            text: prompt.message
            color: ui.mutedColor
            font.pixelSize: ui.scaledSize(13)
            wrapMode: Text.Wrap
        }
        TextField {
            id: field
            objectName: "namePromptField"
            Layout.fillWidth: true
            visible: prompt.askName
            selectByMouse: true
            font.pixelSize: ui.scaledSize(14)
            Keys.onReturnPressed: prompt.finish()
            Keys.onEnterPressed: prompt.finish()
        }
        RowLayout {
            Layout.alignment: Qt.AlignRight
            spacing: ui.scaledSize(8)
            Button {
                text: qsTr("Cancel")
                flat: true
                onClicked: prompt.close()
            }
            Button {
                id: acceptButton
                objectName: "namePromptAccept"
                text: prompt.acceptText
                highlighted: true
                onClicked: prompt.finish()
                Keys.onReturnPressed: prompt.finish()
            }
        }
    }
}
