import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs as Dialogs
import QtQuick.Layouts

Rectangle {
    id: panel
    required property var vault
    required property url currentNote
    required property string propertiesText
    required property color foreground
    required property color muted
    property var expanded: ({ "": true })

    signal navigate(url target, string heading)
    signal openExternal(url target)
    signal createNote(string kind, var values)
    signal editProperties()
    signal showStatus(string message)

    function chooseFolder() {
        folderPicker.currentFolder = vault.root.toString() === "" ? vault.suggestedRoot : vault.root;
        folderPicker.open();
    }

    function showSearch(fullText) {
        finder.fullText = fullText;
        finder.choices = [];
        finder.fragment = "";
        query.text = "";
        finder.open();
    }

    function showCandidates(choices, fragment) {
        finder.choices = choices;
        finder.fragment = fragment;
        query.text = "";
        finder.open();
    }

    function showCapture() {
        captureSelect.currentIndex = 0;
        captureDialog.open();
    }

    function flatten(directory, depth, rows) {
        const children = vault.browse(directory);
        for (const child of children) {
            rows.push({ entry: child, depth: depth });
            if (child.folder && expanded[child.path])
                flatten(child.path, depth + 1, rows);
        }
    }

    function toggleFolder(path) {
        const state = Object.assign({}, expanded);
        state[path] = !state[path];
        expanded = state;
    }

    Dialogs.FolderDialog {
        id: folderPicker
        title: qsTr("Open Vault")
        onAccepted: {
            if (panel.vault.select(selectedFolder))
                panel.expanded = ({ "": true });
            else
                panel.showStatus(qsTr("Could not open this vault folder."));
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 8
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: qsTr("Vault")
                color: panel.foreground
                font.bold: true
            }
            ToolButton {
                text: qsTr("Open…")
                Accessible.name: qsTr("Open Vault")
                onClicked: panel.chooseFolder()
            }
            ToolButton {
                text: "↻"
                Accessible.name: qsTr("Refresh vault")
                ToolTip.text: Accessible.name
                ToolTip.visible: hovered
                onClicked: panel.vault.refresh()
            }
        }

        Label {
            Layout.fillWidth: true
            // Only the first scan of a vault, when there is no tree yet, says so.
            // The periodic background rescans must not show it: the label takes
            // a row in this layout, so toggling it shifts the whole tree.
            visible: text !== ""
            text: panel.vault.indexing && tree.count === 0 ? qsTr("Indexing…") : ""
            color: panel.muted
        }

        ListView {
            id: tree
            objectName: "vaultTree"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            reuseItems: true
            model: {
                const revision = panel.vault.revision;
                const rows = [];
                panel.flatten("", 0, rows);
                return rows;
            }
            ScrollBar.vertical: ScrollBar { }
            delegate: ItemDelegate {
                required property var modelData
                width: tree.width
                height: 32
                leftPadding: 6 + modelData.depth * 12
                highlighted: !modelData.entry.folder
                    && String(panel.currentNote) === String(modelData.entry.url)
                Accessible.name: modelData.entry.name
                contentItem: Label {
                    text: modelData.entry.folder
                        ? (panel.expanded[modelData.entry.path] ? "▾ " : "▸ ") + modelData.entry.name
                        : modelData.entry.name
                    textFormat: Text.PlainText
                    color: panel.foreground
                    elide: Text.ElideRight
                    verticalAlignment: Text.AlignVCenter
                }
                onClicked: {
                    if (modelData.entry.folder)
                        panel.toggleFolder(modelData.entry.path);
                    else
                        panel.navigate(modelData.entry.url, "");
                }
            }
        }

        Button {
            id: propertiesButton
            Layout.fillWidth: true
            checkable: true
            flat: true
            text: qsTr("Properties")
            visible: panel.vault.contains(panel.currentNote)
        }

        ScrollView {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(propertyText.implicitHeight + 12, 125)
            visible: propertiesButton.visible && propertiesButton.checked
            clip: true
            TextArea {
                id: propertyText
                readOnly: true
                selectByMouse: true
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                color: panel.foreground
                text: panel.propertiesText || qsTr("No YAML frontmatter.")
            }
        }

        Button {
            Layout.fillWidth: true
            text: qsTr("Edit in Markdown")
            visible: propertiesButton.visible && propertiesButton.checked
            onClicked: panel.editProperties()
        }

        Button {
            id: backlinkButton
            Layout.fillWidth: true
            checkable: true
            flat: true
            visible: panel.vault.contains(panel.currentNote)
            text: qsTr("Backlinks (%1)").arg(backlinks.count)
        }

        ListView {
            id: backlinks
            objectName: "vaultBacklinks"
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(count * 32, 128)
            visible: backlinkButton.visible && backlinkButton.checked
            clip: true
            model: {
                const revision = panel.vault.revision;
                return panel.vault.backlinks(panel.currentNote);
            }
            ScrollBar.vertical: ScrollBar { }
            delegate: ItemDelegate {
                required property var modelData
                width: backlinks.width
                height: 32
                Accessible.name: modelData.path
                contentItem: Label {
                    text: modelData.path
                    textFormat: Text.PlainText
                    color: panel.foreground
                    elide: Text.ElideMiddle
                    verticalAlignment: Text.AlignVCenter
                }
                onClicked: panel.navigate(modelData.url, "")
            }
        }
    }

    Dialog {
        id: finder
        objectName: "vaultFinder"
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(610, parent.width - 40)
        height: Math.min(485, parent.height - 48)
        modal: true
        title: choices.length ? qsTr("Choose linked note")
            : fullText ? qsTr("Search vault") : qsTr("Open note")
        property bool fullText: false
        property var choices: []
        property string fragment: ""
        property string searchTerm: ""

        function openCurrent() {
            const result = results.model[results.currentIndex];
            if (!result)
                return;
            close();
            if (result.attachment)
                panel.openExternal(result.url);
            else
                panel.navigate(result.url, fragment);
        }

        onOpened: {
            searchTerm = query.text;
            results.currentIndex = 0;
            if (choices.length)
                results.forceActiveFocus();
            else
                query.forceActiveFocus();
        }

        contentItem: ColumnLayout {
            TextField {
                id: query
                Layout.fillWidth: true
                visible: !finder.choices.length
                placeholderText: finder.fullText ? qsTr("Search notes and contents") : qsTr("Find a note by name or path")
                onTextChanged: queryDelay.restart()
                onAccepted: {
                    finder.searchTerm = text;
                    finder.openCurrent();
                }
                Keys.onDownPressed: results.incrementCurrentIndex()
                Keys.onUpPressed: results.decrementCurrentIndex()
                Timer {
                    id: queryDelay
                    interval: 130
                    onTriggered: {
                        finder.searchTerm = query.text;
                        results.currentIndex = 0;
                    }
                }
            }
            Label {
                visible: results.count === 0
                text: panel.vault.indexing ? qsTr("Indexing…") : qsTr("No matching notes")
                color: panel.muted
            }
            ListView {
                id: results
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: {
                    const revision = panel.vault.revision;
                    return finder.choices.length ? finder.choices
                        : panel.vault.search(finder.searchTerm, finder.fullText);
                }
                ScrollBar.vertical: ScrollBar { }
                Keys.onReturnPressed: finder.openCurrent()
                Keys.onEnterPressed: finder.openCurrent()
                delegate: ItemDelegate {
                    required property var modelData
                    required property int index
                    width: results.width
                    highlighted: ListView.isCurrentItem
                    Accessible.name: modelData.path
                    contentItem: ColumnLayout {
                        spacing: 2
                        Label {
                            Layout.fillWidth: true
                            text: modelData.path
                            textFormat: Text.PlainText
                            elide: Text.ElideMiddle
                        }
                        Label {
                            Layout.fillWidth: true
                            visible: Boolean(modelData.preview)
                            text: modelData.preview || ""
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            color: panel.muted
                        }
                    }
                    onClicked: {
                        results.currentIndex = index;
                        finder.openCurrent();
                    }
                }
            }
        }
    }

    Dialog {
        id: captureDialog
        objectName: "vaultCapture"
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(440, parent.width - 40)
        modal: true
        title: qsTr("Create note from template")
        standardButtons: Dialog.Ok | Dialog.Cancel
        onAccepted: {
            const values = {};
            for (let i = 0; i < prompts.count; ++i) {
                const field = prompts.itemAt(i);
                values[field.prompt] = field.text.trim();
            }
            const choice = panel.vault.captures[captureSelect.currentIndex];
            if (choice)
                panel.createNote(choice.id, values);
        }
        contentItem: ColumnLayout {
            ComboBox {
                id: captureSelect
                Layout.fillWidth: true
                model: panel.vault.captures
                textRole: "label"
            }
            Repeater {
                id: prompts
                model: {
                    const choice = panel.vault.captures[captureSelect.currentIndex];
                    return choice ? choice.fields : [];
                }
                TextField {
                    id: field
                    required property string modelData
                    readonly property string prompt: modelData
                    Layout.fillWidth: true
                    placeholderText: prompt
                    Accessible.name: prompt
                    Connections {
                        target: captureDialog
                        function onOpened() { field.clear(); }
                    }
                }
            }
        }
    }
}
