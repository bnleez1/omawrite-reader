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
    readonly property bool anyFolderExpanded: rows.some(row => row.folder === true && row.expanded === true)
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
    signal openInHypeRequested(string absolute)
    signal copyUrlRequested(string absolute)

    color: ui.panelColor
    clip: true

    readonly property bool hasVault: vaultApi !== null && vaultApi.root.length > 0
    readonly property int rowHeight: ui.scaledSize(26)
    readonly property int smallText: ui.scaledSize(11)
    readonly property int bodyText: ui.scaledSize(13)
    readonly property var defaultTabOrder: ["files", "search", "bookmarks", "recent", "templates"]
    property var tabOrder: loadTabOrder()

    function loadTabOrder() {
        var defaults = ["files", "search", "bookmarks", "recent", "templates"];
        if (!vaultApi)
            return defaults;
        try {
            var parsed = JSON.parse(String(vaultApi.setting("leftTabOrder", "[]")));
            if (!Array.isArray(parsed) || parsed.length === 0)
                return defaults;
            var cleaned = [];
            for (var i = 0; i < parsed.length; ++i) {
                var id = String(parsed[i]);
                if (defaults.indexOf(id) >= 0 && cleaned.indexOf(id) < 0)
                    cleaned.push(id);
            }
            for (var j = 0; j < defaults.length; ++j) {
                if (cleaned.indexOf(defaults[j]) < 0)
                    cleaned.push(defaults[j]);
            }
            return cleaned;
        } catch (error) {
            return defaults;
        }
    }

    function moveTab(tabId, targetIndex) {
        if (targetIndex < 0 || targetIndex >= tabOrder.length)
            return;
        var next = tabOrder.slice();
        var fromIdx = next.indexOf(tabId);
        if (fromIdx < 0 || fromIdx === targetIndex)
            return;
        next.splice(fromIdx, 1);
        next.splice(targetIndex, 0, tabId);
        tabOrder = next;
        if (vaultApi)
            vaultApi.setSetting("leftTabOrder", JSON.stringify(next));
    }

    function tabIcon(id) {
        if (id === "files") return "files";
        if (id === "search") return "search";
        if (id === "bookmarks") return "bookmark";
        if (id === "recent") return "recent";
        return "template";
    }

    function tabLabel(id) {
        if (id === "files") return qsTr("Files");
        if (id === "search") return qsTr("Search Vault");
        if (id === "bookmarks") return qsTr("Bookmarks");
        if (id === "recent") return qsTr("Recent Files");
        return qsTr("Templates");
    }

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

    function toggleAllFolders() {
        if (!hasVault)
            return;
        expandedEdited(anyFolderExpanded ? [] : vaultApi.folders());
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
    Component.onCompleted: {
        tabOrder = loadTabOrder();
        refreshRows();
    }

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
            id: leftToolbar
            Layout.fillWidth: true
            Layout.leftMargin: ui.scaledSize(14)
            Layout.rightMargin: ui.scaledSize(14)
            // Keep all eight toolbar buttons reachable at the narrowest width.
            spacing: Math.max(1, Math.min(ui.scaledSize(10),
                Math.floor((width - 8 * ui.scaledSize(15)) / 8)))
            visible: side.hasVault

            Item {
                id: leftTabBar
                objectName: "leftSidebarTabs"
                readonly property int iconSize: ui.scaledSize(15)
                readonly property real stride: iconSize + leftToolbar.spacing
                property string draggingId: ""
                property real dragX: 0

                Layout.preferredWidth: iconSize + Math.max(0, side.tabOrder.length - 1) * stride
                Layout.preferredHeight: ui.scaledSize(22)

                component LeftSidebarTab: Item {
                    id: tabSlot
                    required property string tabId
                    readonly property int tabIndex: side.tabOrder.indexOf(tabId)
                    readonly property bool isDragging: leftTabBar.draggingId === tabId

                    visible: tabIndex >= 0
                    width: leftTabBar.iconSize
                    height: leftTabBar.height
                    z: isDragging ? 10 : 1
                    x: isDragging ? leftTabBar.dragX : Math.max(0, tabIndex) * leftTabBar.stride

                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: side.tabLabel(tabId)

                    signal clicked()
                    onClicked: {
                        if (tabId === "search")
                            side.showSearch();
                        else
                            side.mode = tabId;
                    }
                    Keys.onReturnPressed: clicked()
                    Keys.onSpacePressed: clicked()

                    Behavior on x {
                        enabled: !tabSlot.isDragging
                        NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                    }

                    FooterIconButton {
                        anchors.centerIn: parent
                        interactive: false
                        hovered: tabMouse.containsMouse && !tabSlot.isDragging
                        iconName: side.tabIcon(tabSlot.tabId)
                        size: leftTabBar.iconSize
                        iconColor: side.mode === tabSlot.tabId || tabSlot.isDragging
                            ? ui.textColor : ui.mutedColor
                        tooltip: side.tabLabel(tabSlot.tabId)
                        tooltipColor: ui.pageColor
                        tooltipTextColor: ui.textColor
                    }

                    MouseArea {
                        id: tabMouse
                        anchors.centerIn: parent
                        width: leftTabBar.iconSize * 1.75
                        height: leftTabBar.height
                        hoverEnabled: true
                        cursorShape: tabSlot.isDragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                        property real pressX: 0
                        property real startSlotX: 0
                        property bool dragged: false

                        onPressed: function(mouse) {
                            pressX = mapToItem(leftTabBar, mouse.x, 0).x;
                            startSlotX = tabSlot.x;
                            dragged = false;
                        }

                        onPositionChanged: function(mouse) {
                            if (!pressed)
                                return;
                            var delta = mapToItem(leftTabBar, mouse.x, 0).x - pressX;
                            if (!dragged && Math.abs(delta) > 4) {
                                dragged = true;
                                leftTabBar.draggingId = tabSlot.tabId;
                            }
                            if (dragged) {
                                var maxX = Math.max(0, (side.tabOrder.length - 1) * leftTabBar.stride);
                                leftTabBar.dragX = Math.max(0, Math.min(maxX, startSlotX + delta));
                                var target = leftTabBar.stride > 0
                                    ? Math.max(0, Math.min(side.tabOrder.length - 1,
                                        Math.round(leftTabBar.dragX / leftTabBar.stride)))
                                    : 0;
                                if (target !== tabSlot.tabIndex)
                                    side.moveTab(tabSlot.tabId, target);
                            }
                        }

                        onReleased: {
                            var wasDragged = dragged;
                            dragged = false;
                            leftTabBar.draggingId = "";
                            if (!wasDragged)
                                tabSlot.clicked();
                        }

                        onCanceled: {
                            dragged = false;
                            leftTabBar.draggingId = "";
                        }
                    }
                }

                LeftSidebarTab { tabId: "files"; objectName: "filesTab" }
                LeftSidebarTab { tabId: "search"; objectName: "searchTab" }
                LeftSidebarTab { tabId: "bookmarks"; objectName: "bookmarksTab" }
                LeftSidebarTab { tabId: "recent"; objectName: "recentFilesTab" }
                LeftSidebarTab { tabId: "templates"; objectName: "templatesTab" }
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
                objectName: "toggleFoldersButton"
                iconName: side.anyFolderExpanded ? "collapse" : "expand"
                visible: side.mode === "files" || side.mode === "search"
                size: ui.scaledSize(15)
                iconColor: ui.mutedColor
                tooltip: side.anyFolderExpanded ? qsTr("Collapse All") : qsTr("Expand All")
                tooltipColor: ui.pageColor
                tooltipTextColor: ui.textColor
                onClicked: side.toggleAllFolders()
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
            text: qsTr("Copy URL")
            visible: contextMenu.row.folder === false
            height: visible ? implicitHeight : 0
            onTriggered: side.copyUrlRequested(contextMenu.row.absolute)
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
            text: qsTr("Open in Hype")
            visible: contextMenu.row.markdown === true
            height: visible ? implicitHeight : 0
            onTriggered: side.openInHypeRequested(contextMenu.row.absolute)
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
