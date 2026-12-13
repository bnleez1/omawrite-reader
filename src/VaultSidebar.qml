import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// The vault's files and a search across them, as in Obsidian's left sidebar.
Rectangle {
    id: side

    property var ui
    property var vaultApi
    // The note open in the editor, so the tree can mark it.
    property string currentPath
    property var expanded: []
    property string mode: "files"
    property var rows: []
    property var results: []

    signal openRequested(string absolute, bool newTab)
    signal jumpRequested(string absolute, int position, int length)
    signal newNoteRequested(string folder)
    signal newFolderRequested(string folder)
    signal trashRequested(string path, bool folder)
    signal openVaultRequested()
    signal expandedEdited(var folders)

    color: ui.panelColor
    clip: true

    readonly property bool hasVault: vaultApi !== null && vaultApi.root.length > 0
    readonly property int rowHeight: ui.scaledSize(26)
    readonly property int smallText: ui.scaledSize(11)
    readonly property int bodyText: ui.scaledSize(13)

    function refreshRows() {
        var y = tree.contentY;
        rows = hasVault ? vaultApi.treeRows(expanded) : [];
        tree.contentY = Math.max(0, Math.min(y, tree.contentHeight - tree.height));
    }

    function toggleFolder(path) {
        var next = expanded.slice();
        var at = next.indexOf(path);
        if (at >= 0)
            next.splice(at, 1);
        else
            next.push(path);
        expandedEdited(next);
    }

    function reveal(absolute) {
        if (!hasVault || !vaultApi.contains(absolute))
            return;
        var folders = vaultApi.ancestors(vaultApi.relativePath(absolute));
        var next = expanded.slice();
        var changed = false;
        for (var i = 0; i < folders.length; ++i) {
            if (next.indexOf(folders[i]) < 0) {
                next.push(folders[i]);
                changed = true;
            }
        }
        if (changed)
            expandedEdited(next);
        Qt.callLater(function() {
            for (var r = 0; r < side.rows.length; ++r) {
                if (side.rows[r].absolute === absolute) {
                    tree.positionViewAtIndex(r, ListView.Contain);
                    break;
                }
            }
        });
    }

    function showSearch(text) {
        mode = "search";
        if (text !== undefined && text.length > 0)
            searchField.text = text;
        searchField.forceActiveFocus();
        searchField.selectAll();
    }

    function runSearch() {
        results = hasVault && searchField.text.trim().length > 0
            ? vaultApi.search(searchField.text) : [];
    }

    function formatWords(words) {
        return qsTr("%n words", "", words);
    }

    onExpandedChanged: refreshRows()
    onHasVaultChanged: refreshRows()
    Component.onCompleted: refreshRows()

    Connections {
        target: side.vaultApi
        function onIndexChanged() {
            side.refreshRows();
            if (side.mode === "search")
                side.runSearch();
        }
    }

    Rectangle {
        anchors.right: parent.right
        width: 1
        height: parent.height
        color: ui.mutedColor
        opacity: 0.2
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: ui.scaledSize(10)
        anchors.rightMargin: 1
        spacing: ui.scaledSize(6)

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: ui.scaledSize(14)
            Layout.rightMargin: ui.scaledSize(14)
            spacing: ui.scaledSize(14)
            visible: side.hasVault

            FooterIconButton {
                objectName: "filesTab"
                iconName: "files"
                size: ui.scaledSize(15)
                iconColor: side.mode === "files" ? ui.textColor : ui.mutedColor
                tooltip: qsTr("Files")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.mode = "files"
            }
            FooterIconButton {
                objectName: "searchTab"
                iconName: "search"
                size: ui.scaledSize(15)
                iconColor: side.mode === "search" ? ui.textColor : ui.mutedColor
                tooltip: qsTr("Search Vault")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.showSearch()
            }
            Item { Layout.fillWidth: true; height: 1 }
            FooterIconButton {
                iconName: "new-note"
                size: ui.scaledSize(15)
                iconColor: ui.mutedColor
                tooltip: qsTr("New Note")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.newNoteRequested("")
            }
            FooterIconButton {
                iconName: "new-folder"
                size: ui.scaledSize(15)
                iconColor: ui.mutedColor
                tooltip: qsTr("New Folder")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.newFolderRequested("")
            }
            FooterIconButton {
                iconName: "collapse"
                size: ui.scaledSize(15)
                iconColor: ui.mutedColor
                tooltip: qsTr("Collapse All")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.expandedEdited([])
            }
        }

        Label {
            Layout.fillWidth: true
            Layout.leftMargin: ui.scaledSize(14)
            Layout.rightMargin: ui.scaledSize(14)
            visible: side.hasVault && side.mode === "files"
            text: side.hasVault
                ? side.vaultApi.name + "  ·  " + (side.vaultApi.indexing && side.vaultApi.noteCount === 0
                    ? qsTr("Indexing…")
                    : qsTr("%n notes", "", side.vaultApi.noteCount))
                : ""
            color: ui.mutedColor
            font.pixelSize: side.smallText
            elide: Text.ElideRight
        }

        // No vault yet: offer to open one.
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: ui.scaledSize(16)
            visible: !side.hasVault
            spacing: ui.scaledSize(10)

            Label {
                Layout.fillWidth: true
                text: qsTr("Open a folder of notes, such as an Obsidian vault, to browse, search and link between them.")
                wrapMode: Text.Wrap
                color: ui.mutedColor
                font.pixelSize: side.bodyText
            }
            Button {
                objectName: "openVaultButton"
                text: qsTr("Open Folder…")
                onClicked: side.openVaultRequested()
            }
            Item { Layout.fillHeight: true }
        }

        ListView {
            id: tree
            objectName: "fileTree"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: side.hasVault && side.mode === "files"
            clip: true
            model: side.rows
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: Rectangle {
                id: row
                required property var modelData
                required property int index
                readonly property bool current: !modelData.folder && modelData.absolute === side.currentPath
                width: tree.width
                height: side.rowHeight
                radius: 4
                color: current ? Qt.alpha(ui.textColor, 0.12)
                               : (hit.containsMouse ? Qt.alpha(ui.textColor, 0.06) : "transparent")

                Label {
                    id: chevron
                    x: ui.scaledSize(10) + row.modelData.depth * ui.scaledSize(14)
                    anchors.verticalCenter: parent.verticalCenter
                    width: ui.scaledSize(12)
                    text: row.modelData.folder ? (row.modelData.expanded ? "▾" : "▸") : ""
                    color: ui.mutedColor
                    font.pixelSize: side.smallText
                }
                Label {
                    id: nameLabel
                    anchors.left: chevron.right
                    anchors.leftMargin: ui.scaledSize(4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth,
                                    row.width - x - wordsLabel.implicitWidth - ui.scaledSize(20))
                    text: row.modelData.name
                    color: row.modelData.markdown === false ? ui.mutedColor : ui.textColor
                    opacity: row.current || row.modelData.folder ? 1 : 0.85
                    font.pixelSize: side.bodyText
                    elide: Text.ElideRight
                }
                Label {
                    id: wordsLabel
                    anchors.left: nameLabel.right
                    anchors.leftMargin: ui.scaledSize(6)
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.markdown === false
                        ? (row.modelData.name.split(".").pop().toUpperCase())
                        : side.formatWords(row.modelData.words)
                    color: ui.mutedColor
                    opacity: 0.8
                    font.pixelSize: side.smallText
                }

                MouseArea {
                    id: hit
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    onClicked: function(mouse) {
                        if (mouse.button === Qt.RightButton) {
                            contextMenu.row = row.modelData;
                            contextMenu.popup();
                        } else if (row.modelData.folder) {
                            side.toggleFolder(row.modelData.path);
                        } else {
                            side.openRequested(row.modelData.absolute,
                                               mouse.button === Qt.MiddleButton
                                               || (mouse.modifiers & Qt.ControlModifier));
                        }
                    }
                }
            }
        }

        // Vault search.
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: side.hasVault && side.mode === "search"
            spacing: ui.scaledSize(6)

            TextField {
                id: searchField
                objectName: "vaultSearchField"
                Layout.fillWidth: true
                Layout.leftMargin: ui.scaledSize(10)
                Layout.rightMargin: ui.scaledSize(10)
                placeholderText: qsTr("Search all notes")
                font.pixelSize: side.bodyText
                selectByMouse: true
                onTextChanged: searchDelay.restart()
                Keys.onReturnPressed: { searchDelay.stop(); side.runSearch(); }
                Keys.onEscapePressed: side.mode = "files"
            }

            Timer {
                id: searchDelay
                interval: 250
                onTriggered: side.runSearch()
            }

            Label {
                Layout.leftMargin: ui.scaledSize(14)
                visible: searchField.text.trim().length > 0
                text: qsTr("%n matching notes", "", side.results.length)
                color: ui.mutedColor
                font.pixelSize: side.smallText
            }

            ListView {
                id: resultList
                objectName: "vaultSearchResults"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: ui.scaledSize(8)
                model: side.results
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Column {
                    id: result
                    required property var modelData
                    width: resultList.width
                    spacing: ui.scaledSize(2)

                    Label {
                        x: ui.scaledSize(14)
                        width: result.width - ui.scaledSize(24)
                        text: result.modelData.name
                        color: ui.textColor
                        font.pixelSize: side.bodyText
                        font.bold: true
                        elide: Text.ElideRight
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                            onClicked: function(mouse) {
                                side.openRequested(result.modelData.absolute,
                                                   mouse.button === Qt.MiddleButton
                                                   || (mouse.modifiers & Qt.ControlModifier));
                            }
                        }
                    }
                    Label {
                        x: ui.scaledSize(14)
                        visible: result.modelData.folder.length > 0
                        text: result.modelData.folder
                        color: ui.mutedColor
                        font.pixelSize: side.smallText
                        elide: Text.ElideMiddle
                        width: result.width - ui.scaledSize(24)
                    }
                    Repeater {
                        model: result.modelData.snippets
                        delegate: Rectangle {
                            id: snippetBox
                            required property var modelData
                            x: ui.scaledSize(14)
                            width: result.width - ui.scaledSize(24)
                            height: snippetText.implicitHeight + ui.scaledSize(8)
                            radius: 4
                            color: snippetHit.containsMouse ? Qt.alpha(ui.textColor, 0.08)
                                                            : Qt.alpha(ui.textColor, 0.04)
                            Label {
                                id: snippetText
                                anchors.fill: parent
                                anchors.margins: ui.scaledSize(4)
                                text: snippetBox.modelData.text
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                color: ui.textColor
                                opacity: 0.8
                                font.pixelSize: side.smallText
                            }
                            MouseArea {
                                id: snippetHit
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: side.jumpRequested(result.modelData.absolute,
                                                              snippetBox.modelData.position,
                                                              snippetBox.modelData.length)
                            }
                        }
                    }
                }
            }
        }
    }

    Menu {
        id: contextMenu
        property var row: ({})
        readonly property string folderOfRow: row.folder ? row.path : (row.folder === false ? (row.path.lastIndexOf("/") >= 0 ? row.path.slice(0, row.path.lastIndexOf("/")) : "") : "")

        MenuItem {
            text: qsTr("Open in New Tab")
            visible: contextMenu.row.folder === false
            height: visible ? implicitHeight : 0
            onTriggered: side.openRequested(contextMenu.row.absolute, true)
        }
        MenuItem {
            text: qsTr("New Note Here")
            onTriggered: side.newNoteRequested(contextMenu.folderOfRow)
        }
        MenuItem {
            text: qsTr("New Folder Here")
            onTriggered: side.newFolderRequested(contextMenu.folderOfRow)
        }
        MenuItem {
            text: qsTr("Open in Obsidian")
            visible: contextMenu.row.markdown === true
            height: visible ? implicitHeight : 0
            onTriggered: Qt.openUrlExternally("obsidian://open?path="
                                              + encodeURIComponent(contextMenu.row.absolute))
        }
        MenuItem {
            text: qsTr("Move to Trash")
            onTriggered: side.trashRequested(contextMenu.row.path, contextMenu.row.folder === true)
        }
    }
}
