import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ColumnLayout {
    id: tools
    required property var ui
    required property var vaultApi
    signal taskRequested(var task, bool toggle)
    signal dailyNoteRequested(string path, bool create)

    spacing: ui.scaledSize(6)

    TabBar {
        id: tabs
        objectName: "vaultToolTabs"
        Layout.fillWidth: true
        TabButton { text: qsTr("Tasks") }
        TabButton { text: qsTr("Calendar") }
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: tabs.currentIndex === 0

        CheckBox {
            id: completed
            text: qsTr("Completed Only")
        }

        Label {
            Layout.fillWidth: true
            visible: taskList.count === 0
            text: completed.checked ? qsTr("No completed tasks.") : qsTr("No open tasks.")
            color: tools.ui.mutedColor
            wrapMode: Text.WordWrap
        }

        ListView {
            id: taskList
            objectName: "vaultTaskList"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: tools.visible && tabs.currentIndex === 0 && tools.vaultApi.revision >= 0
                ? tools.vaultApi.tasks(completed.checked) : []
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: RowLayout {
                id: taskRow
                required property var modelData
                width: taskList.width
                spacing: 0

                CheckBox {
                    objectName: "toggleVaultTask"
                    checked: taskRow.modelData.completed
                    Accessible.name: checked ? qsTr("Reopen Task") : qsTr("Complete Task")
                    nextCheckState: function() { return checkState; }
                    onClicked: tools.taskRequested(taskRow.modelData, true)
                }
                ItemDelegate {
                    objectName: "openVaultTask"
                    Layout.fillWidth: true
                    text: taskRow.modelData.text || qsTr("Untitled Task")
                    contentItem: Column {
                        Label {
                            width: parent.width
                            text: taskRow.modelData.text || qsTr("Untitled Task")
                            textFormat: Text.PlainText
                            color: tools.ui.textColor
                            wrapMode: Text.Wrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                        }
                        Label {
                            width: parent.width
                            text: taskRow.modelData.due
                                ? qsTr("%1 · Due %2").arg(taskRow.modelData.note).arg(taskRow.modelData.due)
                                : taskRow.modelData.note
                            textFormat: Text.PlainText
                            color: tools.ui.mutedColor
                            elide: Text.ElideMiddle
                            font.pixelSize: tools.ui.scaledSize(11)
                        }
                    }
                    onClicked: tools.taskRequested(taskRow.modelData, false)
                }
            }
        }
    }

    ColumnLayout {
        id: calendar
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: tabs.currentIndex === 1
        spacing: tools.ui.scaledSize(8)

        property date selected: new Date()
        property date displayedMonth: new Date(selected.getFullYear(), selected.getMonth(), 1)
        readonly property var notedDays: visible && tools.vaultApi.revision >= 0
            ? tools.vaultApi.dailyNotesInMonth(grid.year, grid.month + 1) : []
        readonly property string selectedKey: Qt.formatDate(selected, "yyyy-MM-dd")
        readonly property string selectedPath: visible && tools.vaultApi.revision >= 0
            ? tools.vaultApi.dailyNotePath(selectedKey) : ""
        readonly property bool selectedExists: selectedPath.length > 0
            && tools.vaultApi.revision >= 0 && tools.vaultApi.fileExists(selectedPath)

        function showMonth(offset) {
            displayedMonth = new Date(grid.year, grid.month + offset, 1);
        }

        function selectDay(date) {
            selected = date;
            displayedMonth = new Date(date.getFullYear(), date.getMonth(), 1);
            if (selectedExists)
                tools.dailyNoteRequested(selectedPath, false);
        }

        RowLayout {
            Layout.fillWidth: true
            ToolButton {
                text: "‹"
                Accessible.name: qsTr("Previous Month")
                onClicked: calendar.showMonth(-1)
            }
            Label {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: grid.title
                color: tools.ui.textColor
                elide: Text.ElideRight
            }
            ToolButton {
                text: "›"
                Accessible.name: qsTr("Next Month")
                onClicked: calendar.showMonth(1)
            }
        }
        DayOfWeekRow {
            Layout.fillWidth: true
            locale: grid.locale
            delegate: Label {
                required property var model
                text: model.shortName
                color: tools.ui.mutedColor
                font.pixelSize: tools.ui.scaledSize(11)
                horizontalAlignment: Text.AlignHCenter
            }
        }
        MonthGrid {
            id: grid
            objectName: "dailyNoteCalendar"
            Layout.fillWidth: true
            Layout.preferredHeight: tools.ui.scaledSize(192)
            month: calendar.displayedMonth.getMonth()
            year: calendar.displayedMonth.getFullYear()
            spacing: 2
            delegate: AbstractButton {
                id: dayCell
                objectName: "dailyNoteDay"
                required property var model
                readonly property date day: new Date(model.year, model.month, model.day, 12)
                readonly property bool selected: Qt.formatDate(day, "yyyy-MM-dd") === calendar.selectedKey
                padding: 0
                hoverEnabled: true
                text: String(model.day)
                opacity: model.month === grid.month ? 1 : 0.55
                Accessible.name: Qt.formatDate(day, Qt.locale().dateFormat(Locale.LongFormat))
                onClicked: calendar.selectDay(day)
                background: Rectangle {
                    radius: 4
                    color: dayCell.selected ? tools.ui.selectionFill
                        : dayCell.hovered ? Qt.alpha(tools.ui.textColor, 0.12) : "transparent"
                    border.width: dayCell.visualFocus ? 1 : 0
                    border.color: tools.ui.textColor
                }
                contentItem: Label {
                    text: dayCell.text
                    color: dayCell.selected ? tools.ui.selectionTextColor : tools.ui.textColor
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: tools.ui.scaledSize(12)
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottomMargin: 2
                    width: tools.ui.scaledSize(4)
                    height: width
                    radius: width / 2
                    color: dayCell.selected ? tools.ui.selectionTextColor : tools.ui.textColor
                    visible: dayCell.model.today || (dayCell.model.month === grid.month
                        && calendar.notedDays.includes(dayCell.model.day))
                }
            }
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: Qt.formatDate(calendar.selected, Qt.locale().dateFormat(Locale.LongFormat))
            color: tools.ui.mutedColor
            wrapMode: Text.WordWrap
        }
        Button {
            objectName: "openDailyNote"
            Layout.fillWidth: true
            enabled: calendar.selectedPath.length > 0
            text: calendar.selectedExists ? qsTr("Open Daily Note") : qsTr("Create Daily Note")
            onClicked: tools.dailyNoteRequested(calendar.selectedPath, !calendar.selectedExists)
        }
        Button {
            Layout.alignment: Qt.AlignHCenter
            text: qsTr("Today")
            onClicked: calendar.selectDay(new Date())
        }
        Item { Layout.fillHeight: true }
    }
}
