import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Browse, search and bookmark files in the vault.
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
    readonly property var bookmarks: vaultApi ? vaultApi.bookmarks : []
    readonly property var recentFiles: vaultApi ? vaultApi.recentFiles : []
    readonly property var templates: hasVault && vaultApi.revision >= 0 ? vaultApi.templates() : []
    readonly property bool showingFileList: mode === "bookmarks" || mode === "recent" || mode === "templates"
    readonly property bool canBookmarkCurrent: hasVault && /\.(md|markdown|txt|pdf)$/i.test(currentPath)
                                               && vaultApi.contains(currentPath)

    signal openRequested(string absolute, bool newTab)
    signal jumpRequested(string absolute, int position, int length)
    signal newNoteRequested(string folder)
    signal newFolderRequested(string folder)
    signal trashRequested(string path, bool folder)
    signal openVaultRequested()
    signal expandedEdited(var folders)
    signal templateRequested(string absolute)
    signal taskRequested(var task, bool toggle)
    signal dailyNoteRequested(string path, bool create)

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

    function isBookmarked(path) {
        return bookmarks.some(bookmark => bookmark.absolute === path);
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

    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: ui.scaledSize(10)
        anchors.rightMargin: 1
        spacing: ui.scaledSize(6)

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: ui.scaledSize(14)
            Layout.rightMargin: ui.scaledSize(14)
            // Keep all nine toolbar buttons reachable at the narrowest width.
            spacing: Math.max(1, Math.min(ui.scaledSize(10),
                Math.floor((width - 9 * ui.scaledSize(15)) / 9)))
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
            FooterIconButton {
                objectName: "bookmarksTab"
                iconName: "bookmark"
                size: ui.scaledSize(15)
                iconColor: side.mode === "bookmarks" ? ui.textColor : ui.mutedColor
                tooltip: qsTr("Bookmarks")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: tooltip
                onClicked: side.mode = "bookmarks"
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
            }
            FooterIconButton {
                objectName: "recentFilesTab"
                iconName: "recent"
                size: ui.scaledSize(15)
                iconColor: side.mode === "recent" ? ui.textColor : ui.mutedColor
                tooltip: qsTr("Recent Files")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.mode = "recent"
            }
            FooterIconButton {
                objectName: "templatesTab"
                iconName: "template"
                size: ui.scaledSize(15)
                iconColor: side.mode === "templates" ? ui.textColor : ui.mutedColor
                tooltip: qsTr("Templates")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.mode = "templates"
            }
            FooterIconButton {
                objectName: "vaultToolsTab"
                iconName: "vault-tools"
                size: ui.scaledSize(15)
                iconColor: side.mode === "tools" ? ui.textColor : ui.mutedColor
                tooltip: qsTr("Tasks and Calendar")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: tooltip
                onClicked: side.mode = "tools"
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()
            }
            Item { Layout.fillWidth: true; height: 1 }
            FooterIconButton {
                iconName: "new-note"
                visible: side.mode === "files" || side.mode === "search"
                size: ui.scaledSize(15)
                iconColor: ui.mutedColor
                tooltip: qsTr("New Note")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.newNoteRequested("")
            }
            FooterIconButton {
                iconName: "new-folder"
                visible: side.mode === "files" || side.mode === "search"
                size: ui.scaledSize(15)
                iconColor: ui.mutedColor
                tooltip: qsTr("New Folder")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.newFolderRequested("")
            }
            FooterIconButton {
                iconName: "collapse"
                visible: side.mode === "files" || side.mode === "search"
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

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: ui.scaledSize(10)
            Layout.rightMargin: ui.scaledSize(10)
            visible: side.hasVault && side.showingFileList
            spacing: ui.scaledSize(6)

            RowLayout {
                Label {
                    Layout.fillWidth: true
                    text: side.mode === "recent" ? qsTr("Recent Files")
                        : side.mode === "templates" ? qsTr("Templates") : qsTr("Bookmarks")
                    color: ui.textColor
                    font.pixelSize: side.bodyText
                }
                Button {
                    objectName: "bookmarkCurrent"
                    visible: side.mode === "bookmarks" && side.canBookmarkCurrent
                    text: side.isBookmarked(side.currentPath) ? qsTr("Remove Bookmark") : qsTr("Bookmark Current File")
                    onClicked: side.vaultApi.setBookmarked(side.currentPath, !side.isBookmarked(side.currentPath))
                }
            }

            Label {
                Layout.fillWidth: true
                visible: bookmarkList.count === 0
                wrapMode: Text.WordWrap
                text: side.mode === "recent" ? qsTr("No recent files.")
                    : side.mode === "templates" ? qsTr("Add Markdown files to your vault’s Templates folder.")
                    : qsTr("No bookmarks yet.")
                color: ui.mutedColor
                font.pixelSize: side.bodyText
            }

            ListView {
                id: bookmarkList
                objectName: "sidebarFileList"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: side.mode === "recent" ? side.recentFiles
                    : side.mode === "templates" ? side.templates : side.bookmarks
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: RowLayout {
                    id: bookmarkRow
                    required property var modelData
                    width: bookmarkList.width
                    spacing: ui.scaledSize(6)

                    ItemDelegate {
                        objectName: "sidebarFileAction"
                        Layout.fillWidth: true
                        enabled: bookmarkRow.modelData.available
                        text: bookmarkRow.modelData.name
                        contentItem: Column {
                            Label {
                                width: parent.width
                                text: bookmarkRow.modelData.name
                                textFormat: Text.PlainText
                                color: ui.textColor
                                font.pixelSize: side.bodyText
                                elide: Text.ElideRight
                            }
                            Label {
                                width: parent.width
                                visible: text.length > 0
                                text: bookmarkRow.modelData.available ? bookmarkRow.modelData.folder : qsTr("File unavailable")
                                textFormat: Text.PlainText
                                color: ui.mutedColor
                                font.pixelSize: side.smallText
                                elide: Text.ElideMiddle
                            }
                        }
                        onClicked: {
                            if (side.mode === "templates")
                                side.templateRequested(bookmarkRow.modelData.absolute);
                            else
                                side.openRequested(bookmarkRow.modelData.absolute, false);
                        }
                    }
                    ToolButton {
                        objectName: "removeBookmark"
                        visible: side.mode === "bookmarks"
                        text: "×"
                        Accessible.name: qsTr("Remove Bookmark")
                        ToolTip.text: Accessible.name
                        ToolTip.visible: hovered
                        onClicked: side.vaultApi.setBookmarked(bookmarkRow.modelData.absolute, false)
                    }
                }
            }
        }

        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: ui.scaledSize(10)
            Layout.rightMargin: ui.scaledSize(10)
            visible: active
            active: side.hasVault && side.mode === "tools"
            sourceComponent: VaultTools {
                ui: side.ui
                vaultApi: side.vaultApi
                onTaskRequested: function(task, toggle) { side.taskRequested(task, toggle); }
                onDailyNoteRequested: function(path, create) { side.dailyNoteRequested(path, create); }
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
            text: side.isBookmarked(contextMenu.row.absolute) ? qsTr("Remove Bookmark") : qsTr("Bookmark File")
            visible: contextMenu.row.folder === false && /\.(md|markdown|txt|pdf)$/i.test(contextMenu.row.absolute)
            height: visible ? implicitHeight : 0
            onTriggered: side.vaultApi.setBookmarked(contextMenu.row.absolute,
                                                    !side.isBookmarked(contextMenu.row.absolute))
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
