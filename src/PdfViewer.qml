import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Pdf

Popup {
    id: viewer
    objectName: "pdfViewer"

    required property var ui
    property string fileName
    property bool needsPassword: false
    signal documentReady(url source)
    readonly property int pageCount: document.pageCount
    readonly property int currentPage: pages.currentPage
    readonly property bool ready: document.status === PdfDocument.Ready

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: parent.width - ui.scaledSize(32)
    height: parent.height - ui.scaledSize(32)
    padding: ui.scaledSize(12)
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    background: Rectangle {
        color: viewer.ui.panelColor
        radius: 6
    }

    function openFile(url, name) {
        fileName = name;
        open();
        document.source = url;
    }

    onClosed: {
        document.source = "";
        document.password = "";
        passwordEntry.clear();
        needsPassword = false;
    }

    PdfDocument {
        id: document
        onPasswordRequired: {
            viewer.needsPassword = true;
            Qt.callLater(function() { passwordEntry.forceActiveFocus(); });
        }
        onStatusChanged: if (document.status === PdfDocument.Ready) {
            viewer.needsPassword = false;
            passwordEntry.clear();
            viewer.documentReady(source);
            Qt.callLater(function() {
                if (viewer.ready && pages.width > 0) {
                    pages.scaleToWidth(pages.width, pages.height);
                    pages.goToPage(0);
                }
            });
        }
    }

    contentItem: ColumnLayout {
        spacing: viewer.ui.scaledSize(6)

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: viewer.fileName
                textFormat: Text.PlainText
                color: viewer.ui.textColor
                elide: Text.ElideMiddle
            }
            Button {
                objectName: "pdfPreviousPage"
                text: qsTr("Previous")
                enabled: viewer.ready && pages.currentPage > 0
                onClicked: pages.goToPage(pages.currentPage - 1)
            }
            Label {
                visible: viewer.ready
                text: qsTr("%1 / %2").arg(Math.max(0, pages.currentPage) + 1).arg(document.pageCount)
                color: viewer.ui.textColor
            }
            Button {
                objectName: "pdfNextPage"
                text: qsTr("Next")
                enabled: viewer.ready && pages.currentPage + 1 < document.pageCount
                onClicked: pages.goToPage(pages.currentPage + 1)
            }
            ToolButton {
                text: "−"
                Accessible.name: qsTr("Zoom Out")
                enabled: viewer.ready && pages.renderScale > 0.25
                onClicked: pages.renderScale = Math.max(0.25, pages.renderScale / 1.2)
            }
            ToolButton {
                text: "+"
                Accessible.name: qsTr("Zoom In")
                enabled: viewer.ready && pages.renderScale < 4
                onClicked: pages.renderScale = Math.min(4, pages.renderScale * 1.2)
            }
            Button {
                objectName: "pdfClose"
                text: qsTr("Close PDF")
                onClicked: viewer.close()
            }
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            visible: viewer.needsPassword
            TextField {
                id: passwordEntry
                placeholderText: qsTr("PDF password")
                echoMode: TextInput.Password
                onAccepted: document.password = text
            }
            Button {
                text: qsTr("Open")
                onClicked: document.password = passwordEntry.text
            }
        }

        Label {
            Layout.fillWidth: true
            Layout.fillHeight: true
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            visible: !viewer.ready
            text: viewer.needsPassword ? qsTr("Enter the password to open this PDF.")
                : document.status === PdfDocument.Error ? document.error : qsTr("Opening PDF…")
            textFormat: Text.PlainText
            color: viewer.ui.textColor
        }

        PdfMultiPageView {
            id: pages
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: viewer.ready
            clip: true
            document: document
        }
    }
}
