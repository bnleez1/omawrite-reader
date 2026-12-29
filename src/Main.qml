import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtQuick.Window
import "EditorMutations.js" as EditorMutations
import "MarkdownTables.js" as MarkdownTables

ApplicationWindow {
    id: win
    width: 1280
    height: 820
    minimumWidth: 720
    minimumHeight: 520
    visible: true
    title: (backend.modified ? "* " : "") + backend.fileName + " - " + qsTr("Write")

    readonly property bool darkMode: backend.darkMode
    readonly property color pageColor: backend.themeBackground
    readonly property color textColor: backend.themeForeground
    readonly property color mutedColor: darkMode ? "#909191" : "#aeb1b5"
    readonly property color selectionFill: backend.themeSelection
    readonly property color selectionTextColor: backend.themeSelectionForeground
    // The theme's shade for panels, which the search bar, font picker and
    // tooltips sit on.
    readonly property color panelColor: backend.themePanelBackground
    // The desktop's text size knob (GNOME's text-scaling-factor, which
    // `omarchy display text size` drives) anchored so its 12px default leaves
    // the app at the sizes it was designed around, times the user's own
    // text size set with Ctrl+= / Ctrl+- / Ctrl+wheel.
    readonly property real textScale: backend.textScale
    readonly property int editorFontPixelSize: scaledSize(20)
    readonly property int footerHeight: scaledSize(32)
    // Never wider than the Flickable's viewport, whatever the floor asks for:
    // a tiling compositor can resize the window below its minimum width.
    readonly property int editorWidth: Math.min(
        Math.round(writerFontMetrics.averageCharacterWidth * 65),
        Math.max(360, pageWidth - Math.round(writerFontMetrics.averageCharacterWidth * 20)),
        Math.max(0, pageWidth - 48))
    property bool closeConfirmed: false
    property bool searchOpen: false
    property bool searchUpdating: false
    property bool searchReplacing: false
    property var searchMatches: []
    property int searchMatchIndex: -1
    property url pendingOpenUrl
    property string pendingAction: ""
    property bool replaceOpen: false
    property bool awaitingPendingSave: false
    property int lastWindowVisibility: Window.Windowed
    // Read mode shows the document rendered. Its first edit asks first, as
    // its edits come back to the source as plain Markdown.
    property bool readMode: false
    property bool readEditsAllowed: false
    property bool readerLoading: false
    property bool applyingReaderEdits: false

    // The vault: a folder of notes, as Obsidian keeps one, with tabs, a file
    // tree, search and [[links]] across it. The tests load this file without
    // one, and then none of it shows.
    readonly property var vaultApi: typeof vault !== "undefined" ? vault : null
    readonly property bool hasVault: vaultApi !== null && vaultApi.root.length > 0
    readonly property string currentPath: localPath(backend.fileUrl)
    property bool leftOpen: vaultApi ? vaultApi.setting("leftOpen", true) === true
                                       || vaultApi.setting("leftOpen", true) === "true" : false
    property bool rightOpen: vaultApi ? vaultApi.setting("rightOpen", false) === true
                                        || vaultApi.setting("rightOpen", false) === "true" : false
    readonly property int defaultLeftPanelWidth: 270
    readonly property int defaultRightPanelWidth: 260
    property real preferredLeftPanelWidth: vaultApi
        ? Number(vaultApi.setting("leftPanelWidth", defaultLeftPanelWidth)) || defaultLeftPanelWidth
        : defaultLeftPanelWidth
    property real preferredRightPanelWidth: vaultApi
        ? Number(vaultApi.setting("rightPanelWidth", defaultRightPanelWidth)) || defaultRightPanelWidth
        : defaultRightPanelWidth
    readonly property int minimumLeftPanelWidth: scaledSize(218)
    readonly property int minimumRightPanelWidth: scaledSize(210)
    readonly property int sidebarSpace: Math.max(0, width - scaledSize(480))
    readonly property bool showLeftPanel: vaultApi !== null && leftOpen
        && sidebarSpace >= minimumLeftPanelWidth
    readonly property bool showRightPanel: vaultApi !== null && rightOpen
        && sidebarSpace >= minimumRightPanelWidth + (showLeftPanel ? minimumLeftPanelWidth : 0)
    readonly property int leftPanelWidth: showLeftPanel
        ? Math.max(minimumLeftPanelWidth, Math.min(scaledSize(preferredLeftPanelWidth),
            sidebarSpace - (showRightPanel ? minimumRightPanelWidth : 0)))
        : 0
    readonly property int rightPanelWidth: showRightPanel
        ? Math.max(minimumRightPanelWidth, Math.min(scaledSize(preferredRightPanelWidth),
            sidebarSpace - leftPanelWidth))
        : 0
    readonly property int tabBarHeight: vaultApi ? scaledSize(34) : 0
    readonly property int pageWidth: width - leftPanelWidth - rightPanelWidth
    property var tabs: [{ path: "" }]
    property int currentTab: 0
    property bool nextFileInNewTab: typeof launchedWithFile !== "undefined" && launchedWithFile
    property var history: []
    property int historyIndex: -1
    property bool navigatingHistory: false
    property bool restoringTab: false
    property var pendingJump: null
    property var expandedFolders: []
    property var docOutline: []
    property var docProperties: []
    property var docOutgoing: []
    property var docBacklinks: []
    property var docVideoEmbeds: []
    readonly property int backlinkCount: hasVault && vaultApi.revision >= 0
        ? vaultApi.backlinkCount(currentPath) : 0

    onVisibilityChanged: {
        if (visibility !== Window.Hidden && visibility !== Window.Minimized)
            lastWindowVisibility = visibility;
    }

    Material.theme: darkMode ? Material.Dark : Material.Light
    Material.accent: backend.themeAccent
    color: pageColor

    onClosing: function(close) {
        flushReaderEdits();
        saveWorkspace();
        if (closeConfirmed || !backend.modified)
            return;

        close.accepted = false;
        pendingAction = "close";
        if (!unsavedChangesDialog.opened)
            unsavedChangesDialog.open();
    }

    function updateVideoEmbedLayout() {
        if (!readMode || !docVideoEmbeds || docVideoEmbeds.length === 0) {
            if (typeof videoEmbeds !== "undefined" && videoEmbeds)
                videoEmbeds.cardYs = [];
            return;
        }
        if (typeof videoEmbeds === "undefined" || !videoEmbeds)
            return;
        var prevLoading = readerLoading;
        readerLoading = true;
        videoEmbeds.cardYs = backend.layoutVideoEmbeds(reader.textDocument, videoEmbeds.cardHeights());
        readerLoading = prevLoading;
    }

    function renderReader() {
        readerLoading = true;
        docVideoEmbeds = backend.videoEmbeds();
        reader.text = backend.readingHtml(String(backend.themeAccent));
        readerLoading = false;
        Qt.callLater(updateVideoEmbedLayout);
    }

    function setReadMode(on) {
        if (on === readMode)
            return;
        if (on) {
            if (searchOpen)
                closeSearch();
            var editorRange = Math.max(1, editorFlick.contentHeight - editorFlick.height);
            var fraction = editorFlick.contentY / editorRange;
            renderReader();
            readMode = true;
            readerFlick.contentY = Math.max(0, Math.round(
                fraction * Math.max(0, readerFlick.contentHeight - readerFlick.height)));
            reader.forceActiveFocus();
        } else {
            flushReaderEdits();
            readMode = false;
            editor.forceActiveFocus();
        }
        saveWorkspace();
    }

    // Writes read mode's edits to the source document, as one undo step.
    function flushReaderEdits() {
        if (!readerSync.running)
            return;
        readerSync.stop();
        applyReaderEdits();
    }

    function applyReaderEdits() {
        var markdown = backend.markdownFromReading(reader.textDocument);
        if (markdown === backend.documentText())
            return;
        applyingReaderEdits = true;
        editor.replaceText(0, editor.length, markdown);
        applyingReaderEdits = false;
    }

    function allowReadEdits() {
        readEditsAllowed = true;
        backend.setStatus(qsTr("Read-mode edits are saved as Markdown."));
        reader.forceActiveFocus();
    }

    function requestOpen(url) {
        var path = localPath(url);
        if (/\.pdf$/i.test(path)) {
            pdfViewer.openFile(url, path.slice(path.lastIndexOf("/") + 1));
            return;
        }
        flushReaderEdits();
        // A note with a file behind it would be auto-saved a moment later
        // anyway, so moving to another one saves it first rather than asking.
        if (backend.modified && String(backend.fileUrl).length > 0 && !backend.autoSaveSuspended())
            backend.save();
        if (!backend.modified) {
            openNow(url);
            return;
        }
        pendingOpenUrl = url;
        pendingAction = "open";
        unsavedChangesDialog.open();
    }

    function completePendingAction() {
        var action = pendingAction;
        pendingAction = "";
        if (action === "close") {
            closeConfirmed = true;
            close();
        } else if (action === "open") {
            openNow(pendingOpenUrl);
        }
    }

    function openNow(url) {
        rememberTabPosition();
        restoringTab = true;
        backend.open(url);
        nextFileInNewTab = false;
        Qt.callLater(afterOpen);
    }

    // ---- Vault: tabs, navigation and links ----

    function localPath(url) {
        var text = String(url);
        if (text.indexOf("file://") !== 0)
            return "";
        try {
            return decodeURIComponent(text.slice(7));
        } catch (error) {
            return text.slice(7);
        }
    }

    function fileUrlFor(path) {
        return "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    function tabIndexOf(path) {
        for (var i = 0; i < tabs.length; ++i) {
            if (tabs[i].path === path)
                return i;
        }
        return -1;
    }

    // Opens Markdown in a tab, PDFs in the viewer, and other files externally.
    function openPath(absolute, newTab, jump) {
        if (!absolute || absolute.length === 0)
            return;
        if (/\.pdf$/i.test(absolute)) {
            requestOpen(fileUrlFor(absolute));
            return;
        }
        if (!/\.(md|markdown|txt)$/i.test(absolute)) {
            Qt.openUrlExternally(fileUrlFor(absolute));
            return;
        }
        pendingJump = jump || null;
        if (absolute === currentPath) {
            afterOpen();
            return;
        }
        nextFileInNewTab = newTab === true && tabIndexOf(absolute) < 0;
        requestOpen(fileUrlFor(absolute));
    }

    function openExternalPath(path) {
        if (!path || path.length === 0)
            return;
        if (vaultApi && !hasVault) {
            var detected = vaultApi.vaultForFile(path);
            if (detected.length > 0)
                vaultApi.setRoot(detected);
        }
        openPath(path, true);
        win.show();
        win.raise();
        win.requestActivate();
    }

    function rememberTabPosition() {
        if (restoringTab)
            return;
        var tab = tabs[currentTab];
        if (!tab || tab.path !== currentPath || currentPath.length === 0)
            return;
        tab.caret = editor.cursorPosition;
        tab.editorY = editorFlick.contentY;
        tab.readerY = readerFlick.contentY;
        tab.read = readMode;
    }

    function afterOpen() {
        restoringTab = false;
        if (applyPendingJump())
            return;
        var tab = tabs[currentTab];
        if (!tab || tab.path !== currentPath || tab.caret === undefined)
            return;
        setReadMode(tab.read === true);
        editor.cursorPosition = Math.min(tab.caret, editor.length);
        editorFlick.scrollTo(editorFlick.clampContentY(tab.editorY || 0));
        var targetReaderY = tab.readerY || 0;
        Qt.callLater(function() {
            readerFlick.contentY = Math.max(0, Math.min(targetReaderY,
                                                        Math.max(0, readerFlick.contentHeight - readerFlick.height)));
        });
    }

    function applyPendingJump() {
        var jump = pendingJump;
        pendingJump = null;
        if (!jump)
            return false;
        if (jump.task !== undefined)
            return toggleIndexedTask(jump.task);
        if (jump.heading !== undefined && vaultApi) {
            var headings = vaultApi.outline(backend.documentText());
            var wanted = jump.heading.trim().toLowerCase();
            for (var i = 0; i < headings.length; ++i) {
                if (headings[i].text.toLowerCase() === wanted) {
                    jumpToHeading(i, headings[i]);
                    return true;
                }
            }
            return false;
        }
        if (jump.anchor !== undefined && vaultApi) {
            var anchoredHeadings = vaultApi.outline(backend.documentText());
            for (var index = 0; index < anchoredHeadings.length; ++index) {
                if (anchoredHeadings[index].anchor === jump.anchor) {
                    jumpToHeading(index, anchoredHeadings[index]);
                    return true;
                }
            }
            return false;
        }
        if (jump.position !== undefined) {
            setReadMode(false);
            revealEditorRange(jump.position, jump.length || 0);
            return true;
        }
        return false;
    }

    function revealEditorRange(position, length) {
        var start = Math.min(position, editor.length);
        editor.select(start, Math.min(editor.length, start + length));
        var rect = editor.positionToRectangle(start);
        editorFlick.scrollTo(editorFlick.clampContentY(editor.y + rect.y - editorFlick.height / 3));
        editor.forceActiveFocus();
    }

    function toggleIndexedTask(task) {
        if (task.path !== currentPath)
            return false;
        setReadMode(false);
        var text = backend.documentText();
        var end = text.indexOf("\n", task.position);
        if (end < 0)
            end = text.length;
        if ((task.position > 0 && text.charAt(task.position - 1) !== "\n")
                || text.slice(task.position, end) !== task.line) {
            backend.setStatus(qsTr("The task changed. Save the note to refresh Tasks."));
            vaultApi.rescan();
            return true;
        }
        var marker = task.position + task.marker;
        editor.replaceText(marker, marker + 1, task.completed ? " " : "x");
        revealEditorRange(marker, 0);
        return true;
    }

    function jumpToHeading(index, heading) {
        if (readMode && vaultApi) {
            var position = vaultApi.readerHeadingPosition(reader.textDocument, index, heading.text);
            if (position < 0)
                return;
            var rect = reader.positionToRectangle(position);
            readerFlick.contentY = Math.max(0, Math.min(reader.y + rect.y - scaledSize(12),
                                                        readerFlick.contentHeight - readerFlick.height));
        } else {
            editor.cursorPosition = Math.min(heading.position, editor.length);
            var line = editor.positionToRectangle(editor.cursorPosition);
            editorFlick.scrollTo(editorFlick.clampContentY(editor.y + line.y - scaledSize(12)));
            editor.forceActiveFocus();
        }
    }

    // Keeps the tabs in step with the file the editor holds, however it got
    // there: a tab, a link, the open dialog, or Save As.
    function trackOpenFile() {
        var path = currentPath;
        if (path.length === 0)
            return;
        var next = tabs.slice();
        var found = tabIndexOf(path);
        if (found >= 0) {
            currentTab = found;
        } else if (nextFileInNewTab && next[currentTab] && next[currentTab].path !== "") {
            next.splice(currentTab + 1, 0, { path: path });
            tabs = next;
            currentTab = currentTab + 1;
        } else {
            next[Math.min(currentTab, next.length - 1)] = { path: path };
            tabs = next;
        }
        nextFileInNewTab = false;
        if (!navigatingHistory && history[historyIndex] !== path) {
            history = history.slice(0, historyIndex + 1).concat([path]);
            historyIndex = history.length - 1;
        }
        navigatingHistory = false;
        if (hasVault)
            vaultApi.recordRecentFile(path);
        saveWorkspace();
        if (vaultSidebar.item)
            vaultSidebar.item.reveal(path);
        infoRefresh.restart();
    }

    function activateTab(index) {
        if (index < 0 || index >= tabs.length)
            return;
        if (tabs[index].path === "") {
            currentTab = index;
            return;
        }
        openPath(tabs[index].path, false);
    }

    function cycleTab(step) {
        if (tabs.length > 1)
            activateTab((currentTab + step + tabs.length) % tabs.length);
    }

    function closeTab(index) {
        if (tabs.length <= 1 || index < 0 || index >= tabs.length)
            return;
        if (index === currentTab) {
            var neighbour = tabs[index + 1 < tabs.length ? index + 1 : index - 1];
            openPath(neighbour.path, false);
            if (currentPath !== neighbour.path)
                return;
        }
        var current = tabs[currentTab].path;
        var next = tabs.filter(function(tab, i) { return i !== index; });
        tabs = next;
        currentTab = Math.max(0, tabIndexOf(current));
        saveWorkspace();
    }

    function goHistory(step) {
        var target = historyIndex + step;
        if (target < 0 || target >= history.length)
            return;
        historyIndex = target;
        navigatingHistory = true;
        openPath(history[target], false);
        navigatingHistory = false;
    }

    // Where a link leads: [[a note]] in the vault, a relative link to a
    // note beside this one, or anything else in its own app.
    function followLink(url, newTab) {
        if (url.indexOf("videoembed:") === 0) {
            var idx = parseInt(url.slice(11), 10);
            if (!isNaN(idx) && typeof videoEmbeds !== "undefined" && videoEmbeds) {
                var offset = videoEmbeds.focusEmbed(idx);
                readerFlick.contentY = Math.max(0, videoEmbeds.y + offset - scaledSize(12));
            }
            return;
        }
        if (url.toLowerCase().indexOf("omawrite:") === 0) {
            var omawritePath = backend.resolveOpenTarget(url);
            if (omawritePath.length > 0)
                openPath(omawritePath, newTab);
            return;
        }
        if (url.indexOf("file://") === 0 && /\.pdf$/i.test(localPath(url))) {
            requestOpen(url);
            return;
        }
        if (url.charAt(0) === "#" && vaultApi) {
            var anchor = url.slice(1);
            try {
                anchor = decodeURIComponent(anchor);
            } catch (error) {
            }
            pendingJump = { anchor: anchor };
            applyPendingJump();
            return;
        }
        if (url.indexOf("wikilink:") === 0) {
            var target = url.slice(9);
            try {
                target = decodeURIComponent(target);
            } catch (error) {
            }
            var heading = "";
            var hash = target.indexOf("#");
            if (hash >= 0) {
                heading = target.slice(hash + 1).replace(/^\^/, "");
                target = target.slice(0, hash);
            }
            target = target.split("|")[0].trim();
            if (!hasVault) {
                backend.setStatus(qsTr("Open a vault folder to follow [[links]]."));
                return;
            }
            var jump = heading.length > 0 ? { heading: heading } : null;
            var absolute = target.length === 0 ? currentPath : vaultApi.resolve(target, currentPath);
            if (absolute.length > 0)
                openPath(absolute, newTab, jump);
            else
                createNoteAndOpen(vaultApi.newNotePath(target, currentPath), newTab);
            return;
        }
        if (/^[a-z][a-z0-9+.-]*:/i.test(url) || currentPath.length === 0) {
            Qt.openUrlExternally(url);
            return;
        }
        var path = url.split("#")[0];
        try {
            path = decodeURIComponent(path);
        } catch (error) {
        }
        if (hasVault && /\.md$/i.test(path)) {
            var resolved = vaultApi.resolve(path, currentPath);
            if (resolved.length > 0) {
                openPath(resolved, newTab);
                return;
            }
        }
        var parts = (path.charAt(0) === "/" ? path
                     : currentPath.slice(0, currentPath.lastIndexOf("/") + 1) + path).split("/");
        var clean = [];
        for (var i = 0; i < parts.length; ++i) {
            if (parts[i] === "..")
                clean.pop();
            else if (parts[i] !== ".")
                clean.push(parts[i]);
        }
        openPath(clean.join("/"), newTab);
    }

    function insertMarkdown(text) {
        if (text.length === 0)
            return;
        setReadMode(false);
        editor.replaceText(editor.selectionStart, editor.selectionEnd, text);
        editor.forceActiveFocus();
    }

    function editTable(action) {
        flushReaderEdits();
        var change = MarkdownTables.edit(backend.documentText(), editor.cursorPosition, action);
        if (!change) {
            if (action !== "next" && action !== "previous")
                backend.setStatus(qsTr("Place the cursor in a Markdown table or on a blank line."));
            return false;
        }
        setReadMode(false);
        if (change.text !== undefined)
            editor.replaceText(change.start, change.end, change.text);
        editor.cursorPosition = change.caret;
        editor.forceActiveFocus();
        return true;
    }

    function createNoteAndOpen(absolute, newTab) {
        if (!vaultApi || absolute.length === 0)
            return;
        var created = vaultApi.createNote(absolute);
        if (created.length > 0)
            openPath(created, newTab);
    }

    function askNewNote(folder, here) {
        namePrompt.ask(qsTr("New Note"), here && folder.length > 0 ? folder : "", true,
                       qsTr("Untitled"), qsTr("Create"), { action: "note", folder: folder, here: here });
    }

    function askNewFolder(folder) {
        namePrompt.ask(qsTr("New Folder"), folder, true, "", qsTr("Create"),
                       { action: "folder", folder: folder });
    }

    function askTrash(path, isFolder) {
        namePrompt.ask(qsTr("Move to Trash?"), path, false, "", qsTr("Move to Trash"),
                       { action: "trash", path: path, folder: isFolder });
    }

    function promptAccepted(text, context) {
        if (!vaultApi)
            return;
        if (context.action === "note") {
            createNoteAndOpen(context.here ? vaultApi.notePathIn(context.folder, text)
                                           : vaultApi.newNotePath(text, currentPath), true);
        } else if (context.action === "folder") {
            var created = vaultApi.createFolder(context.folder, text);
            if (created.length > 0 && context.folder.length > 0
                    && expandedFolders.indexOf(context.folder) < 0)
                setExpandedFolders(expandedFolders.concat([context.folder]));
        } else if (context.action === "trash") {
            var absolute = vaultApi.absolutePath(context.path);
            var inside = function(path) {
                return path === absolute || (context.folder && path.indexOf(absolute + "/") === 0);
            };
            if (inside(currentPath)) {
                var other = tabs.filter(function(tab) { return !inside(tab.path) && tab.path !== ""; });
                if (other.length === 0) {
                    backend.setStatus(qsTr("Open another note before moving this one to the trash."));
                    return;
                }
                openPath(other[0].path, false);
                if (inside(currentPath))
                    return;
            }
            tabs = tabs.filter(function(tab) { return !inside(tab.path); });
            currentTab = Math.max(0, tabIndexOf(currentPath));
            vaultApi.moveToTrash(context.path);
            saveWorkspace();
        }
    }

    function setExpandedFolders(folders) {
        expandedFolders = folders;
        if (vaultApi)
            vaultApi.setSetting("expanded", JSON.stringify(folders));
    }

    function toggleLeftPanel() {
        leftOpen = !leftOpen;
        vaultApi.setSetting("leftOpen", leftOpen);
    }

    function toggleRightPanel() {
        rightOpen = !rightOpen;
        vaultApi.setSetting("rightOpen", rightOpen);
        if (rightOpen)
            refreshInfo();
    }

    function openVaultSearch() {
        if (!vaultApi)
            return;
        if (!leftOpen)
            toggleLeftPanel();
        var selected = readMode ? reader.selectedText : editor.selectedText;
        Qt.callLater(function() {
            if (vaultSidebar.item)
                vaultSidebar.item.showSearch(selected.indexOf("\n") < 0 ? selected : "");
        });
    }

    function saveWorkspace() {
        if (!vaultApi)
            return;
        rememberTabPosition();
        var cleanTabs = tabs.filter(function(tab) { return tab && tab.path && tab.path.length > 0; });
        var currentPathNow = currentPath;
        var activeIndex = 0;
        for (var i = 0; i < cleanTabs.length; ++i) {
            if (cleanTabs[i].path === currentPathNow) {
                activeIndex = i;
                break;
            }
        }
        var payload = JSON.stringify({
            root: hasVault ? vaultApi.root : "",
            tabs: cleanTabs.map(function(tab) { return tab.path; }),
            tabStates: cleanTabs.map(function(tab) {
                return {
                    path: tab.path,
                    read: tab.read === true,
                    caret: tab.caret || 0,
                    editorY: tab.editorY || 0,
                    readerY: tab.readerY || 0
                };
            }),
            current: activeIndex
        });
        if (hasVault)
            vaultApi.setSetting("workspace", payload);
        else if (cleanTabs.length > 0)
            vaultApi.setSetting("lastSession", payload);
    }

    function restoreWorkspace() {
        if (!vaultApi)
            return;
        try {
            expandedFolders = JSON.parse(vaultApi.setting("expanded", "[]"));
        } catch (error) {
            expandedFolders = [];
        }
        var key = hasVault ? "workspace" : "lastSession";
        var saved;
        try {
            saved = JSON.parse(vaultApi.setting(key, "{}"));
        } catch (error) {
            return;
        }
        if (!saved || !saved.tabs)
            return;
        if (hasVault && saved.root !== vaultApi.root)
            return;
        var stateByPath = {};
        if (saved.tabStates && saved.tabStates.length) {
            for (var i = 0; i < saved.tabStates.length; ++i) {
                var st = saved.tabStates[i];
                if (st && st.path)
                    stateByPath[st.path] = st;
            }
        }
        var paths = saved.tabs.filter(function(path) { return vaultApi.fileExists(path); });
        if (paths.length === 0)
            return;
        tabs = paths.map(function(path) {
            var st = stateByPath[path];
            if (st) {
                return {
                    path: path,
                    read: st.read === true,
                    caret: st.caret || 0,
                    editorY: st.editorY || 0,
                    readerY: st.readerY || 0
                };
            }
            return { path: path };
        });
        currentTab = Math.max(0, Math.min(saved.current || 0, tabs.length - 1));
        if (!(typeof launchedWithFile !== "undefined" && launchedWithFile))
            openPath(tabs[currentTab].path, false);
    }

    function refreshInfo() {
        if (!vaultApi)
            return;
        var text = backend.documentText();
        docOutline = vaultApi.outline(text);
        docProperties = vaultApi.properties(text);
        docOutgoing = vaultApi.outgoingLinks(text, currentPath);
        docBacklinks = hasVault ? vaultApi.backlinks(currentPath) : [];
    }

    // The [[link]] being typed at the caret, if any, offers the notes it
    // could lead to.
    function updateLinkCompletion() {
        if (!hasVault || readMode) {
            linkCompleter.close();
            return;
        }
        var caret = editor.cursorPosition;
        var from = Math.max(0, caret - 200);
        var before = editor.getText(from, caret);
        before = before.slice(before.lastIndexOf("\n") + 1);
        var match = before.match(/\[\[([^\[\]|#\n]*)$/);
        if (!match || editor.selectionStart !== editor.selectionEnd) {
            linkCompleter.close();
            return;
        }
        linkCompleter.anchorStart = caret - match[1].length - 2;
        var rect = editor.cursorRectangle;
        linkCompleter.x = Math.max(0, Math.min(rect.x, editor.width - linkCompleter.width));
        linkCompleter.y = rect.y + rect.height + 4;
        linkCompleter.update(match[1]);
    }

    function acceptLinkCompletion(row) {
        if (!row) {
            linkCompleter.close();
            return;
        }
        var start = linkCompleter.anchorStart;
        var end = editor.cursorPosition;
        if (editor.getText(end, end + 2) === "]]")
            end += 2;
        linkCompleter.close();
        EditorMutations.replaceRange(editor, start, end, "[[" + row.insert + "]]");
    }

    FontMetrics {
        id: writerFontMetrics
        font.family: backend.editorFont
        font.pixelSize: win.editorFontPixelSize
    }

    // Every hardcoded size in the interface is expressed at text scale 1.
    function scaledSize(pixels) {
        return Math.max(1, Math.round(pixels * win.textScale));
    }

    function toggleFullScreen() {
        win.visibility = win.visibility === Window.FullScreen
            ? Window.Windowed
            : Window.FullScreen;
    }

    // Only the search field and the next and previous controls select a
    // match. When the document changes underneath, the matches follow along
    // without taking the writer's caret.
    function updateSearch(selectMatch) {
        searchDelay.stop();
        var previous = searchMatchIndex >= 0 ? searchMatches[searchMatchIndex] : 0;
        searchMatches = backend.searchMatches(searchField.text);
        searchMatchIndex = selectMatch ? (searchMatches.length > 0 ? 0 : -1)
                                       : matchAtOrAfter(previous);
        showSearchMatch(selectMatch);
    }

    function matchAtOrAfter(position) {
        for (var i = 0; i < searchMatches.length; ++i) {
            if (searchMatches[i] >= position)
                return i;
        }
        return searchMatches.length > 0 ? 0 : -1;
    }

    function showSearchMatch(selectMatch) {
        var start = searchMatchIndex >= 0 ? searchMatches[searchMatchIndex] : -1;
        searchUpdating = true;
        backend.setSearchHighlight(searchField.text, start);
        if (selectMatch && start >= 0) {
            editor.select(start, start + searchField.text.length);
            editorFlick.ensureCursorVisible();
        }
        searchUpdating = false;
    }

    // Typing in the search field waits for a pause before searching, so
    // anything that acts on the matches catches up with the field first.
    function flushSearch() {
        if (searchDelay.running)
            updateSearch(true);
    }

    function moveSearch(direction) {
        // A pending search lands on its first match, which is where the
        // writer meant to go, rather than one past it.
        if (searchDelay.running) {
            updateSearch(true);
            return;
        }
        if (searchMatches.length === 0)
            return;
        searchMatchIndex = (searchMatchIndex + direction + searchMatches.length)
                           % searchMatches.length;
        showSearchMatch(true);
    }

    // The matches stop following the field and the text while the bar is
    // closed, and a search still waiting for a pause is dropped on closing,
    // so opening the bar searches again for what the field holds.
    function openSearch(withReplace) {
        setReadMode(false);
        searchOpen = true;
        if (withReplace)
            replaceOpen = true;
        searchField.forceActiveFocus();
        searchField.selectAll();
        // A search still waiting in an open bar lands on its first match.
        updateSearch(searchDelay.running);
    }

    function closeSearch() {
        searchDelay.stop();
        // Hand focus to the editor before hiding the bar. Hiding the field
        // that holds focus leaves the input method with nothing focused for
        // a moment, and fcitx5 can then miss the next Ctrl+F.
        Qt.inputMethod.reset();
        editor.forceActiveFocus();
        searchOpen = false;
        searchUpdating = true;
        backend.setSearchHighlight("", -1);
        editor.deselect();
        searchUpdating = false;
        replaceOpen = false;
    }

    // Restyling a large document for each letter typed makes typing a word
    // stall, so the search waits until the typing pauses.
    Timer {
        id: searchDelay
        interval: 150
        onTriggered: win.updateSearch(true)
    }

    Shortcut {
        sequence: "Ctrl+S"
        enabled: !pdfViewer.visible
        onActivated: {
            win.flushReaderEdits();
            backend.save();
        }
    }

    Shortcut {
        sequence: "Ctrl+E"
        enabled: !pdfViewer.visible
        onActivated: win.setReadMode(!win.readMode)
    }

    // Read mode's edits reach the source a moment after typing pauses.
    Timer {
        id: readerSync
        interval: 400
        onTriggered: win.applyReaderEdits()
    }

    Shortcut {
        sequence: "Ctrl+H"
        enabled: !pdfViewer.visible
        onActivated: win.openSearch(true)
    }

    Shortcut {
        sequence: "Ctrl+B"
        context: Qt.WindowShortcut
        enabled: !win.readMode && !pdfViewer.visible
        onActivated: editor.wrapSelection("**")
    }

    Shortcut {
        sequence: "Ctrl+I"
        context: Qt.WindowShortcut
        enabled: !win.readMode && !pdfViewer.visible
        onActivated: editor.wrapSelection("*")
    }

    Shortcut {
        sequence: "Ctrl+Shift+X"
        context: Qt.WindowShortcut
        enabled: !win.readMode && !pdfViewer.visible
        onActivated: editor.wrapSelection("~~")
    }

    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.WindowShortcut
        enabled: !win.readMode && !pdfViewer.visible
        onActivated: editor.insertLink()
    }

    Shortcut {
        sequences: ["Ctrl+?", "Ctrl+/", "F1"]
        onActivated: shortcutsDialog.open()
    }

    Shortcut {
        // Ctrl++ is a different shortcut to Qt, not a shifted Ctrl+=, and it is
        // the only one a layout that puts + on its own key can reach.
        sequences: ["Ctrl+=", "Ctrl++"]
        onActivated: backend.increaseTextSize()
    }

    Shortcut {
        sequence: "Ctrl+-"
        onActivated: backend.decreaseTextSize()
    }

    Shortcut {
        sequence: "Ctrl+0"
        onActivated: backend.resetTextSize()
    }

    Shortcut {
        sequence: "Ctrl+O"
        onActivated: win.hasVault ? quickSwitcher.open() : backend.openDialog()
    }

    Shortcut {
        sequence: "Ctrl+N"
        onActivated: win.hasVault ? win.askNewNote("", false) : backend.newWindow()
    }

    Shortcut {
        sequence: "Ctrl+T"
        enabled: win.hasVault
        onActivated: win.askNewNote("", false)
    }

    Shortcut {
        sequence: "Ctrl+Shift+O"
        enabled: win.vaultApi !== null
        onActivated: backend.openDialog()
    }

    Shortcut {
        sequence: "Ctrl+Shift+N"
        enabled: win.vaultApi !== null
        onActivated: backend.newWindow()
    }

    Shortcut {
        sequence: "Ctrl+Shift+F"
        enabled: win.vaultApi !== null
        onActivated: win.openVaultSearch()
    }

    Shortcut {
        sequence: "Ctrl+Shift+E"
        enabled: win.vaultApi !== null
        onActivated: win.toggleLeftPanel()
    }

    Shortcut {
        sequence: "Ctrl+Shift+B"
        enabled: win.vaultApi !== null
        onActivated: win.toggleRightPanel()
    }

    Shortcut {
        sequence: "Ctrl+W"
        enabled: win.vaultApi !== null || pdfViewer.opened
        onActivated: {
            if (pdfViewer.opened)
                pdfViewer.close();
            else
                win.closeTab(win.currentTab);
        }
    }

    Shortcut {
        sequences: ["Ctrl+Tab", "Ctrl+PgDown"]
        enabled: win.vaultApi !== null
        onActivated: win.cycleTab(1)
    }

    Shortcut {
        sequences: ["Ctrl+Shift+Tab", "Ctrl+Backtab", "Ctrl+PgUp"]
        enabled: win.vaultApi !== null
        onActivated: win.cycleTab(-1)
    }

    Shortcut {
        sequence: "Alt+Left"
        enabled: win.vaultApi !== null
        onActivated: win.goHistory(-1)
    }

    Shortcut {
        sequence: "Alt+Right"
        enabled: win.vaultApi !== null
        onActivated: win.goHistory(1)
    }

    Shortcut {
        sequence: "Ctrl+Shift+S"
        enabled: !pdfViewer.visible
        onActivated: { win.flushReaderEdits(); backend.saveAsDialog() }
    }

    Shortcut {
        sequence: "Ctrl+P"
        enabled: !pdfViewer.visible
        onActivated: { win.flushReaderEdits(); backend.printDocument() }
    }

    Shortcut {
        sequence: "Ctrl+Shift+P"
        enabled: !pdfViewer.visible
        onActivated: { win.flushReaderEdits(); backend.exportPdfDialog() }
    }

    Shortcut {
        sequence: "Ctrl+Shift+H"
        enabled: !pdfViewer.visible
        onActivated: { win.flushReaderEdits(); backend.openInHype() }
    }

    Shortcut {
        sequence: "Ctrl+Shift+C"
        enabled: !pdfViewer.visible
        onActivated: { win.flushReaderEdits(); backend.copyAsHtml() }
    }

    Shortcut {
        sequences: ["Meta+F", "F11"]
        onActivated: toggleFullScreen()
    }

    Shortcut {
        sequence: "Ctrl+Z"
        context: Qt.WindowShortcut
        enabled: !pdfViewer.visible
        onActivated: win.readMode ? reader.undo() : editor.undo()
    }

    Shortcut {
        sequences: ["Ctrl+Shift+Z", "Ctrl+Y"]
        context: Qt.WindowShortcut
        enabled: !pdfViewer.visible
        onActivated: win.readMode ? reader.redo() : editor.redo()
    }

    Shortcut {
        sequence: "Ctrl+F"
        enabled: !pdfViewer.visible
        onActivated: win.openSearch(false)
    }

    Shortcut {
        sequence: "Ctrl+G"
        enabled: win.searchOpen && !pdfViewer.visible
        onActivated: win.moveSearch(1)
    }

    Connections {
        target: backend

        function onOpenDialogRequested() {
            if (typeof filePicker !== "undefined" && filePicker)
                filePicker.openFile(backend.suggestedOpenDirectory());
        }

        function onSaveDialogRequested(suggestedUrl) {
            if (typeof filePicker !== "undefined" && filePicker)
                filePicker.saveFile(suggestedUrl);
        }

        function onExportPdfDialogRequested(suggestedUrl) {
            if (typeof filePicker !== "undefined" && filePicker)
                filePicker.exportPdf(suggestedUrl);
        }

        function onSaveSucceeded() {
            // Only a save the writer chose in the prompt carries out the
            // pending close or open, never an auto-save that lands meanwhile.
            const confirmed = win.awaitingPendingSave;
            win.awaitingPendingSave = false;
            if (win.vaultApi)
                win.vaultApi.rescan();
            if (confirmed && win.pendingAction !== "")
                win.completePendingAction();
        }

        // Inserting the file leaves the caret at its end; start at the top.
        function onFileOpened() {
            readerSync.stop();
            win.readEditsAllowed = false;
            editor.cursorPosition = 0;
            editorFlick.scrollTo(0);
            if (win.searchOpen) {
                win.searchMatchIndex = -1;
                win.updateSearch(false);
            }
            // A file with something in it opens in read mode; an empty one
            // is there to be written in, and an open Find bar works on the
            // source, so it keeps edit mode.
            if (win.searchOpen) {
                // Stay where the search is.
            } else if (backend.documentText().length > 0) {
                if (win.readMode)
                    win.renderReader();
                else
                    win.setReadMode(true);
                readerFlick.contentY = 0;
            } else {
                win.setReadMode(false);
            }
        }

        function onSaveFailed() {
            // A failed save leaves the document as it was, so the close or
            // open it was for is off; a later save must not carry it out.
            win.awaitingPendingSave = false;
            win.pendingAction = "";
        }

        function onFileUrlChanged() {
            win.trackOpenFile();
        }

        function onExternalChangeDetected(deleted, locallyModified) {
            externalChangeDialog.deleted = deleted;
            externalChangeDialog.locallyModified = locallyModified;
            externalChangeDialog.open();
        }
    }

    Connections {
        target: typeof filePicker !== "undefined" ? filePicker : null

        function onOpenSelected(url) {
            win.requestOpen(url);
        }

        function onSaveSelected(url) {
            backend.saveAs(url);
        }

        function onExportPdfSelected(url) {
            if (backend.exportPdf(url) && win.vaultApi)
                win.vaultApi.rescan();
        }

        function onFolderSelected(url) {
            if (win.vaultApi)
                win.vaultApi.setRoot(win.localPath(url));
        }

        function onCancelled(forSave) {
            if (forSave) {
                win.awaitingPendingSave = false;
                win.pendingAction = "";
            }
        }

        function onFailed(message, forSave) {
            if (forSave) {
                win.awaitingPendingSave = false;
                win.pendingAction = "";
            }
            backend.setStatus(message);
        }
    }

    PdfViewer {
        id: pdfViewer
        ui: win
        onDocumentReady: function(file) {
            if (win.hasVault)
                win.vaultApi.recordRecentFile(win.localPath(file));
        }
    }

    UnsavedChangesDialog {
        id: unsavedChangesDialog
        objectName: "unsavedChangesDialog"
        fileName: backend.fileName
        darkMode: win.darkMode
        pageColor: win.pageColor
        textScale: win.textScale
        textColor: win.textColor
        strongTextColor: win.textColor
        activeButtonColor: backend.themeAccent
        activeButtonLabelColor: backend.themeAccentForeground
        containerWidth: win.width
        containerHeight: win.height

        // Discard must still mean discard, so nothing is auto-saved while
        // the writer decides.
        onAboutToShow: backend.holdAutoSave(true)
        onClosed: backend.holdAutoSave(false)

        onDiscardRequested: {
            backend.discardRecovery();
            win.completePendingAction();
        }

        onSaveRequested: {
            win.awaitingPendingSave = true;
            backend.save();
        }
        onCancelRequested: {
            win.pendingAction = "";
            win.nextFileInNewTab = false;
            win.pendingJump = null;
        }
    }

    ExternalChangeDialog {
        id: externalChangeDialog
        darkMode: win.darkMode
        pageColor: win.pageColor
        textScale: win.textScale
        textColor: win.textColor
        strongTextColor: win.textColor
        activeButtonColor: backend.themeAccent
        activeButtonLabelColor: backend.themeAccentForeground
        containerWidth: win.width
        containerHeight: win.height

        onKeepRequested: backend.keepExternalVersion()
        onReloadRequested: backend.reloadFromDisk()
    }

    ReadEditDialog {
        id: readEditDialog
        objectName: "readEditDialog"
        darkMode: win.darkMode
        pageColor: win.pageColor
        textScale: win.textScale
        textColor: win.textColor
        strongTextColor: win.textColor
        activeButtonColor: backend.themeAccent
        activeButtonLabelColor: backend.themeAccentForeground
        containerWidth: win.width
        containerHeight: win.height

        onEditRequested: win.allowReadEdits()
        onClosed: if (!win.readEditsAllowed) reader.forceActiveFocus()
    }

    ShortcutsDialog {
        id: shortcutsDialog
        vaultShortcuts: win.vaultApi !== null
        darkMode: win.darkMode
        pageColor: win.pageColor
        textScale: win.textScale
        textColor: win.textColor
        activeButtonColor: backend.themeAccent
        activeButtonLabelColor: backend.themeAccentForeground
        containerWidth: win.width
        containerHeight: win.height
    }

    component SidebarDivider: MouseArea {
        id: divider
        required property var ui
        property bool rightSide: false
        readonly property bool atRight: rightSide !== LayoutMirroring.enabled
        readonly property int panelWidth: rightSide ? ui.rightPanelWidth : ui.leftPanelWidth
        readonly property int otherWidth: rightSide ? ui.leftPanelWidth : ui.rightPanelWidth
        readonly property int minimumWidth: rightSide ? ui.minimumRightPanelWidth : ui.minimumLeftPanelWidth
        readonly property real preferredWidth: rightSide ? ui.preferredRightPanelWidth : ui.preferredLeftPanelWidth
        property real startX: 0
        property int startWidth: 0
        property real startPreference: 0

        visible: panelWidth > 0
        width: ui.scaledSize(9)
        x: (atRight ? parent.width - panelWidth : panelWidth) - Math.floor(width / 2)
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        z: 1
        hoverEnabled: true
        preventStealing: true
        cursorShape: Qt.SplitHCursor

        function setPreferredWidth(value) {
            if (rightSide)
                ui.preferredRightPanelWidth = value;
            else
                ui.preferredLeftPanelWidth = value;
        }

        function saveWidth() {
            ui.vaultApi.setSetting(rightSide ? "rightPanelWidth" : "leftPanelWidth", preferredWidth);
        }

        onPressed: function(mouse) {
            startX = mapToItem(null, mouse.x, 0).x;
            startWidth = panelWidth;
            startPreference = preferredWidth;
        }
        onPositionChanged: function(mouse) {
            if (!pressed)
                return;
            // Use window coordinates because the divider moves with the cursor.
            const moved = mapToItem(null, mouse.x, 0).x - startX;
            const proposed = Math.round(startWidth + (atRight ? -moved : moved));
            const bounded = Math.max(minimumWidth, Math.min(ui.sidebarSpace - otherWidth, proposed));
            if (bounded !== panelWidth)
                setPreferredWidth(bounded / ui.textScale);
        }
        onReleased: if (preferredWidth !== startPreference) saveWidth()
        onCanceled: setPreferredWidth(startPreference)
        onDoubleClicked: {
            setPreferredWidth(rightSide ? ui.defaultRightPanelWidth : ui.defaultLeftPanelWidth);
            saveWidth();
        }

        Rectangle {
            x: Math.floor(divider.width / 2)
            width: 1
            height: divider.height
            color: divider.containsMouse || divider.pressed
                ? backend.themeAccent : Qt.alpha(divider.ui.mutedColor, 0.2)
        }
    }

    // Right-to-left languages mirror the window; the Translator sets the
    // application's layout direction.
    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: Qt.application.layoutDirection === Qt.RightToLeft
        LayoutMirroring.childrenInherit: true

        Flickable {
            id: editorFlick
            objectName: "editorScroll"
            visible: !win.readMode
            anchors.fill: parent
            anchors.leftMargin: 24 + win.leftPanelWidth
            anchors.rightMargin: 24 + win.rightPanelWidth
            // Inset the scrolling area by the footer strip at both ends, so
            // scrolled text never runs under the footer buttons, status, or
            // word count, and stops just as far short of the top edge.
            anchors.topMargin: win.footerHeight + win.tabBarHeight
            anchors.bottomMargin: win.footerHeight
            clip: true
            contentWidth: width
            contentHeight: Math.max(height, editor.y + editor.implicitHeight + 220)
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
                // Wheel scrolling moves contentY directly rather than
                // flicking the Flickable, so the bar has to be told about
                // that activity; linger briefly after the last event.
                active: hovered || pressed || wheelScroll.running || scrollLinger.running
            }

            // Also lingers after paging through the document from the
            // keyboard, so the bar shows where the jump landed. Writing past
            // the bottom edge scrolls too, but leaves the bar hidden.
            Timer {
                id: scrollLinger
                objectName: "scrollLinger"
                interval: 600
            }

            // Flickable turns a wheel notch into a flick sized by the small
            // application font, which crawls next to a browser. Reproduce
            // Chromium's wheel physics instead (cc::ScrollOffsetAnimationCurve):
            // each notch moves 3 lines of 40px towards a running target, the
            // animation gets shorter as the outstanding distance grows, and a
            // notch landing mid-animation carries the current velocity into
            // the new curve, so sustained spinning keeps picking up speed.
            readonly property real wheelStep: win.scaledSize(120)

            FrameAnimation {
                id: wheelScroll
                running: false

                property real startY: 0
                property real targetY: 0
                property real duration: 0.2
                // Cubic bezier easing; ease-in-out (0.42, 0, 0.58, 1) for a
                // fresh scroll, with y1 tilted on retarget so the curve's
                // initial slope matches the velocity it inherits.
                property real cx1: 0.42
                property real cy1: 0
                readonly property real cx2: 0.58
                readonly property real cy2: 1

                onTriggered: {
                    var x = elapsedTime / duration;
                    if (x >= 1) {
                        editorFlick.contentY = editorFlick.snapToPixel(targetY);
                        stop();
                        return;
                    }
                    editorFlick.contentY = editorFlick.snapToPixel(
                        startY + (targetY - startY) * curveY(solveCurve(x)));
                }

                function begin(from, to, dur, slope) {
                    startY = from;
                    targetY = to;
                    duration = dur;
                    cx1 = 0.42;
                    cy1 = 0.42 * Math.max(-1000, Math.min(1000, slope));
                    restart();
                }

                function retarget(newTarget) {
                    var s = solveCurve(Math.min(1, elapsedTime / duration));
                    var pos = startY + (targetY - startY) * curveY(s);
                    var delta = newTarget - pos;
                    if (Math.abs(delta) < 0.5) {
                        editorFlick.contentY = newTarget;
                        stop();
                        return;
                    }

                    var velocity = curveDY(s) / Math.max(1e-6, curveDX(s))
                        * (targetY - startY) / duration;
                    var dur = editorFlick.wheelDuration(delta);
                    // When already moving faster than the eased curve would,
                    // bound the duration by the time to target at the current
                    // velocity; the 2.5x covers the ease-out tail.
                    if (velocity !== 0 && delta / velocity > 0)
                        dur = Math.min(dur, delta / velocity * 2.5);
                    begin(pos, newTarget, dur, velocity * dur / delta);
                }

                // Cubic bezier through (0,0), (cx1,cy1), (cx2,cy2), (1,1),
                // evaluated by Newton-solving the curve parameter from x.
                function curveX(s) { return 3 * s * (1 - s) * ((1 - s) * cx1 + s * cx2) + s * s * s; }
                function curveY(s) { return 3 * s * (1 - s) * ((1 - s) * cy1 + s * cy2) + s * s * s; }
                function curveDX(s) { return 3 * (1 - s) * (1 - s) * cx1 + 6 * (1 - s) * s * (cx2 - cx1) + 3 * s * s * (1 - cx2); }
                function curveDY(s) { return 3 * (1 - s) * (1 - s) * cy1 + 6 * (1 - s) * s * (cy2 - cy1) + 3 * s * s * (1 - cy2); }

                function solveCurve(x) {
                    var s = x;
                    for (var i = 0; i < 8; ++i) {
                        var error = curveX(s) - x;
                        if (Math.abs(error) < 0.001)
                            break;
                        var d = curveDX(s);
                        if (Math.abs(d) < 1e-6)
                            break;
                        s = Math.max(0, Math.min(1, s - error / d));
                    }
                    return s;
                }
            }

            WheelHandler {
                // Wayland compositors route every pointer's scroll through
                // one seat device that Qt classifies as a touchpad, so the
                // device type cannot tell a mouse wheel from two-finger
                // scrolling. Distinguish by event shape instead: discrete
                // wheel notches arrive with only angleDelta set, while
                // finger scrolling carries pixel-precise pixelDelta.
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: function(wheel) {
                    if (wheel.modifiers & Qt.ControlModifier) {
                        editorFlick.zoomByWheel(wheel);
                        wheel.accepted = true;
                        return;
                    }

                    scrollLinger.restart();
                    if (wheel.pixelDelta.y !== 0)
                        editorFlick.scrollTo(editorFlick.clampContentY(editorFlick.contentY - wheel.pixelDelta.y));
                    else
                        editorFlick.scrollByWheel(wheel);
                    wheel.accepted = true;
                }
            }

            onMovementStarted: wheelScroll.stop()
            onContentYChanged: editor.hoveredLinkUrl = ""

            // Ctrl+wheel changes the text size, as it does in a browser. A
            // wheel notch is a whole step, but a touchpad trickles in pixels,
            // so bank the fractions and step once a whole one is scrolled.
            property real zoomNotches: 0

            function zoomByWheel(wheel) {
                // Finger scrolling synthesizes an angleDelta too, so pixelDelta
                // is the one to test first, as in onWheel.
                var notches = wheel.pixelDelta.y !== 0
                    ? wheel.pixelDelta.y / 50
                    : wheel.angleDelta.y / 120;
                if (zoomNotches * notches < 0)
                    zoomNotches = 0;

                zoomNotches += notches;
                while (zoomNotches >= 1) {
                    backend.increaseTextSize();
                    zoomNotches -= 1;
                }
                while (zoomNotches <= -1) {
                    backend.decreaseTextSize();
                    zoomNotches += 1;
                }
            }

            function scrollByWheel(wheel) {
                // High-resolution wheels report fractional notches; feed
                // those through the same animated path, like Chromium does
                // for every wheel-source event.
                var notches = wheel.angleDelta.y / 120;
                if (notches === 0)
                    return;

                if (wheelScroll.running) {
                    wheelScroll.retarget(clampContentY(wheelScroll.targetY - notches * wheelStep));
                    return;
                }

                var target = clampContentY(contentY - notches * wheelStep);
                if (target !== contentY)
                    wheelScroll.begin(contentY, target, wheelDuration(target - contentY), 0);
            }

            // Chromium's inverse-delta duration: 200ms for a single notch,
            // ramping down to 100ms once 480px are outstanding.
            function wheelDuration(delta) {
                var pixels = Math.abs(delta) / win.textScale;
                return Math.max(6, Math.min(12, 14 - pixels / 60)) / 60;
            }

            function clampContentY(y) {
                return Math.max(0, Math.min(Math.max(0, contentHeight - height), y));
            }

            // Whole device pixels keep natively hinted glyphs from
            // re-rasterizing mid-animation, which reads as shimmer.
            function snapToPixel(y) {
                return Math.round(y * Screen.devicePixelRatio) / Screen.devicePixelRatio;
            }

            // Jump to a position, abandoning any wheel animation still running.
            function scrollTo(y) {
                wheelScroll.stop();
                contentY = snapToPixel(y);
            }

            // Keep the editing caret within the viewport so writing past the
            // bottom edge scrolls the page along with the text.
            function ensureCursorVisible() {
                var margin = win.editorFontPixelSize * 2;
                var cursorTop = editor.y + editor.cursorRectangle.y;
                var cursorBottom = cursorTop + editor.cursorRectangle.height;
                var maxContentY = Math.max(0, contentHeight - height);

                if (cursorBottom + margin > contentY + height)
                    scrollTo(Math.min(maxContentY, cursorBottom + margin - height));
                else if (cursorTop - margin < contentY)
                    scrollTo(Math.max(0, cursorTop - margin));
            }

            TextEdit {
                id: editor
                objectName: "sourceEditor"
                x: Math.round((editorFlick.width - width) / 2)
                // The resting position counts from the window's top edge, so
                // take back the top inset the Flickable already adds.
                y: Math.max(0, Math.max(42, Math.round(win.height * 0.05)) - win.footerHeight)
                width: win.editorWidth
                height: Math.max(editorFlick.height - y - 96, implicitHeight + 20)
                text: ""
                textFormat: TextEdit.PlainText
                wrapMode: TextEdit.Wrap
                selectByMouse: true
                persistentSelection: true
                activeFocusOnPress: true
                color: win.textColor
                selectedTextColor: win.selectionTextColor
                selectionColor: win.selectionFill
                font.family: backend.editorFont
                font.pixelSize: win.editorFontPixelSize
                font.weight: Font.Normal
                // Native rendering hints glyphs to the pixel grid, which is
                // crispest at whole scale factors but misplaces and unevenly
                // rasterizes glyphs at fractional ones (and goes stale when
                // the compositor delivers the fractional scale after the
                // first frame). Fall back to Qt's scalable renderer there.
                renderType: Screen.devicePixelRatio % 1 === 0 ? TextEdit.NativeRendering : TextEdit.QtRendering
                cursorDelegate: Rectangle {
                    width: 1
                    color: win.textColor
                }
                onCursorRectangleChanged: editorFlick.ensureCursorVisible()
                onCursorPositionChanged: {
                    backend.setCaretPosition(cursorPosition);
                    if (linkCompleter.visible)
                        win.updateLinkCompletion();
                }
                onFontChanged: backend.documentFontChanged()

                // The document's own characters, where `text` turns non-breaking
                // spaces into spaces; read this for text that is written back.
                function rawText() {
                    return backend.documentText();
                }

                // One edit command, so a single undo takes the change back.
                function replaceText(start, end, replacement) {
                    backend.replaceRange(start, end, replacement);
                }

                function replaceSelectionWith(replacement) {
                    EditorMutations.replaceRange(editor, selectionStart, selectionEnd, replacement);
                }

                function wrapSelection(marker) {
                    forceActiveFocus();
                    EditorMutations.toggleWrap(editor, marker,
                                               backend.emphasisSpanAt(cursorPosition, marker));
                }

                function insertLink() {
                    forceActiveFocus();
                    var start = selectionStart;
                    var end = selectionEnd;
                    var selected = rawText().slice(start, end);
                    var url = backend.clipboardUrl();
                    var label = selected.length > 0 ? selected : qsTr("link text");
                    var markdown = markdownLink(label, url.length > 0 ? url : "https://");
                    var labelLength = escapeMarkdownLinkText(label).length;
                    if (selected.length === 0) {
                        EditorMutations.replaceRange(editor, start, end, markdown,
                                                     1, 1 + labelLength);
                    } else if (url.length === 0) {
                        EditorMutations.replaceRange(editor, start, end, markdown,
                                                     labelLength + 3,
                                                     markdown.length - 1);
                    } else {
                        EditorMutations.replaceRange(editor, start, end, markdown);
                    }
                }

                function smartReturn(softBreak) {
                    if (softBreak) {
                        replaceSelectionWith("\n");
                        return;
                    }
                    var start = selectionStart;
                    var end = selectionEnd;
                    var docText = text;
                    var lineStart = start > 0 ? docText.lastIndexOf("\n", start - 1) + 1 : 0;
                    if (backend.insideFence(start)) {
                        replaceSelectionWith("\n");
                        return;
                    }
                    // Raw, as its indentation is copied onto the next line.
                    var line = rawText().slice(lineStart, start);
                    var match = line.match(/^(\s*)([-+*]|\d+[.)]|>+)\s+(.*)$/);
                    if (match) {
                        if (match[3].length === 0) {
                            EditorMutations.replaceRange(editor, lineStart, end, "\n");
                        } else {
                            var marker = match[2];
                            if (/^\d/.test(marker))
                                marker = (parseInt(marker) + 1) + marker.slice(-1);
                            replaceSelectionWith("\n" + match[1] + marker + " ");
                        }
                        return;
                    }
                    // A new paragraph stands apart from the one above it by a
                    // blank line, which is the second break here. A line that
                    // is already blank has nothing to stand apart from, so
                    // that break would only be a gap nobody asked for.
                    // The break lands on what the selection leaves behind, which
                    // is not the caret's line when it was dragged right to left.
                    var head = docText.slice(lineStart, start);
                    var lineEnd = docText.indexOf("\n", end);
                    var rest = lineEnd < 0 ? docText.slice(end)
                                           : docText.slice(end, lineEnd);
                    if (/^\s*$/.test(head) && /^\s*$/.test(rest)) {
                        replaceSelectionWith("\n");
                        return;
                    }
                    replaceSelectionWith("\n\n");
                }

                // Tab nests the list items the caret or selection touches four
                // spaces deeper, and Shift+Tab lifts them back out by the same
                // step. Lines that are neither items, their indented
                // continuations, nor blank, and code fences, leave Tab alone.
                function indentListItems(outdent) {
                    // "* * *" and "- - -" are rules, not items.
                    var listItem = function(line) {
                        return /^[ \t]*(?:[-+*]|\d+[.)])[ \t]/.test(line)
                            && !/^ {0,3}([-*])([ \t]*\1){2,}[ \t]*$/.test(line);
                    };
                    // A tab runs to the next four-column stop.
                    var columns = function(line) {
                        return line.match(/^[ \t]*/)[0].split("").reduce(function(column, c) {
                            return c === "\t" ? column + 4 - column % 4 : column + 1;
                        }, 0);
                    };

                    // A selection that ends at the start of a line leaves it be.
                    // lastIndexOf would read -1 as 0, a newline right there.
                    var docText = text;
                    var start = selectionStart > 0 ? docText.lastIndexOf("\n", selectionStart - 1) + 1 : 0;
                    var end = docText.indexOf("\n", Math.max(start, selectionEnd - 1));
                    if (end < 0)
                        end = docText.length;
                    // A line separator breaks a line on screen as a newline does,
                    // and each line keeps the one it had.
                    var parts = rawText().slice(start, end).split(/(\n|\u2028)/);
                    var lines = parts.filter(function(part, i) { return i % 2 === 0; });
                    // The selection starts at an item and holds only lines that
                    // belong to one: other items, blanks, and indented lines.
                    // A fence indented under an item moves along with it whole;
                    // a selection that starts or ends inside code would split it.
                    var filled = lines.filter(function(line) { return /\S/.test(line); });
                    if (!listItem(filled[0] || "")
                        || filled.some(function(line) { return /^\S/.test(line) && !listItem(line); })
                        || backend.insideFence(start)
                        || backend.insideFence(end))
                        return false;

                    // Every line moves by the same step, so the nesting within
                    // the selection is kept. Four spaces nest under any marker
                    // up to "99.", and Shift+Tab lifts no further than the
                    // shallowest line can go.
                    var step = outdent ? -Math.min.apply(null, [4].concat(filled.map(columns))) : 4;
                    if (step === 0)
                        return true;
                    var moved = lines.map(function(line) {
                        var lead = line.match(/^[ \t]*/)[0];
                        return /\S/.test(line)
                            ? " ".repeat(columns(line) + step) + line.slice(lead.length)
                            : line;
                    });
                    var nested = moved.map(function(line, i) {
                        return i > 0 ? parts[2 * i - 1] + line : line;
                    }).join("");
                    var from = Math.max(start, selectionStart + moved[0].length - lines[0].length);
                    // Neither end of the selection leaves its line, even when
                    // the indent it sat in is gone.
                    var lastStart = start + nested.length - moved[moved.length - 1].length;
                    var to = Math.max(from, lastStart, selectionEnd + nested.length - (end - start));
                    var forward = cursorPosition === selectionEnd;
                    replaceText(start, end, nested);
                    select(forward ? from : to, forward ? to : from);
                    return true;
                }

                function escapeMarkdownLinkText(linkText) {
                    return linkText.replace(/\\/g, "\\\\")
                                   .replace(/\[/g, "\\[")
                                   .replace(/\]/g, "\\]");
                }

                function escapeMarkdownLinkDestination(linkUrl) {
                    return linkUrl.replace(/\\/g, "\\\\")
                                  .replace(/\(/g, "\\(")
                                  .replace(/\)/g, "\\)");
                }

                function markdownLink(label, url) {
                    return "[" + escapeMarkdownLinkText(label) + "]("
                        + escapeMarkdownLinkDestination(url) + ")";
                }

                function pasteClipboardUrlAsMarkdownLink() {
                    var start = selectionStart;
                    var end = selectionEnd;
                    if (start === end)
                        return false;

                    var url = backend.clipboardUrl();
                    if (url === "")
                        return false;

                    var selected = rawText().slice(start, end);
                    var leading = selected.match(/^\s*/)[0];
                    var trailing = selected.match(/\s*$/)[0];
                    var linkText = selected.slice(leading.length,
                                                  selected.length - trailing.length);
                    if (linkText === "")
                        return false;

                    replaceSelectionWith(leading + markdownLink(linkText, url) + trailing);
                    return true;
                }

                function pasteClipboardAsPlainText() {
                    var pastedText = backend.clipboardText();
                    if (pastedText.length > 0)
                        replaceSelectionWith(pastedText);
                }

                function moveCursorVisibly(direction) {
                    if (selectionStart !== selectionEnd) {
                        cursorPosition = direction > 0 ? selectionEnd : selectionStart;
                        return;
                    }

                    var pos = backend.cursorPositionStep(cursorPosition, direction);
                    cursorPosition = Math.max(0, Math.min(length, pos));
                }

                function movePage(direction, extendSelection) {
                    var pageStep = Math.max(win.editorFontPixelSize,
                                            editorFlick.height - win.editorFontPixelSize * 2);
                    var rect = cursorRectangle;
                    var targetY = rect.y + rect.height / 2 + direction * pageStep;
                    var target = positionAt(rect.x, Math.max(0, targetY));
                    if (extendSelection)
                        moveCursorSelection(target, TextEdit.SelectCharacters);
                    else
                        cursorPosition = target;
                }

                function deleteParagraphBreakBehindCursor() {
                    if (selectionStart !== selectionEnd || cursorPosition < 2)
                        return false;

                    // getText reads just the two characters, where text would
                    // copy the whole document on every Backspace.
                    if (getText(cursorPosition - 2, cursorPosition) !== "\n\n")
                        return false;

                    var start = cursorPosition - 2;
                    var docText = text;
                    var lineEnd = docText.indexOf("\n", cursorPosition);
                    var line = lineEnd < 0 ? docText.slice(cursorPosition)
                                           : docText.slice(cursorPosition, lineEnd);
                    // Something on the caret's line and the pair above it is a
                    // paragraph break and nothing else, either the one Return
                    // wrote to end a paragraph or the one the writer is now
                    // closing to join what it separates. Both breaks go.
                    if (/^\s*$/.test(line)) {
                        // On a blank line Return writes a single break, so up
                        // here the pair may be that break and one that was
                        // already in the document. Above a blank line Return
                        // writes a single break too, and so wrote neither of
                        // these.
                        var aboveStart = start > 0 ? docText.lastIndexOf("\n", start - 1) + 1 : 0;
                        var above = docText.slice(aboveStart, start);
                        if (/^\s*$/.test(above))
                            return false;
                        // Past that the two Returns leave the same text and the
                        // same caret, and no reading of either says which was
                        // pressed. What decides instead is that the gap is left
                        // standing: both breaks go only while a blank line of
                        // it survives them. The end of the document below the
                        // caret leaves it none...
                        if (lineEnd < 0)
                            return false;
                        // ...and so does the next paragraph, which the pair
                        // would otherwise be pulled up against.
                        var belowEnd = docText.indexOf("\n", lineEnd + 1);
                        var below = belowEnd < 0 ? docText.slice(lineEnd + 1)
                                                 : docText.slice(lineEnd + 1, belowEnd);
                        if (!/^\s*$/.test(below))
                            return false;
                    }

                    remove(start, cursorPosition);
                    cursorPosition = start;
                    return true;
                }

                Keys.priority: Keys.BeforeItem
                Keys.onPressed: function(event) {
                    if (linkCompleter.visible) {
                        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                            linkCompleter.move(event.key === Qt.Key_Down ? 1 : -1);
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                                || event.key === Qt.Key_Tab) {
                            win.acceptLinkCompletion(linkCompleter.current());
                            event.accepted = true;
                            return;
                        }
                        if (event.key === Qt.Key_Escape) {
                            linkCompleter.close();
                            event.accepted = true;
                            return;
                        }
                    }
                    var pasteKey = (event.key === Qt.Key_V)
                        && (event.modifiers & Qt.ControlModifier)
                        && !(event.modifiers & (Qt.AltModifier | Qt.MetaModifier | Qt.ShiftModifier));
                    var shiftInsert = (event.key === Qt.Key_Insert)
                        && (event.modifiers & Qt.ShiftModifier)
                        && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier));
                    if (pasteKey || shiftInsert) {
                        if (!pasteClipboardUrlAsMarkdownLink())
                            pasteClipboardAsPlainText();
                        event.accepted = true;
                        return;
                    }

                    var pageKey = event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp;
                    var documentEdgeKey = (event.key === Qt.Key_Home || event.key === Qt.Key_End)
                        && (event.modifiers & Qt.ControlModifier);
                    if (pageKey || documentEdgeKey)
                        scrollLinger.restart();

                    var returnKey = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
                    var commandModifier = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier);
                    if (returnKey && !commandModifier) {
                        smartReturn(event.modifiers & Qt.ShiftModifier);
                        event.accepted = true;
                    } else if (!commandModifier && event.key === Qt.Key_Backspace
                               && deleteParagraphBreakBehindCursor()) {
                        event.accepted = true;
                    } else if (event.matches(StandardKey.MoveToNextChar)) {
                        moveCursorVisibly(1);
                        event.accepted = true;
                    } else if (event.matches(StandardKey.MoveToPreviousChar)) {
                        moveCursorVisibly(-1);
                        event.accepted = true;
                    } else if (!commandModifier
                               && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
                        var backwards = event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier);
                        event.accepted = win.editTable(backwards ? "previous" : "next") || indentListItems(backwards);
                    } else if (!commandModifier
                               && (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp)) {
                        movePage(event.key === Qt.Key_PageDown ? 1 : -1,
                                 event.modifiers & Qt.ShiftModifier);
                        event.accepted = true;
                    }
                }

                onTextChanged: {
                    hoveredLinkUrl = "";
                    if (win.vaultApi) {
                        infoRefresh.restart();
                        win.updateLinkCompletion();
                    }
                    if (win.readMode && !win.applyingReaderEdits && !readerSync.running)
                        readerRefresh.restart();
                    if (win.searchUpdating)
                        return;
                    var contentChanged = backend.editorTextChanged();
                    if (win.searchOpen && contentChanged && !win.searchReplacing)
                        win.updateSearch(false);
                }

                Text {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    text: "# " + qsTr("Start writing")
                    visible: editor.length === 0 && !editor.activeFocus
                    color: win.mutedColor
                    font.family: editor.font.family
                    font.pixelSize: editor.font.pixelSize
                    font.weight: editor.font.weight
                }

                property string hoveredLinkUrl: ""
                property real linkHoverX: 0
                property real linkHoverY: 0

                // positionAt() snaps to the nearest caret, even past the end of a
                // line, so only count a character the pointer is inside: the one
                // on either side of that caret, whichever way the text runs.
                function linkUrlUnder(x, y) {
                    var caret = positionAt(x, y);
                    for (var position = Math.max(0, caret - 1);
                         position <= caret && position < length; ++position) {
                        var box = positionToRectangle(position);
                        var next = positionToRectangle(position + 1);
                        // A hidden marker has no width; only a line's last
                        // character needs an estimate.
                        var edge = next.y === box.y
                            ? next.x : box.x + writerFontMetrics.averageCharacterWidth;
                        if (y >= box.y && y < box.y + box.height
                                && x >= Math.min(box.x, edge) && x < Math.max(box.x, edge))
                            return backend.linkUrlAt(position);
                    }
                    return "";
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    hoverEnabled: true
                    cursorShape: Qt.IBeamCursor
                    onPositionChanged: (mouse) => {
                        editor.linkHoverX = mouse.x;
                        editor.linkHoverY = mouse.y;
                        editor.hoveredLinkUrl = editor.linkUrlUnder(mouse.x, mouse.y);
                    }
                    onExited: editor.hoveredLinkUrl = ""
                }

                ToolTip {
                    visible: editor.hoveredLinkUrl.length > 0
                    x: editor.linkHoverX + 12
                    y: editor.linkHoverY + 20
                    contentItem: Label {
                        objectName: "linkTooltipText"
                        // A destination is document text; AutoText would render
                        // one that looks like HTML instead of showing it.
                        textFormat: Text.PlainText
                        text: editor.hoveredLinkUrl.indexOf("wikilink:") === 0
                            ? editor.hoveredLinkUrl.slice(9) + "  ·  " + qsTr("Ctrl+click to open")
                            : editor.hoveredLinkUrl
                        font.family: backend.editorFont
                        font.pixelSize: win.scaledSize(12)
                        elide: Text.ElideMiddle
                    }
                    width: Math.min(implicitWidth, win.width - 32)
                }

                // Ctrl+click follows the link under the pointer.
                TapHandler {
                    acceptedModifiers: Qt.ControlModifier
                    acceptedButtons: Qt.LeftButton
                    onTapped: function(eventPoint) {
                        var url = editor.linkUrlUnder(eventPoint.position.x, eventPoint.position.y);
                        if (url.length > 0)
                            win.followLink(url, false);
                    }
                }

                LinkCompleter {
                    id: linkCompleter
                    ui: win
                    vaultApi: win.vaultApi
                    onPicked: function(row) { win.acceptLinkCompletion(row); }
                }

                Component.onCompleted: {
                    backend.attachDocument(textDocument);
                    win.restoreWorkspace();
                    forceActiveFocus();
                }
            }
        }

        Timer {
            id: readerRefresh
            interval: 150
            onTriggered: if (win.readMode && !readerSync.running) win.renderReader()
        }

        Flickable {
            id: readerFlick
            objectName: "readerScroll"
            visible: win.readMode
            anchors.fill: parent
            anchors.leftMargin: 24 + win.leftPanelWidth
            anchors.rightMargin: 24 + win.rightPanelWidth
            anchors.topMargin: win.footerHeight + win.tabBarHeight
            anchors.bottomMargin: win.footerHeight
            clip: true
            contentWidth: width
            contentHeight: Math.max(height, reader.y + reader.implicitHeight + 220)
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            function ensureCursorVisible() {
                if (!reader.activeFocus)
                    return;
                var margin = 24;
                var top = reader.y + reader.cursorRectangle.y;
                var bottom = top + reader.cursorRectangle.height;
                if (bottom + margin > contentY + height)
                    contentY = Math.min(contentHeight - height, bottom + margin - height);
                else if (top - margin < contentY)
                    contentY = Math.max(0, top - margin);
            }

            readonly property int readerTopY: Math.max(0, Math.max(42, Math.round(win.height * 0.05)) - win.footerHeight)

            TextEdit {
                id: reader
                objectName: "readerView"
                x: Math.round((readerFlick.width - width) / 2)
                y: readerFlick.readerTopY
                width: win.editorWidth
                height: Math.max(readerFlick.height - y - 96, implicitHeight + 20)
                onWidthChanged: if (win.readMode && win.docVideoEmbeds.length > 0) Qt.callLater(win.updateVideoEmbedLayout)
                textFormat: TextEdit.RichText
                wrapMode: TextEdit.Wrap
                // Until the first edit is allowed, keys that would change the
                // text ask first; selecting and copying work all along.
                readOnly: !win.readEditsAllowed
                selectByMouse: true
                selectByKeyboard: true
                persistentSelection: true
                activeFocusOnPress: true
                color: win.textColor
                selectedTextColor: win.selectionTextColor
                selectionColor: win.selectionFill
                font.family: backend.editorFont
                font.pixelSize: win.editorFontPixelSize
                renderType: Screen.devicePixelRatio % 1 === 0 ? TextEdit.NativeRendering : TextEdit.QtRendering
                cursorVisible: activeFocus
                cursorDelegate: Rectangle {
                    width: 1
                    color: win.textColor
                    visible: !reader.readOnly
                }
                onCursorRectangleChanged: readerFlick.ensureCursorVisible()
                onTextChanged: {
                    if (!win.readerLoading && win.readEditsAllowed)
                        readerSync.restart();
                }
                // Links open while reading; once editing, a click places the caret.
                onLinkActivated: function(link) {
                    if (reader.readOnly)
                        win.followLink(link, false);
                }

                Keys.onPressed: function(event) {
                    // Once editable, rich text takes Ctrl+E as end of line
                    // before the window's shortcut sees it.
                    if (event.key === Qt.Key_E && event.modifiers === Qt.ControlModifier) {
                        win.setReadMode(false);
                        event.accepted = true;
                        return;
                    }
                    if (!reader.readOnly)
                        return;
                    var command = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier);
                    var editingKey = event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete
                        || event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                        || event.key === Qt.Key_Tab
                        || ((event.modifiers & Qt.ControlModifier)
                            && (event.key === Qt.Key_V || event.key === Qt.Key_X))
                        || (!command && event.text.length > 0 && event.text.charCodeAt(0) >= 32);
                    if (!editingKey)
                        return;
                    event.accepted = true;
                    if (backend.documentText().length === 0)
                        win.allowReadEdits();
                    else
                        readEditDialog.open();
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    cursorShape: reader.hoveredLink.length > 0 && reader.readOnly
                        ? Qt.PointingHandCursor : (reader.readOnly ? Qt.ArrowCursor : Qt.IBeamCursor)
                }
            }

            VideoEmbeds {
                id: videoEmbeds
                x: reader.x
                y: reader.y
                z: 2
                width: reader.width
                height: reader.height
                embeds: win.docVideoEmbeds
                active: win.readMode && !pdfViewer.visible
                webEngineReady: typeof webEngineAvailable !== "undefined" && webEngineAvailable
                panelColor: win.panelColor
                textColor: win.textColor
                mutedColor: win.mutedColor
                accentColor: backend.themeAccent
                borderColor: Qt.rgba(win.textColor.r, win.textColor.g, win.textColor.b, 0.14)
                textScale: win.textScale
                onLayoutRequested: Qt.callLater(win.updateVideoEmbedLayout)
                onOpenExternal: function(url) { Qt.openUrlExternally(url); }
                onFullscreenChanged: function(fs) {
                    if (fs)
                        win.showFullScreen();
                    else if (win.visibility === Window.FullScreen)
                        win.showNormal();
                }
            }
        }

        Row {
            id: footerStatus
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: 12 + win.leftPanelWidth
            anchors.bottomMargin: 10
            spacing: win.scaledSize(12)

            FooterIconButton {
                objectName: "leftPanelToggle"
                visible: win.vaultApi !== null
                iconName: "panel-left"
                size: win.scaledSize(16)
                iconColor: win.leftPanelWidth > 0 ? win.textColor : win.mutedColor
                opacity: win.leftPanelWidth > 0 ? 0.9 : 0.55
                tooltip: qsTr("Files and Search")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: win.toggleLeftPanel()
            }

            // Brighter while there are unsaved changes, as in Plain.
            FooterIconButton {
                objectName: "saveButton"
                iconName: "save"
                size: win.scaledSize(16)
                iconColor: backend.modified ? win.textColor : win.mutedColor
                opacity: backend.modified ? 0.9 : 0.55
                tooltip: qsTr("Save")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: {
                    win.flushReaderEdits();
                    backend.save();
                }
            }

            FooterIconButton {
                objectName: "openButton"
                iconName: "open"
                size: win.scaledSize(16)
                iconColor: win.mutedColor
                opacity: 0.55
                tooltip: qsTr("Open")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: backend.openDialog()
            }

            FooterIconButton {
                id: fontButton
                objectName: "fontButton"
                iconName: "font"
                size: win.scaledSize(16)
                iconColor: win.mutedColor
                opacity: 0.55
                // Its tooltip would sit on the list it just opened.
                tooltip: fontPicker.opened ? "" : qsTr("Font")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: fontPicker.opened ? fontPicker.close() : fontPicker.open()
            }

            FooterIconButton {
                id: tableButton
                objectName: "tableToolsButton"
                iconName: "table"
                size: win.scaledSize(16)
                iconColor: win.mutedColor
                opacity: 0.75
                tooltip: qsTr("Table Tools")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: tooltip
                onClicked: tableMenu.popup(tableButton, 0, -tableMenu.implicitHeight - 6)
                Keys.onReturnPressed: clicked()
                Keys.onSpacePressed: clicked()

                Menu {
                    id: tableMenu
                    objectName: "tableToolsMenu"
                    MenuItem { text: qsTr("Insert Table"); onTriggered: win.editTable("insert") }
                    MenuItem { text: qsTr("Format Table"); onTriggered: win.editTable("format") }
                    MenuItem { text: qsTr("Add Table Row"); onTriggered: win.editTable("row") }
                    MenuItem { text: qsTr("Add Table Column"); onTriggered: win.editTable("column") }
                }
            }

            FooterIconButton {
                objectName: "modeToggle"
                iconName: win.readMode ? "edit" : "read"
                size: win.scaledSize(16)
                iconColor: win.readMode ? win.textColor : win.mutedColor
                opacity: win.readMode ? 0.9 : 0.55
                tooltip: win.readMode ? qsTr("Edit Mode") : qsTr("Read Mode")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: win.setReadMode(!win.readMode)
            }

            FooterIconButton {
                objectName: "openInHypeButton"
                visible: !pdfViewer.visible
                iconName: "hype"
                size: win.scaledSize(16)
                iconColor: win.mutedColor
                opacity: backend.fileUrl.toString().length > 0 ? 0.75 : 0.35
                tooltip: qsTr("Open in Hype")
                tooltipColor: win.panelColor
                tooltipTextColor: win.textColor
                onClicked: {
                    win.flushReaderEdits();
                    backend.openInHype();
                }
            }

            Label {
                text: backend.status
                color: win.mutedColor
                opacity: 0.55
                font.family: "IBM Plex Mono"
                font.pixelSize: win.scaledSize(11)
                visible: text !== ""
                elide: Text.ElideRight
                width: Math.min(360, win.width / 3)
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        FontPicker {
            id: fontPicker
            objectName: "fontPicker"
            // Parented to its button, so a press on the button is not a press
            // outside that closes it only for the click to open it again.
            parent: fontButton
            // A popup is not mirrored with its parent, so it opens towards the
            // window's middle from the footer's end it sits at.
            x: Qt.application.layoutDirection === Qt.RightToLeft ? fontButton.width - width + 8 : -8
            y: -height - 10
            width: win.scaledSize(320)
            maximumHeight: Math.min(win.scaledSize(440), win.height - 80)
            fonts: backend.availableFonts
            currentFont: backend.editorFont
            defaultFont: "IBM Plex Mono"
            textScale: win.textScale
            panelColor: win.panelColor
            textColor: win.textColor
            mutedColor: win.mutedColor
            highlightColor: backend.themeAccent
            onFontChosen: function(family) { backend.editorFont = family; }
            onClosed: (win.readMode ? reader : editor).forceActiveFocus()
        }

        Row {
            anchors.right: wordCountLabel.left
            anchors.rightMargin: win.scaledSize(12)
            anchors.verticalCenter: wordCountLabel.verticalCenter
            spacing: win.scaledSize(12)
            visible: win.vaultApi !== null

            Label {
                objectName: "backlinkCount"
                visible: win.hasVault && win.vaultApi.contains(win.currentPath)
                text: qsTr("%n backlinks", "", win.backlinkCount)
                color: win.mutedColor
                opacity: 0.75
                font.family: "IBM Plex Mono"
                font.pixelSize: win.scaledSize(11)
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!win.rightOpen)
                            win.toggleRightPanel();
                        if (infoSidebar.item)
                            infoSidebar.item.mode = "links";
                    }
                }
            }
            Label {
                objectName: "characterCount"
                text: qsTr("%n characters", "", editor.length)
                color: win.mutedColor
                opacity: 0.75
                font.family: "IBM Plex Mono"
                font.pixelSize: win.scaledSize(11)
            }
        }

        FooterIconButton {
            objectName: "rightPanelToggle"
            visible: win.vaultApi !== null
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 12 + win.rightPanelWidth
            anchors.bottomMargin: 10
            iconName: "panel-right"
            size: win.scaledSize(16)
            iconColor: win.rightPanelWidth > 0 ? win.textColor : win.mutedColor
            opacity: win.rightPanelWidth > 0 ? 0.9 : 0.55
            tooltip: qsTr("Outline, Links and Properties")
            tooltipColor: win.panelColor
            tooltipTextColor: win.textColor
            onClicked: win.toggleRightPanel()
        }

        Label {
            id: wordCountLabel
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 12 + (win.vaultApi !== null ? win.scaledSize(16) + 16 : 0) + win.rightPanelWidth
            anchors.bottomMargin: 10
            text: qsTr("%n Words", "", backend.wordCount)
            color: win.mutedColor
            opacity: 0.75
            font.family: "IBM Plex Mono"
            font.pixelSize: win.scaledSize(11)
        }


        Pane {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 12 + win.tabBarHeight
            anchors.leftMargin: 12 + win.leftPanelWidth
            anchors.rightMargin: 12 + win.rightPanelWidth
            height: win.scaledSize(win.replaceOpen ? 104 : 56)
            visible: win.searchOpen
            z: 10
            leftPadding: 16
            rightPadding: 8
            topPadding: 0
            bottomPadding: 0
            Material.elevation: 8
            // Reaches here from either field or the buttons beside them.
            Keys.onEscapePressed: function(event) {
                win.closeSearch();
                event.accepted = true;
            }

            background: Rectangle {
                radius: 9
                color: win.panelColor
            }

            RowLayout {
                anchors.fill: parent
                spacing: 8

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    TextInput {
                        id: searchField
                        objectName: "searchField"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: win.replaceOpen ? parent.height / 2 : parent.height
                        verticalAlignment: TextInput.AlignVCenter
                        selectByMouse: true
                        activeFocusOnTab: true
                        color: win.textColor
                        selectionColor: win.selectionFill
                        selectedTextColor: win.selectionTextColor
                        font.pixelSize: win.scaledSize(17)
                        clip: true
                        onTextChanged: searchDelay.restart()
                        Keys.onReturnPressed: function(event) {
                            win.moveSearch((event.modifiers & Qt.ShiftModifier) ? -1 : 1);
                            event.accepted = true;
                        }
                    }

                    TextInput {
                        id: replaceField
                        objectName: "replaceField"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: parent.height / 2
                        visible: win.replaceOpen
                        verticalAlignment: TextInput.AlignVCenter
                        selectByMouse: true
                        activeFocusOnTab: true
                        clip: true
                        color: win.textColor
                        selectionColor: win.selectionFill
                        selectedTextColor: win.selectionTextColor
                        font.pixelSize: win.scaledSize(17)
                        Keys.onReturnPressed: replaceCurrentButton.clicked()
                    }

                    Label {
                        anchors.verticalCenter: replaceField.verticalCenter
                        text: qsTr("Replace with")
                        visible: win.replaceOpen && replaceField.text.length === 0
                        color: win.mutedColor
                        font.pixelSize: win.scaledSize(17)
                    }

                    Label {
                        anchors.verticalCenter: searchField.verticalCenter
                        text: qsTr("Find")
                        visible: searchField.text.length === 0
                        color: win.mutedColor
                        font.pixelSize: win.scaledSize(17)
                    }
                }

                Label {
                    Layout.preferredWidth: win.scaledSize(58)
                    Layout.fillHeight: true
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: win.searchMatches.length === 0
                        ? "0/0"
                        : (win.searchMatchIndex + 1) + "/" + win.searchMatches.length
                    color: win.darkMode ? win.textColor : "#62635f"
                    font.pixelSize: win.scaledSize(16)
                }

                Button {
                    id: replaceCurrentButton
                    objectName: "replaceButton"
                    visible: win.replaceOpen
                    text: qsTr("Replace")
                    onClicked: {
                        win.flushSearch();
                        if (win.searchMatchIndex < 0) return;
                        var start = win.searchMatches[win.searchMatchIndex];
                        var inserted;
                        win.searchReplacing = true;
                        try {
                            inserted = EditorMutations.replaceRange(editor, start,
                                                                    start + searchField.text.length,
                                                                    replaceField.text);
                        } finally {
                            win.searchReplacing = false;
                        }
                        // Carry on past what was just written, so a replacement
                        // the query also matches is not found again.
                        win.searchMatches = backend.searchMatches(searchField.text);
                        win.searchMatchIndex = win.matchAtOrAfter(start + inserted.length);
                        win.showSearchMatch(true);
                    }
                }

                Button {
                    objectName: "replaceAllButton"
                    visible: win.replaceOpen
                    text: qsTr("All")
                    onClicked: {
                        win.flushSearch();
                        var query = searchField.text;
                        if (query.length === 0 || win.searchMatches.length === 0) return;
                        backend.replaceAll(query, replaceField.text);
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 34
                    color: win.darkMode ? "#6f6f62" : "#d5d56e"
                }

                SearchIconButton {
                    iconName: "up"
                    iconColor: win.darkMode ? win.textColor : "#62635f"
                    onClicked: win.moveSearch(-1)
                }

                SearchIconButton {
                    iconName: "down"
                    iconColor: win.darkMode ? win.textColor : "#62635f"
                    onClicked: win.moveSearch(1)
                }

                SearchIconButton {
                    iconName: "close"
                    iconColor: win.darkMode ? win.textColor : "#62635f"
                    onClicked: win.closeSearch()
                }
            }
        }

        Loader {
            id: tabStrip
            active: win.vaultApi !== null
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: win.leftPanelWidth
            anchors.rightMargin: win.rightPanelWidth
            height: win.tabBarHeight
            sourceComponent: TabStrip {
                ui: win
                tabs: win.tabs
                current: win.currentTab
                modified: backend.modified
                onActivated: function(index) { win.activateTab(index); }
                onCloseRequested: function(index) { win.closeTab(index); }
                onOpenInHypeRequested: function(path) {
                    if (path === win.currentPath)
                        win.flushReaderEdits();
                    backend.openInHype(path);
                }
                onCopyUrlRequested: function(path) { backend.copyNoteUrl(path); }
            }
        }

        Loader {
            id: vaultSidebar
            active: win.vaultApi !== null && win.leftPanelWidth > 0
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            width: win.leftPanelWidth
            sourceComponent: VaultSidebar {
                ui: win
                vaultApi: win.vaultApi
                currentPath: win.currentPath
                expanded: win.expandedFolders
                onOpenRequested: function(absolute, newTab) { win.openPath(absolute, newTab); }
                onJumpRequested: function(absolute, position, length) {
                    win.openPath(absolute, false, { position: position, length: length });
                }
                onNewNoteRequested: function(folder) { win.askNewNote(folder, folder.length > 0); }
                onNewFolderRequested: function(folder) { win.askNewFolder(folder); }
                onTrashRequested: function(path, isFolder) { win.askTrash(path, isFolder); }
                onOpenVaultRequested: {
                    if (typeof filePicker !== "undefined" && filePicker)
                        filePicker.openFolder(win.currentPath.length > 0
                            ? win.currentPath.slice(0, win.currentPath.lastIndexOf("/")) : "");
                }
                onExpandedEdited: function(folders) { win.setExpandedFolders(folders); }
                onTemplateRequested: function(absolute) {
                    win.insertMarkdown(win.vaultApi.templateText(absolute, win.currentPath));
                }
                onOpenInHypeRequested: function(absolute) {
                    if (absolute === win.currentPath)
                        win.flushReaderEdits();
                    backend.openInHype(absolute);
                }
                onCopyUrlRequested: function(absolute) { backend.copyNoteUrl(absolute); }
                Component.onCompleted: reveal(win.currentPath)
            }
        }

        Loader {
            id: infoSidebar
            active: win.vaultApi !== null && win.rightPanelWidth > 0
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            width: win.rightPanelWidth
            sourceComponent: InfoSidebar {
                ui: win
                vaultApi: win.vaultApi
                hasVault: win.hasVault
                outline: win.docOutline
                backlinks: win.docBacklinks
                outgoing: win.docOutgoing
                properties: win.docProperties
                mode: win.vaultApi ? String(win.vaultApi.setting("rightMode", "outline")) : "outline"
                onModeChanged: if (win.vaultApi) win.vaultApi.setSetting("rightMode", mode)
                onHeadingRequested: function(index, heading) { win.jumpToHeading(index, heading); }
                onContentsRequested: {
                    var contents = win.vaultApi.tableOfContents(backend.documentText());
                    if (contents.length > 0)
                        win.insertMarkdown("\n\n" + contents + "\n\n");
                }
                onOpenRequested: function(absolute, newTab) { win.openPath(absolute, newTab); }
                onJumpRequested: function(absolute, position, length) {
                    win.openPath(absolute, false, { position: position, length: length });
                }
                onCreateRequested: function(target) {
                    win.createNoteAndOpen(win.vaultApi.newNotePath(target, win.currentPath), false);
                }
                onTaskRequested: function(task, toggle) {
                    if (toggle)
                        win.openPath(task.path, false, { task: task });
                    else
                        win.openPath(task.path, false, { position: task.position, length: task.line.length });
                }
                onDailyNoteRequested: function(path, create) {
                    if (create)
                        win.createNoteAndOpen(path, false);
                    else
                        win.openPath(path, false);
                }
            }
        }

        SidebarDivider {
            objectName: "leftSidebarDivider"
            ui: win
        }

        SidebarDivider {
            objectName: "rightSidebarDivider"
            ui: win
            rightSide: true
        }
    }

    Timer {
        id: infoRefresh
        interval: 300
        onTriggered: if (win.rightPanelWidth > 0) win.refreshInfo()
    }

    Connections {
        target: win.vaultApi
        function onIndexChanged() { infoRefresh.restart(); }
        function onRootChanged() {
            win.tabs = [{ path: win.currentPath }];
            win.currentTab = 0;
            win.restoreWorkspace();
            win.saveWorkspace();
        }
    }

    QuickSwitcher {
        id: quickSwitcher
        objectName: "quickSwitcher"
        ui: win
        vaultApi: win.vaultApi
        onChosen: function(absolute, newTab) { win.openPath(absolute, newTab); }
        onCreateRequested: function(name, newTab) {
            win.createNoteAndOpen(win.vaultApi.newNotePath(name, win.currentPath), newTab);
        }
        onClosed: (win.readMode ? reader : editor).forceActiveFocus()
    }

    NamePrompt {
        id: namePrompt
        objectName: "namePrompt"
        ui: win
        onAccepted: function(text, context) { win.promptAccepted(text, context); }
        onClosed: (win.readMode ? reader : editor).forceActiveFocus()
    }

    Component.onCompleted: {
        var geometry = backend.windowGeometry();
        if (geometry.x >= 0) x = geometry.x;
        if (geometry.y >= 0) y = geometry.y;
        width = geometry.width;
        height = geometry.height;
        if (geometry.maximized) showMaximized();
    }

    Component.onDestruction: {
        saveWorkspace();
        if (lastWindowVisibility !== Window.FullScreen)
            backend.saveWindowGeometry(x, y, width, height, lastWindowVisibility === Window.Maximized);
    }

}
