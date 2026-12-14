import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// About the open note: its outline, what links to and from it, and its
// properties, as in Obsidian's right sidebar.
Rectangle {
    id: side

    property var ui
    property var vaultApi
    property string mode: "outline"
    property var outline: []
    property var backlinks: []
    property var outgoing: []
    property var properties: []
    property bool hasVault: false

    signal headingRequested(int index, var heading)
    signal contentsRequested()
    signal openRequested(string absolute, bool newTab)
    signal jumpRequested(string absolute, int position, int length)
    signal createRequested(string target)
    signal taskRequested(var task, bool toggle)
    signal dailyNoteRequested(string path, bool create)

    color: ui.panelColor
    clip: true

    readonly property int smallText: ui.scaledSize(11)
    readonly property int bodyText: ui.scaledSize(13)
    readonly property var defaultTabOrder: ["outline", "links", "properties", "calendar", "tasks"]
    property var tabOrder: loadTabOrder()
    readonly property var visibleTabs: tabOrder.filter(function(id) {
        return hasVault || (id !== "calendar" && id !== "tasks");
    })

    function loadTabOrder() {
        var defaults = ["outline", "links", "properties", "calendar", "tasks"];
        if (!vaultApi)
            return defaults;
        try {
            var parsed = JSON.parse(String(vaultApi.setting("rightTabOrder", "[]")));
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

    function moveTab(tabId, targetVisibleIndex) {
        var vis = visibleTabs.slice();
        var fromVis = vis.indexOf(tabId);
        if (fromVis < 0 || targetVisibleIndex < 0 || targetVisibleIndex >= vis.length
            || fromVis === targetVisibleIndex)
            return;
        var targetId = vis[targetVisibleIndex];
        var next = tabOrder.slice();
        var fromIdx = next.indexOf(tabId);
        var toIdx = next.indexOf(targetId);
        if (fromIdx < 0 || toIdx < 0)
            return;
        next.splice(fromIdx, 1);
        next.splice(toIdx, 0, tabId);
        tabOrder = next;
        if (vaultApi)
            vaultApi.setSetting("rightTabOrder", JSON.stringify(next));
    }

    function tabIcon(id) {
        if (id === "outline") return "outline";
        if (id === "links") return "links";
        if (id === "properties") return "properties";
        if (id === "calendar") return "vault-tools";
        return "tasks";
    }

    function tabLabel(id) {
        if (id === "outline") return qsTr("Outline");
        if (id === "links") return qsTr("Links");
        if (id === "properties") return qsTr("Properties");
        if (id === "calendar") return qsTr("Calendar");
        return qsTr("Tasks");
    }

    Component.onCompleted: {
        if (mode === "tools")
            mode = "tasks";
        tabOrder = loadTabOrder();
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.topMargin: ui.scaledSize(10)
        anchors.leftMargin: 1
        spacing: ui.scaledSize(8)

        Item {
            id: tabBar
            objectName: "rightSidebarTabs"
            Layout.fillWidth: true
            Layout.leftMargin: ui.scaledSize(14)
            Layout.rightMargin: ui.scaledSize(14)
            Layout.preferredHeight: ui.scaledSize(22)

            readonly property int iconSize: ui.scaledSize(15)
            readonly property int count: Math.max(1, side.visibleTabs.length)
            readonly property real stride: Math.min(ui.scaledSize(29),
                count > 1 ? Math.max(iconSize + 4, (width - iconSize) / (count - 1)) : iconSize)
            property string draggingId: ""
            property real dragX: 0

            component SidebarTab: Item {
                id: tabSlot
                required property string tabId
                readonly property int visIndex: side.visibleTabs.indexOf(tabId)
                readonly property bool isDragging: tabBar.draggingId === tabId

                visible: visIndex >= 0
                width: tabBar.iconSize
                height: tabBar.height
                z: isDragging ? 10 : 1
                x: isDragging ? tabBar.dragX : Math.max(0, visIndex) * tabBar.stride

                signal clicked()
                onClicked: side.mode = tabId

                Behavior on x {
                    enabled: !tabSlot.isDragging
                    NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                }

                FooterIconButton {
                    anchors.centerIn: parent
                    interactive: false
                    hovered: tabMouse.containsMouse && !tabSlot.isDragging
                    iconName: side.tabIcon(tabSlot.tabId)
                    size: tabBar.iconSize
                    iconColor: side.mode === tabSlot.tabId || tabSlot.isDragging
                        ? ui.textColor : ui.mutedColor
                    tooltip: side.tabLabel(tabSlot.tabId)
                    tooltipColor: ui.pageColor
                    tooltipTextColor: ui.textColor
                }

                MouseArea {
                    id: tabMouse
                    anchors.centerIn: parent
                    width: tabBar.iconSize * 1.75
                    height: tabBar.height
                    hoverEnabled: true
                    cursorShape: tabSlot.isDragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                    property real pressX: 0
                    property real startSlotX: 0
                    property bool dragged: false

                    onPressed: function(mouse) {
                        pressX = mapToItem(tabBar, mouse.x, 0).x;
                        startSlotX = tabSlot.x;
                        dragged = false;
                    }

                    onPositionChanged: function(mouse) {
                        if (!pressed)
                            return;
                        var delta = mapToItem(tabBar, mouse.x, 0).x - pressX;
                        if (!dragged && Math.abs(delta) > 4) {
                            dragged = true;
                            tabBar.draggingId = tabSlot.tabId;
                        }
                        if (dragged) {
                            var maxX = Math.max(0, (side.visibleTabs.length - 1) * tabBar.stride);
                            tabBar.dragX = Math.max(0, Math.min(maxX, startSlotX + delta));
                            var target = tabBar.stride > 0
                                ? Math.max(0, Math.min(side.visibleTabs.length - 1,
                                    Math.round(tabBar.dragX / tabBar.stride)))
                                : 0;
                            if (target !== tabSlot.visIndex)
                                side.moveTab(tabSlot.tabId, target);
                        }
                    }

                    onReleased: {
                        var wasDragged = dragged;
                        dragged = false;
                        tabBar.draggingId = "";
                        if (!wasDragged)
                            tabSlot.clicked();
                    }

                    onCanceled: {
                        dragged = false;
                        tabBar.draggingId = "";
                    }
                }
            }

            SidebarTab { tabId: "outline"; objectName: "outlineTab" }
            SidebarTab { tabId: "links"; objectName: "linksTab" }
            SidebarTab { tabId: "properties"; objectName: "propertiesTab" }
            SidebarTab { tabId: "calendar"; objectName: "calendarTab" }
            SidebarTab { tabId: "tasks"; objectName: "tasksTab" }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: ui.scaledSize(14)
            Layout.rightMargin: ui.scaledSize(10)
            Label {
                Layout.fillWidth: true
                text: side.tabLabel(side.mode)
                color: ui.mutedColor
                font.pixelSize: side.smallText
            }
            Button {
                objectName: "insertTableOfContents"
                visible: side.mode === "outline" && side.outline.length > 0
                text: qsTr("Insert Table of Contents")
                onClicked: side.contentsRequested()
            }
        }

        // Outline
        ListView {
            id: outlineList
            objectName: "outlineList"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: side.mode === "outline"
            clip: true
            model: side.outline
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: Rectangle {
                id: headingRow
                required property var modelData
                required property int index
                width: outlineList.width
                height: headingLabel.implicitHeight + ui.scaledSize(8)
                radius: 4
                color: headingHit.containsMouse ? Qt.alpha(ui.textColor, 0.06) : "transparent"
                Label {
                    id: headingLabel
                    x: ui.scaledSize(14) + (headingRow.modelData.level - 1) * ui.scaledSize(12)
                    width: headingRow.width - x - ui.scaledSize(10)
                    anchors.verticalCenter: parent.verticalCenter
                    text: headingRow.modelData.text
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: ui.textColor
                    opacity: headingRow.modelData.level <= 2 ? 1 : 0.8
                    font.pixelSize: side.bodyText
                }
                MouseArea {
                    id: headingHit
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: side.headingRequested(headingRow.index, headingRow.modelData)
                }
            }

            Label {
                anchors.left: parent.left
                anchors.leftMargin: ui.scaledSize(14)
                visible: side.outline.length === 0
                text: qsTr("No headings")
                color: ui.mutedColor
                font.pixelSize: side.bodyText
            }
        }

        // Links
        Flickable {
            id: linksFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: side.mode === "links"
            clip: true
            contentHeight: linksColumn.implicitHeight + ui.scaledSize(20)
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
                id: linksColumn
                width: linksFlick.width
                spacing: ui.scaledSize(6)

                Label {
                    x: ui.scaledSize(14)
                    text: qsTr("Linked mentions: %1").arg(side.backlinks.length)
                    color: ui.textColor
                    font.pixelSize: side.bodyText
                    font.bold: true
                }
                Label {
                    x: ui.scaledSize(14)
                    width: linksColumn.width - ui.scaledSize(24)
                    visible: !side.hasVault
                    text: qsTr("Open a vault folder to see which notes link here.")
                    wrapMode: Text.Wrap
                    color: ui.mutedColor
                    font.pixelSize: side.smallText
                }
                Repeater {
                    model: side.backlinks
                    delegate: Column {
                        id: backlink
                        required property var modelData
                        width: linksColumn.width
                        spacing: ui.scaledSize(2)
                        Label {
                            x: ui.scaledSize(14)
                            width: backlink.width - ui.scaledSize(24)
                            text: backlink.modelData.name
                            color: backend.themeAccent
                            font.pixelSize: side.bodyText
                            elide: Text.ElideRight
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                onClicked: function(mouse) {
                                    side.openRequested(backlink.modelData.absolute,
                                                       mouse.button === Qt.MiddleButton
                                                       || (mouse.modifiers & Qt.ControlModifier));
                                }
                            }
                        }
                        Repeater {
                            model: backlink.modelData.snippets
                            delegate: Label {
                                id: mention
                                required property var modelData
                                x: ui.scaledSize(14)
                                width: backlink.width - ui.scaledSize(24)
                                text: mention.modelData.text
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                color: ui.textColor
                                opacity: 0.75
                                font.pixelSize: side.smallText
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: side.jumpRequested(backlink.modelData.absolute,
                                                                  mention.modelData.position,
                                                                  mention.modelData.length)
                                }
                            }
                        }
                    }
                }

                Item { width: 1; height: ui.scaledSize(10) }

                Label {
                    x: ui.scaledSize(14)
                    text: qsTr("Outgoing links: %1").arg(side.outgoing.length)
                    color: ui.textColor
                    font.pixelSize: side.bodyText
                    font.bold: true
                }
                Repeater {
                    model: side.outgoing
                    delegate: Label {
                        id: outLink
                        required property var modelData
                        x: ui.scaledSize(14)
                        width: linksColumn.width - ui.scaledSize(24)
                        text: (outLink.modelData.embed ? "!" : "") + outLink.modelData.target
                              + (outLink.modelData.exists ? "" : "  " + qsTr("(not created yet)"))
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: outLink.modelData.exists ? backend.themeAccent : ui.mutedColor
                        font.pixelSize: side.bodyText
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                            onClicked: function(mouse) {
                                if (outLink.modelData.exists)
                                    side.openRequested(outLink.modelData.absolute,
                                                       mouse.button === Qt.MiddleButton
                                                       || (mouse.modifiers & Qt.ControlModifier));
                                else if (side.hasVault)
                                    side.createRequested(outLink.modelData.target);
                            }
                        }
                    }
                }
            }
        }

        // Properties
        Flickable {
            id: propertiesFlick
            objectName: "propertiesView"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: side.mode === "properties"
            clip: true
            contentHeight: propertiesColumn.implicitHeight + ui.scaledSize(20)
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
                id: propertiesColumn
                width: propertiesFlick.width
                spacing: ui.scaledSize(8)

                Label {
                    x: ui.scaledSize(14)
                    width: propertiesColumn.width - ui.scaledSize(24)
                    visible: side.properties.length === 0
                    text: qsTr("No properties. Add them as YAML frontmatter between --- lines at the top of the note.")
                    wrapMode: Text.Wrap
                    color: ui.mutedColor
                    font.pixelSize: side.smallText
                }
                Repeater {
                    model: side.properties
                    delegate: Column {
                        id: propRow
                        required property var modelData
                        x: ui.scaledSize(14)
                        width: propertiesColumn.width - ui.scaledSize(24)
                        spacing: ui.scaledSize(2)
                        Label {
                            text: propRow.modelData.key
                            color: ui.mutedColor
                            font.pixelSize: side.smallText
                        }
                        Flow {
                            width: propRow.width
                            spacing: ui.scaledSize(4)
                            Repeater {
                                model: propRow.modelData.items !== undefined
                                    ? propRow.modelData.items
                                    : [propRow.modelData.value]
                                delegate: Rectangle {
                                    id: chip
                                    required property var modelData
                                    readonly property bool listed: propRow.modelData.items !== undefined
                                    width: Math.min(propRow.width, chipText.implicitWidth + (listed ? ui.scaledSize(12) : 0))
                                    height: chipText.implicitHeight + (listed ? ui.scaledSize(4) : 0)
                                    radius: height / 2
                                    color: listed ? Qt.alpha(backend.themeAccent, 0.18) : "transparent"
                                    Label {
                                        id: chipText
                                        anchors.centerIn: parent
                                        width: Math.min(implicitWidth, propRow.width - (chip.listed ? ui.scaledSize(12) : 0))
                                        text: String(chip.modelData).length > 0 ? String(chip.modelData) : "—"
                                        textFormat: Text.PlainText
                                        wrapMode: chip.listed ? Text.NoWrap : Text.Wrap
                                        elide: chip.listed ? Text.ElideRight : Text.ElideNone
                                        color: ui.textColor
                                        font.pixelSize: side.bodyText
                                    }
                                }
                            }
                        }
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
            active: side.hasVault && (side.mode === "tasks" || side.mode === "calendar")
            sourceComponent: VaultTools {
                ui: side.ui
                vaultApi: side.vaultApi
                mode: side.mode
                onTaskRequested: function(task, toggle) { side.taskRequested(task, toggle); }
                onDailyNoteRequested: function(path, create) { side.dailyNoteRequested(path, create); }
            }
        }
    }
}
