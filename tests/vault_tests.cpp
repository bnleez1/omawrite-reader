#include <QDir>
#include <QFile>
#include <QPainter>
#include <QPdfWriter>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickTextDocument>
#include <QQuickWindow>
#include <QScopeGuard>
#include <QSettings>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTextDocument>
#include <QtTest>

#include "backend.h"
#include "markdownhighlighter.h"
#include "vault.h"

// The vault features of this fork: a folder of notes, its index, [[links]]
// and the window's tabs, sidebars and switcher.
class VaultTest : public QObject {
    Q_OBJECT

    static void write(const QString &path, const QByteArray &contents) {
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(contents);
    }

    // A small vault like an Obsidian one.
    void makeVault(const QString &root) {
        QDir().mkpath(root + "/.obsidian");
        write(root + "/.obsidian/app.json", R"({"newFileLocation":"folder","newFileFolderPath":"Inbox"})");
        write(root + "/Notes/Alpha.md",
              "---\ntags: [writing, grammar]\nstatus: draft\naliases:\n  - First\n  - \"One\"\n---\n"
              "# Alpha\nLinks to [[Beta]] and [[Gamma|the third]] and [[Missing note]].\n"
              "## Section two\nSome text about clauses.\n```\n[[Not a link]]\n# not a heading\n```\n");
        write(root + "/Inbox/Beta.md", "# Beta\nBack to [[Alpha#Section two]] and `[[Code]]`.\n");
        write(root + "/Gamma.md", "# Gamma\nNothing but clauses. See [Alpha](Notes/Alpha.md).\n");
        write(root + "/Notes/Gamma.md", "A second Gamma, beside Alpha.\n");
        write(root + "/Notes/picture.png", "png");
        write(root + "/.trash/Old.md", "hidden\n");
        write(root + "/Notes/10 Ten.md", "ten\n");
        write(root + "/Notes/9 Nine.md", "nine\n");
    }

    static void type(QWindow *window, const QString &text) {
        for (const QChar c : text)
            QTest::keyClick(window, c.toLatin1());
    }

    static QStringList names(const QVariantList &rows) {
        QStringList result;
        for (const QVariant &row : rows)
            result << row.toMap().value("name").toString();
        return result;
    }

private slots:
    void initTestCase() {
        QStandardPaths::setTestModeEnabled(true);
        QVERIFY(m_settings.isValid());
        QQuickStyle::setStyle(QStringLiteral("Material"));
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, m_settings.path());
    }

    void findsFrontmatterAndProperties() {
        const QString note = "---\ntags: [a, \"b c\"]\ntitle: 'Hello: world'\nlist:\n  - one\n  - two\nempty:\n---\nBody\n";
        QCOMPARE(Vault::frontmatterLength(note), note.indexOf("Body"));
        QCOMPARE(Vault::frontmatterLength("# Title\n---\n"), 0);
        QCOMPARE(Vault::frontmatterLength("---\nnever closed\n"), 0);
        const QVariantList properties = Vault::properties(note);
        QCOMPARE(properties.size(), 4);
        QCOMPARE(properties.at(0).toMap().value("items").toStringList(), (QStringList{"a", "b c"}));
        QCOMPARE(properties.at(1).toMap().value("value").toString(), QString("Hello: world"));
        QCOMPARE(properties.at(2).toMap().value("items").toStringList(), (QStringList{"one", "two"}));
        QCOMPARE(properties.at(3).toMap().value("key").toString(), QString("empty"));
        QVERIFY(Vault::properties("No frontmatter").isEmpty());
    }

    void savesBookmarksAndRecentFilesForEachVault() {
        QTemporaryDir first;
        QTemporaryDir second;
        QVERIFY(first.isValid() && second.isValid());
        const QString alpha = first.filePath("Notes/Alpha.md");
        const QString beta = first.filePath("Notes/Beta.md");
        write(alpha, "# Alpha\n");
        write(beta, "# Beta\n");
        write(second.filePath("Notes/Alpha.md"), "A different note\n");

        Vault vault;
        vault.setRoot(first.path());
        vault.setBookmarked(alpha, true);
        vault.setBookmarked(alpha, true);
        vault.setBookmarked(second.filePath("Notes/Alpha.md"), true);
        QCOMPARE(names(vault.bookmarks()), QStringList{"Alpha"});
        vault.recordRecentFile(alpha);
        QTest::qWait(2);
        vault.recordRecentFile(beta);
        QCOMPARE(names(vault.recentFiles()), (QStringList{"Beta", "Alpha"}));

        Vault reopened;
        reopened.setRoot(first.path());
        QCOMPARE(names(reopened.bookmarks()), QStringList{"Alpha"});
        QCOMPARE(names(reopened.recentFiles()), (QStringList{"Beta", "Alpha"}));
        reopened.setRoot(second.path());
        QVERIFY(reopened.bookmarks().isEmpty());
        QVERIFY(reopened.recentFiles().isEmpty());
        reopened.setRoot(first.path());
        QVERIFY(QFile::remove(alpha));
        QCOMPARE(reopened.bookmarks().at(0).toMap().value("available").toBool(), false);
        QCOMPARE(names(reopened.recentFiles()), QStringList{"Beta"});
        reopened.setBookmarked(alpha, false);
        QVERIFY(reopened.bookmarks().isEmpty());
    }

    void buildsContentsAndRendersTemplatesAsText() {
        const QString source = "# First\n#### Long heading?\n## First\n```\n# Ignore\n```\n";
        QCOMPARE(Vault::tableOfContents(source),
                 QString("- [First](#first)\n    - [Long heading?](#long-heading)\n    - [First](#first-1)"));

        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString note = dir.filePath("Note.md");
        const QString templ = dir.filePath("Templates/Daily.md");
        write(templ, "# {{title}}\n{{ date }} {{time}}\n{{unknown}}");
        write(note, "Note text");
        Vault vault;
        vault.setRoot(dir.path());
        QTRY_VERIFY(!vault.indexing());
        QCOMPARE(names(vault.templates()), QStringList{"Daily"});
        const QString rendered = vault.templateText(templ, note);
        QVERIFY(rendered.startsWith("# Note\n" + QDate::currentDate().toString(Qt::ISODate) + " "));
        QVERIFY(rendered.endsWith("\n{{unknown}}"));
        QVERIFY(vault.templateText(note, note).isEmpty());

        const QString perm = dir.filePath("Templates/Permanent.md");
        write(perm, "---\nid: <% tp.date.now(\"YYYYMMDDHHmm\") %>\n"
                    "created: <% tp.date.now('YYYY-MM-DD') %>\n"
                    "alt_id: {{date:YYYYMMDDHHmm}}\n"
                    "title: <% tp.file.title %>\n---\n");
        vault.rescan();
        QTRY_COMPARE(names(vault.templates()).size(), 2);
        const QString renderedPerm = vault.templateText(perm, note);
        const QRegularExpression idRe(QStringLiteral("id: \\d{12}\n"));
        QVERIFY2(idRe.match(renderedPerm).hasMatch(), qPrintable(renderedPerm));
        QVERIFY2(renderedPerm.contains("created: " + QDate::currentDate().toString(Qt::ISODate)),
                 qPrintable(renderedPerm));
        const QRegularExpression altIdRe(QStringLiteral("alt_id: \\d{12}\n"));
        QVERIFY2(altIdRe.match(renderedPerm).hasMatch(), qPrintable(renderedPerm));
        QVERIFY2(renderedPerm.contains("title: Note\n"), qPrintable(renderedPerm));
    }

    void opensPdfAndKeepsTheMarkdownDocument() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString note = dir.filePath("Note.md");
        const QString pdf = dir.filePath("Two pages # records.PDF");
        write(note, "# Note\n");
        write(dir.filePath("Templates/Note starter.md"), "# Template for {{title}}\n");
        {
            QPdfWriter writer(pdf);
            QPainter painter(&writer);
            QVERIFY(painter.isActive());
            painter.drawText(1000, 1000, QStringLiteral("Page one"));
            QVERIFY(writer.newPage());
            painter.drawText(1000, 1000, QStringLiteral("Page two"));
        }

        Vault vault;
        Backend backend;
        vault.setRoot(dir.path());
        vault.setSetting("rightOpen", true);
        vault.setSetting("rightMode", "outline");
        QQmlEngine engine;
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.rootContext()->setContextProperty("vault", &vault);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QScopedPointer<QObject> object(component.create());
        auto *window = qobject_cast<QQuickWindow *>(object.data());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        QVERIFY(QMetaObject::invokeMethod(window, "openPath", Q_ARG(QVariant, note),
                                          Q_ARG(QVariant, false), Q_ARG(QVariant, QVariant())));
        QCOMPARE(window->property("currentPath").toString(), note);

        auto *bookmarkTab = window->findChild<QObject *>("bookmarksTab");
        auto *bookmarkAction = window->findChild<QObject *>("bookmarkCurrent");
        QVERIFY(bookmarkTab && bookmarkAction);
        QVERIFY(QMetaObject::invokeMethod(bookmarkTab, "clicked"));
        auto *sidebarFiles = window->findChild<QObject *>("sidebarFileList");
        QTRY_VERIFY(sidebarFiles && sidebarFiles->property("visible").toBool());
        QVERIFY(QMetaObject::invokeMethod(bookmarkAction, "clicked"));
        QTRY_COMPARE(sidebarFiles->property("count").toInt(), 1);
        const QString shots = qEnvironmentVariable("VAULT_TEST_SHOTS");
        if (!shots.isEmpty()) {
            QTest::qWait(100);
            window->grabWindow().save(shots + "/bookmarks.png");
        }

        QVERIFY(QMetaObject::invokeMethod(window, "openPath", Q_ARG(QVariant, pdf),
                                          Q_ARG(QVariant, false), Q_ARG(QVariant, QVariant())));
        auto *viewer = window->findChild<QObject *>("pdfViewer");
        QTRY_VERIFY(viewer && viewer->property("opened").toBool());
        QTRY_VERIFY(viewer->property("ready").toBool());
        QCOMPARE(viewer->property("pageCount").toInt(), 2);
        QTRY_VERIFY(names(vault.recentFiles()).contains("Two pages # records.PDF"));
        if (!shots.isEmpty())
            window->grabWindow().save(shots + "/pdf.png");
        QCOMPARE(window->property("currentPath").toString(), note);
        QVERIFY(QMetaObject::invokeMethod(viewer, "close"));
        QTRY_VERIFY(!viewer->property("opened").toBool());
        QCOMPARE(window->property("currentPath").toString(), note);

        auto *templatesTab = window->findChild<QObject *>("templatesTab");
        QVERIFY(templatesTab && QMetaObject::invokeMethod(templatesTab, "clicked"));
        QTRY_COMPARE(sidebarFiles->property("count").toInt(), 1);
        QTRY_VERIFY(sidebarFiles->property("currentItem").value<QQuickItem *>());
        auto *templateRow = sidebarFiles->property("currentItem").value<QQuickItem *>();
        auto *insertTemplate = templateRow->findChild<QObject *>("sidebarFileAction");
        QVERIFY(insertTemplate && QMetaObject::invokeMethod(insertTemplate, "clicked"));
        QTRY_VERIFY(backend.documentText().contains("Template for Note"));

        auto *insertContents = window->findChild<QObject *>("insertTableOfContents");
        QTRY_VERIFY(insertContents && insertContents->property("visible").toBool());
        QVERIFY(QMetaObject::invokeMethod(insertContents, "clicked"));
        QTRY_VERIFY(backend.documentText().contains("[Template for Note](#template-for-note)"));
    }

    void indexesTasksAndResolvesDailyNotePaths() {
        QTemporaryDir dir;
        QTemporaryDir outside;
        QVERIFY(dir.isValid() && outside.isValid());
        const QString note = dir.filePath("Planner.md");
        const QString settings = dir.filePath(".obsidian/daily-notes.json");
        const QString daily = dir.filePath("Daily/2028-02-29.md");
        const QString source = QStringLiteral("---\n- [ ] Hidden property\n---\n- [ ] No date\n"
                       "- [ ] First 📅 2028-02-29\n1. [x] Done\n~~~\n- [ ] Sample\n~~~\n");
        write(note, source.toUtf8());
        write(settings, R"({"folder":"Daily","format":"YYYY-MM-DD"})");
        write(daily, "# Leap day");

        Vault vault;
        vault.setRoot(dir.path());
        QTRY_VERIFY(!vault.indexing());
        const auto tasks = vault.tasks(false);
        QCOMPARE(tasks.size(), 2);
        const auto first = tasks.first().toMap();
        QCOMPARE(first.value("text").toString(), QString("First"));
        QCOMPARE(first.value("due").toString(), QString("2028-02-29"));
        QCOMPARE(first.value("path").toString(), note);
        const int position = first.value("position").toInt();
        QCOMPARE(source.at(position + first.value("marker").toInt()), QLatin1Char(' '));
        QCOMPARE(vault.tasks(true).first().toMap().value("text").toString(), QString("Done"));
        QCOMPARE(vault.dailyNotePath("2028-02-29"), daily);
        QCOMPARE(vault.dailyNotesInMonth(2028, 2), QVariantList{29});
        QVERIFY(vault.dailyNotePath("2027-02-29").isEmpty());

#ifdef Q_OS_UNIX
        QVERIFY(QFile::link(outside.path(), dir.filePath("Outside")));
        write(settings, R"({"folder":"Outside"})");
        QVERIFY(vault.dailyNotePath("2028-02-29").isEmpty());
#endif
    }

    void editsTablesTasksAndDailyNotesFromTheWindow() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString note = dir.filePath("Planning.md");
        write(dir.filePath(".obsidian/daily-notes.json"), R"({"folder":"Daily"})");
        write(note, "# Planning\n\n- [ ] Check the plan\n\n| First | Second |\n"
                    "| :--- | ---: |\n| A\\|B | C |\n\n~~~\n| Unsafe | Example |\n| --- | --- |\n~~~\n");

        Vault vault;
        Backend backend;
        vault.setRoot(dir.path());
        vault.setSetting("leftOpen", true);
        vault.setSetting("rightOpen", true);
        QTRY_VERIFY(!vault.indexing());
        QQmlEngine engine;
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.rootContext()->setContextProperty("vault", &vault);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QScopedPointer<QObject> object(component.create());
        auto *window = qobject_cast<QQuickWindow *>(object.data());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        QVERIFY(QMetaObject::invokeMethod(window, "openPath", Q_ARG(QVariant, note),
                                          Q_ARG(QVariant, false), Q_ARG(QVariant, QVariant())));
        auto *editor = window->findChild<QQuickItem *>("sourceEditor");
        QVERIFY(editor);
        auto *tableButton = window->findChild<QObject *>("tableToolsButton");
        auto *tableMenu = window->findChild<QObject *>("tableToolsMenu");
        QVERIFY(tableButton && tableMenu && QMetaObject::invokeMethod(tableButton, "clicked"));
        QTRY_VERIFY(tableMenu->property("opened").toBool());
        QVERIFY(QMetaObject::invokeMethod(tableMenu, "close"));
        QTRY_VERIFY(!tableMenu->property("opened").toBool());
        editor->setProperty("cursorPosition", backend.documentText().indexOf("First"));
        QVariant changed;
        QVERIFY(QMetaObject::invokeMethod(window, "editTable", Q_RETURN_ARG(QVariant, changed),
                                          Q_ARG(QVariant, QString("format"))));
        QVERIFY(changed.toBool());
        QVERIFY(backend.documentText().contains("| A\\|B"));
        QVERIFY(backend.documentText().contains(":----"));
        const int first = editor->property("cursorPosition").toInt();
        QTest::keyClick(window, Qt::Key_Tab);
        QVERIFY(editor->property("cursorPosition").toInt() > first);
        QTest::keyClick(window, Qt::Key_Tab, Qt::ShiftModifier);
        QCOMPARE(editor->property("cursorPosition").toInt(), first);
        QVERIFY(QMetaObject::invokeMethod(window, "editTable", Q_RETURN_ARG(QVariant, changed),
                                          Q_ARG(QVariant, QString("column"))));
        QVERIFY(changed.toBool());
        QVERIFY(backend.documentText().contains("| First | Second |     |"));
        QVERIFY(QMetaObject::invokeMethod(window, "editTable", Q_RETURN_ARG(QVariant, changed),
                                          Q_ARG(QVariant, QString("row"))));
        QVERIFY(changed.toBool());
        editor->setProperty("cursorPosition", backend.documentText().indexOf("Unsafe"));
        QVERIFY(QMetaObject::invokeMethod(window, "editTable", Q_RETURN_ARG(QVariant, changed),
                                          Q_ARG(QVariant, QString("format"))));
        QVERIFY(!changed.toBool());

        auto *tasksTab = window->findChild<QObject *>("tasksTab");
        QVERIFY(tasksTab && QMetaObject::invokeMethod(tasksTab, "clicked"));
        auto *tasks = window->findChild<QObject *>("vaultTaskList");
        QTRY_VERIFY(tasks && tasks->property("count").toInt() == 1);
        QTRY_VERIFY(tasks->property("currentItem").value<QQuickItem *>());
        auto *taskRow = tasks->property("currentItem").value<QQuickItem *>();
        auto *toggle = taskRow->findChild<QObject *>("toggleVaultTask");
        QVERIFY(toggle && QMetaObject::invokeMethod(toggle, "clicked"));
        QTRY_VERIFY(backend.documentText().contains("- [x] Check the plan"));
        backend.save();
        QTRY_COMPARE(tasks->property("count").toInt(), 0);

        auto *calendarTab = window->findChild<QObject *>("calendarTab");
        QVERIFY(calendarTab && QMetaObject::invokeMethod(calendarTab, "clicked"));
        auto *calendar = window->findChild<QQuickItem *>("dailyNoteCalendar");
        QTRY_VERIFY(calendar && calendar->isVisible());
        auto *create = window->findChild<QObject *>("openDailyNote");
        QVERIFY(create && create->property("enabled").toBool());
        QVERIFY(QMetaObject::invokeMethod(create, "clicked"));
        const QString daily = dir.filePath("Daily/" + QDate::currentDate().toString(Qt::ISODate) + ".md");
        QTRY_VERIFY(QFile::exists(daily));
        QTRY_COMPARE(window->property("currentPath").toString(), daily);
        QTRY_COMPARE(create->property("text").toString(), QString("Open Daily Note"));

        // Right-sidebar tabs can be reordered and their order is persisted.
        auto *rightTabs = window->findChild<QQuickItem *>("rightSidebarTabs");
        QVERIFY(rightTabs);
        auto *infoSide = rightTabs->parentItem()->parentItem();
        QVERIFY(infoSide && QMetaObject::invokeMethod(infoSide, "moveTab",
                                                      Q_ARG(QVariant, QString("tasks")),
                                                      Q_ARG(QVariant, 0)));
        const QString savedOrder = vault.setting("rightTabOrder").toString();
        QVERIFY2(savedOrder.startsWith("[\"tasks\","), qPrintable(savedOrder));

        // Left-sidebar tabs can also be reordered and their order is persisted.
        auto *leftTabs = window->findChild<QQuickItem *>("leftSidebarTabs");
        QVERIFY(leftTabs);
        auto *vaultSide = leftTabs->parentItem()->parentItem()->parentItem();
        QVERIFY(vaultSide && QMetaObject::invokeMethod(vaultSide, "moveTab",
                                                       Q_ARG(QVariant, QString("templates")),
                                                       Q_ARG(QVariant, 0)));
        const QString savedLeftOrder = vault.setting("leftTabOrder").toString();
        QVERIFY2(savedLeftOrder.startsWith("[\"templates\","), qPrintable(savedLeftOrder));

        const QString shots = qEnvironmentVariable("VAULT_TEST_SHOTS");
        if (!shots.isEmpty()) {
            QTest::qWait(200);
            window->grabWindow().save(shots + "/calendar.png");
        }
    }

    void extractsLinksOutsideCode() {
        const QList<Vault::Link> links = Vault::extractLinks(
            "[[One]] ![[pic.png]] [[Two#Head|shown]] `[[Code]]`\n```\n[[Fenced]]\n```\n"
            "[md](Three.md) [web](https://example.com) [[Four^block]] "
            "[p](<Five (2).md>) [q](Six%20(3).md)");
        QStringList targets;
        for (const Vault::Link &link : links)
            targets << link.target;
        QCOMPARE(targets, (QStringList{"One", "pic.png", "Two", "Four", "Three.md", "Five (2).md", "Six (3).md"}));
        QVERIFY(links.at(1).embed);
    }

    void outlinesHeadingsOutsideFences() {
        const QVariantList outline = Vault::outline(
            "---\ntitle: x\n---\n# One **bold**\ntext\n```\n# not\n```\n### Three [[Link|shown]] ##\n#hashtag\n");
        QCOMPARE(outline.size(), 2);
        QCOMPARE(outline.at(0).toMap().value("text").toString(), QString("One bold"));
        QCOMPARE(outline.at(0).toMap().value("position").toInt(), 17);
        QCOMPARE(outline.at(1).toMap().value("level").toInt(), 3);
        QCOMPARE(outline.at(1).toMap().value("text").toString(), QString("Three shown"));
    }

    void scansTreeWordsAndBacklinks() {
        QTemporaryDir dir;
        makeVault(dir.path());
        const Vault::Index index = Vault::scan(dir.path(), {});
        QVERIFY(!index.notes.contains(".trash/Old.md"));
        QVERIFY(!index.notes.contains(".obsidian/app.json"));
        QVERIFY(index.notes.contains("Notes/picture.png"));
        // Folders first, then names in natural order.
        QCOMPARE(index.children.value(""), (QStringList{"Inbox", "Notes", "Gamma.md"}));
        QCOMPARE(index.children.value("Notes").mid(0, 2), (QStringList{"Notes/9 Nine.md", "Notes/10 Ten.md"}));
        // Words leave the frontmatter out and add up through the folders.
        QCOMPARE(index.notes.value("Notes/Alpha.md").words,
                 Backend::countWords(index.notes.value("Notes/Alpha.md").text.mid(
                     Vault::frontmatterLength(index.notes.value("Notes/Alpha.md").text))));
        int all = 0;
        for (const Vault::Note &note : index.notes)
            all += note.words;
        QCOMPARE(index.folderWords.value(""), all);
        QCOMPARE(index.backlinks.value("Notes/Alpha.md"), (QStringList{"Gamma.md", "Inbox/Beta.md"}));
        // [[Gamma]] from Notes/ means the Gamma beside it.
        QCOMPARE(index.backlinks.value("Notes/Gamma.md"), QStringList{"Notes/Alpha.md"});
        QVERIFY(!index.backlinks.contains("Gamma.md"));
    }

    void resolvesLinksAsObsidianDoes() {
        QTemporaryDir dir;
        makeVault(dir.path());
        const Vault::Index index = Vault::scan(dir.path(), {});
        QCOMPARE(Vault::resolveIn(index, "beta", "Notes/Alpha.md"), QString("Inbox/Beta.md"));
        QCOMPARE(Vault::resolveIn(index, "Gamma", "Inbox/Beta.md"), QString("Gamma.md"));
        QCOMPARE(Vault::resolveIn(index, "Gamma", "Notes/Alpha.md"), QString("Notes/Gamma.md"));
        QCOMPARE(Vault::resolveIn(index, "Notes/Gamma.md", "Gamma.md"), QString("Notes/Gamma.md"));
        QCOMPARE(Vault::resolveIn(index, "picture.png", "Gamma.md"), QString("Notes/picture.png"));
        QCOMPARE(Vault::resolveIn(index, "Missing note", "Gamma.md"), QString());
        // Relative paths count from the linking note; moved folders fall back to the name.
        QCOMPARE(Vault::resolveIn(index, "../Gamma.md", "Notes/Alpha.md"), QString("Gamma.md"));
        QCOMPARE(Vault::resolveIn(index, "./Gamma.md", "Notes/Alpha.md"), QString("Notes/Gamma.md"));
        QCOMPARE(Vault::resolveIn(index, "../../Old/Place/Beta.md", "Notes/Alpha.md"), QString("Inbox/Beta.md"));
        QCOMPARE(Vault::resolveIn(index, "", "Gamma.md"), QString("Gamma.md"));
    }

    void reusesUnchangedNotesOnRescan() {
        QTemporaryDir dir;
        makeVault(dir.path());
        const Vault::Index first = Vault::scan(dir.path(), {});
        write(dir.path() + "/Gamma.md", "# Gamma\nNow it links [[Beta]] instead, with more words.\n");
        QFile touched(dir.path() + "/Gamma.md");
        QVERIFY(touched.open(QIODevice::ReadWrite));
        QVERIFY(touched.setFileTime(QDateTime::currentDateTime().addSecs(5),
                                    QFileDevice::FileModificationTime));
        touched.close();
        const Vault::Index second = Vault::scan(dir.path(), first);
        QVERIFY(second.backlinks.value("Inbox/Beta.md").contains("Gamma.md"));
        QVERIFY(!second.backlinks.value("Notes/Alpha.md").contains("Gamma.md"));
        // Unchanged notes share their text with the previous index.
        QVERIFY(second.notes.value("Notes/Alpha.md").text.isSharedWith(first.notes.value("Notes/Alpha.md").text));
    }

    void switchesSearchesAndCompletes() {
        QTemporaryDir dir;
        makeVault(dir.path());
        Vault vault;
        QSignalSpy indexed(&vault, &Vault::indexChanged);
        vault.setRoot(dir.path());
        QTRY_VERIFY(!vault.indexing());
        QCOMPARE(vault.noteCount(), 6);

        QCOMPARE(names(vault.quickSwitch("alp")).value(0), QString("Alpha"));
        QCOMPARE(names(vault.quickSwitch("bta")).value(0), QString("Beta"));
        QVERIFY(names(vault.quickSwitch("zzzz")).isEmpty());
        QCOMPARE(vault.quickSwitch("").size(), 6);

        const QVariantList hits = vault.search("clauses");
        QStringList hitNames = names(hits);
        hitNames.sort();
        QCOMPARE(hitNames, (QStringList{"Alpha", "Gamma"}));
        const QVariantMap snippet = hits.at(0).toMap().value("snippets").toList().at(0).toMap();
        QVERIFY(snippet.value("text").toString().contains("clauses"));
        QCOMPARE(vault.search("\"second Gamma\"").size(), 1);
        QVERIFY(vault.search("clauses nowhere").isEmpty());

        // Two notes are named Gamma, so a link to either needs its path.
        QStringList inserts;
        for (const QVariant &row : vault.linkCompletions("gam"))
            inserts << row.toMap().value("insert").toString();
        QVERIFY(inserts.contains("Gamma") || inserts.contains("Notes/Gamma"));
        QCOMPARE(vault.linkCompletions("bet").value(0).toMap().value("insert").toString(), QString("Beta"));

        const QVariantList back = vault.backlinks(dir.path() + "/Notes/Alpha.md");
        QCOMPARE(names(back), (QStringList{"Gamma", "Beta"}));
        QCOMPARE(vault.backlinkCount(dir.path() + "/Notes/Alpha.md"), 2);
        const QVariantList out = vault.outgoingLinks("[[Beta]] [[beta]] [[Nope]]", dir.path() + "/Gamma.md");
        QCOMPARE(out.size(), 2);
        QVERIFY(out.at(0).toMap().value("exists").toBool());
        QVERIFY(!out.at(1).toMap().value("exists").toBool());
    }

    void createsNotesWhereObsidianWould() {
        QTemporaryDir dir;
        makeVault(dir.path());
        Vault vault;
        vault.setRoot(dir.path());
        QTRY_VERIFY(!vault.indexing());
        // app.json says new notes go to Inbox.
        QCOMPARE(vault.newNotePath("New: idea?", dir.path() + "/Notes/Alpha.md"),
                 dir.path() + "/Inbox/New idea.md");
        QCOMPARE(vault.newNotePath("Beta"), dir.path() + "/Inbox/Beta 1.md");
        QCOMPARE(vault.notePathIn("Notes", "Alpha"), dir.path() + "/Notes/Alpha 1.md");
        const QString created = vault.createNote(dir.path() + "/Inbox/Fresh.md");
        QVERIFY(QFileInfo(created).isFile());
        QCOMPARE(vault.createFolder("Notes", "Sub"), QString("Notes/Sub"));
        QVERIFY(QFileInfo(dir.path() + "/Notes/Sub").isDir());
        QTRY_VERIFY(vault.quickSwitch("Fresh").size() == 1);
        QCOMPARE(vault.vaultForFile(dir.path() + "/Notes/Alpha.md"), dir.path());
    }

    void editorHighlightsWikilinks() {
        const QString line = "See [[Beta|the second]] and [[Alpha#Head]].";
        QCOMPARE(MarkdownHighlighter::linkUrlAt(line, line.indexOf("second")), QString("wikilink:Beta"));
        QCOMPARE(MarkdownHighlighter::linkUrlAt(line, line.indexOf("Alpha") + 1), QString("wikilink:Alpha#Head"));
        QCOMPARE(MarkdownHighlighter::linkUrlAt(line, 1), QString());
        const auto markup = MarkdownHighlighter::inlineMarkup(line);
        QCOMPARE(markup.size(), 2);
        QCOMPARE(markup.at(0).kind, MarkdownHighlighter::InlineKind::WikiLink);
        QCOMPARE(line.mid(markup.at(0).content.start, markup.at(0).content.length), QString("the second"));
        QCOMPARE(line.mid(markup.at(0).markers[0].start, markup.at(0).markers[0].length), QString("[[Beta|"));
    }

    void readModeFollowsWikilinksAndKeepsThem() {
        const QString markdown = "---\ntitle: Hidden\n---\n# Note\nSee [[Beta]] and [[Gamma|the third]], "
                                 "and `[[code]]`.\n";
        const QString html = Backend::renderReadingHtml(markdown, "#ff0000");
        QVERIFY(!html.contains("title: Hidden"));
        QVERIFY(html.contains("<a href=\"wikilink:Beta\">Beta</a>"));
        QVERIFY(html.contains("<a href=\"wikilink:Gamma\">the third</a>"));
        QVERIFY(html.contains("<code>[[code]]</code>"));

        QTextDocument reading;
        reading.setHtml(html);
        const QString back = Backend::readingMarkdown(reading);
        QVERIFY2(back.contains("[[Beta]]"), qPrintable(back));
        QVERIFY2(back.contains("[[Gamma|the third]]"), qPrintable(back));
        QVERIFY2(!back.contains("wikilink:"), qPrintable(back));
    }

    void windowResizesAndRemembersBothSidebars() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());

        QSettings settings;
        const QStringList keys{"vaultLayout/leftOpen", "vaultLayout/rightOpen",
                               "vaultLayout/leftPanelWidth", "vaultLayout/rightPanelWidth"};
        QVariantList previous;
        for (const QString &key : keys) {
            previous.append(settings.value(key));
            settings.remove(key);
        }
        const auto restore = qScopeGuard([&] {
            for (qsizetype i = 0; i < keys.size(); ++i) {
                if (previous.at(i).isValid())
                    settings.setValue(keys.at(i), previous.at(i));
                else
                    settings.remove(keys.at(i));
            }
        });
        const auto restoreDirection = qScopeGuard([direction = QGuiApplication::layoutDirection()] {
            QGuiApplication::setLayoutDirection(direction);
        });
        QGuiApplication::setLayoutDirection(Qt::LeftToRight);

        Vault vault;
        Backend backend;
        vault.setRoot(dir.path());
        vault.setSetting("rightOpen", true);
        QQmlEngine engine;
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.rootContext()->setContextProperty("vault", &vault);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QScopedPointer<QObject> object(component.create());
        auto *window = qobject_cast<QQuickWindow *>(object.data());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        auto *left = window->findChild<QQuickItem *>("leftSidebarDivider");
        auto *right = window->findChild<QQuickItem *>("rightSidebarDivider");
        QVERIFY(left && right && left->isVisible() && right->isVisible());

        const auto center = [](const QQuickItem *divider) {
            return divider->mapToScene(QPointF(divider->width() / 2, divider->height() / 2)).toPoint();
        };
        const auto drag = [&](QQuickItem *divider, int dx) {
            const QPoint from = center(divider);
            const QPoint to = from + QPoint(dx, 0);
            QTest::mousePress(window, Qt::LeftButton, {}, from);
            QTest::mouseMove(window, from + QPoint(dx / 2, 0));
            QTest::mouseMove(window, to);
            QTest::mouseRelease(window, Qt::LeftButton, {}, to);
        };
        const auto leftWidth = [&] { return window->property("leftPanelWidth").toInt(); };
        const auto rightWidth = [&] { return window->property("rightPanelWidth").toInt(); };

        QCOMPARE(leftWidth(), 270);
        QCOMPARE(rightWidth(), 260);
        drag(left, 80);
        QCOMPARE(leftWidth(), 350);
        QCOMPARE(rightWidth(), 260);
        drag(right, -60);
        QCOMPARE(rightWidth(), 320);
        QCOMPARE(leftWidth(), 350);

        window->resize(960, 700);
        QTRY_COMPARE(window->property("pageWidth").toInt(), 480);
        QVERIFY(left->isVisible() && right->isVisible());
        window->resize(1280, 820);
        QTRY_COMPARE(leftWidth(), 350);
        QCOMPARE(rightWidth(), 320);

        QGuiApplication::setLayoutDirection(Qt::RightToLeft);
        QTRY_VERIFY(center(left).x() > center(right).x());
        drag(left, -30);
        QCOMPARE(leftWidth(), 380);
        QCOMPARE(rightWidth(), 320);
        QTest::mouseDClick(window, Qt::LeftButton, {}, center(right));
        QCOMPARE(rightWidth(), 260);
        QCOMPARE(leftWidth(), 380);

        object.reset(component.create());
        window = qobject_cast<QQuickWindow *>(object.data());
        QVERIFY(window);
        QCOMPARE(leftWidth(), 380);
        QCOMPARE(rightWidth(), 260);
    }

    void windowBrowsesTheVault() {
        QTemporaryDir dir;
        makeVault(dir.path());
        Backend backend;
        Vault vault;
        vault.setRoot(dir.path());
        QTRY_VERIFY(!vault.indexing());
        vault.setSetting("rightOpen", true);

        QQmlEngine engine;
        engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
        engine.rootContext()->setContextProperty(QStringLiteral("vault"), &vault);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QScopedPointer<QObject> object(component.create());
        auto *window = qobject_cast<QQuickWindow *>(object.data());
        QVERIFY(window);
        window->resize(1400, 860);
        window->show();
        QVERIFY(QTest::qWaitForWindowExposed(window));
        const QString shots = qEnvironmentVariable("VAULT_TEST_SHOTS");
        const auto shot = [&](const char *name) {
            if (!shots.isEmpty())
                window->grabWindow().save(shots + "/" + name + ".png");
        };

        const QString alpha = dir.path() + "/Notes/Alpha.md";
        const QString beta = dir.path() + "/Inbox/Beta.md";
        QMetaObject::invokeMethod(window, "openPath", Q_ARG(QVariant, alpha),
                                  Q_ARG(QVariant, false), Q_ARG(QVariant, QVariant()));
        QCOMPARE(window->property("currentPath").toString(), alpha);
        QTRY_COMPARE(window->property("docOutline").toList().size(), 2);
        QCOMPARE(window->property("docProperties").toList().size(), 3);
        QTest::qWait(200);
        shot("1-alpha-read");

        // A [[link]] opens its note in the same tab.
        QMetaObject::invokeMethod(window, "followLink", Q_ARG(QVariant, QString("wikilink:Beta")),
                                  Q_ARG(QVariant, false));
        QCOMPARE(window->property("currentPath").toString(), beta);
        QCOMPARE(window->property("tabs").toList().size(), 1);

        // Ctrl-opening Alpha gives it a tab of its own; Ctrl+W closes it.
        QMetaObject::invokeMethod(window, "openPath", Q_ARG(QVariant, alpha),
                                  Q_ARG(QVariant, true), Q_ARG(QVariant, QVariant()));
        QCOMPARE(window->property("tabs").toList().size(), 2);
        QCOMPARE(window->property("currentTab").toInt(), 1);
        QTest::keyClick(window, Qt::Key_Tab, Qt::ControlModifier);
        QCOMPARE(window->property("currentPath").toString(), beta);
        QTest::keyClick(window, Qt::Key_Left, Qt::AltModifier);
        QCOMPARE(window->property("currentPath").toString(), alpha);
        QTest::keyClick(window, Qt::Key_W, Qt::ControlModifier);
        QCOMPARE(window->property("tabs").toList().size(), 1);
        QCOMPARE(window->property("currentPath").toString(), beta);

        // Ctrl+T prompts for a new note and opens it in a new tab.
        QTest::keyClick(window, Qt::Key_T, Qt::ControlModifier);
        QObject *namePrompt = window->findChild<QObject *>(QStringLiteral("namePrompt"));
        QVERIFY(namePrompt);
        QTRY_VERIFY2(namePrompt->property("visible").toBool(), "new note prompt did not open on Ctrl+T");
        auto *nameField = window->findChild<QQuickItem *>(QStringLiteral("namePromptField"));
        QTRY_VERIFY(nameField && nameField->hasActiveFocus());
        type(window, "Fresh Tab");
        QTest::keyClick(window, Qt::Key_Return);
        QTRY_VERIFY(!namePrompt->property("visible").toBool());
        QTRY_COMPARE(window->property("currentPath").toString(), dir.path() + "/Inbox/Fresh Tab.md");
        QCOMPARE(window->property("tabs").toList().size(), 2);
        QCOMPARE(window->property("currentTab").toInt(), 1);
        QTest::keyClick(window, Qt::Key_W, Qt::ControlModifier);
        QCOMPARE(window->property("tabs").toList().size(), 1);
        QCOMPARE(window->property("currentPath").toString(), beta);

        // A link to a note that doesn't exist yet makes it, where app.json says.
        QMetaObject::invokeMethod(window, "followLink", Q_ARG(QVariant, QString("wikilink:Brand new")),
                                  Q_ARG(QVariant, false));
        QCOMPARE(window->property("currentPath").toString(), dir.path() + "/Inbox/Brand new.md");

        // Typing [[ offers notes, and Return takes the first.
        auto *editor = window->findChild<QQuickItem *>(QStringLiteral("sourceEditor"));
        QVERIFY(editor);
        QMetaObject::invokeMethod(window, "setReadMode", Q_ARG(QVariant, false));
        QMetaObject::invokeMethod(editor, "forceActiveFocus");
        type(window, "See [[alph");
        auto *completions = window->findChild<QQuickItem *>(QStringLiteral("linkCompletions"));
        QTRY_VERIFY(completions && completions->isVisible());
        shot("2-link-completion");
        QTest::keyClick(window, Qt::Key_Return);
        QCOMPARE(editor->property("text").toString(), QString("See [[Alpha]]"));

        // Ctrl+O finds notes by name.
        QTest::keyClick(window, Qt::Key_O, Qt::ControlModifier);
        QObject *switcher = window->findChild<QObject *>(QStringLiteral("quickSwitcher"));
        QVERIFY(switcher);
        QTRY_VERIFY2(switcher->property("visible").toBool(), "switcher did not open");
        auto *field = window->findChild<QQuickItem *>(QStringLiteral("quickSwitcherField"));
        QTRY_VERIFY(field && field->hasActiveFocus());
        type(window, "gamma");
        QTest::qWait(300);
        shot("3-quick-switcher");
        QTest::keyClick(window, Qt::Key_Return);
        QTRY_VERIFY(window->property("currentPath").toString().endsWith("Gamma.md"));
        QTRY_VERIFY(!switcher->property("visible").toBool());

        // Vault search opens in the sidebar.
        QTest::keyClick(window, Qt::Key_F, Qt::ControlModifier | Qt::ShiftModifier);
        auto *search = window->findChild<QQuickItem *>(QStringLiteral("vaultSearchField"));
        QTRY_VERIFY(search && search->hasActiveFocus());
        type(window, "clauses");
        auto *results = window->findChild<QQuickItem *>(QStringLiteral("vaultSearchResults"));
        QTRY_COMPARE(results->property("count").toInt(), 2);
        QTest::qWait(100);
        shot("4-vault-search");

        // Tabs come back next time.
        const QString saved = vault.setting("workspace").toString();
        QVERIFY2(saved.contains("Gamma.md"), qPrintable(saved));
    }

    void restoresOpenTabsAndModeAcrossRestart() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString first = dir.filePath(QStringLiteral("First.md"));
        const QString second = dir.filePath(QStringLiteral("Second.md"));
        auto writeNote = [](const QString &path, const QByteArray &text) {
            QFile f(path);
            QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
            QCOMPARE(f.write(text), qint64(text.size()));
        };
        writeNote(first, "# First\n\nBody one.\n");
        writeNote(second, "# Second\n\nBody two.\n");

        {
            Backend backend;
            Vault vault;
            vault.setRoot(dir.path());
            QQmlEngine engine;
            engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
            engine.rootContext()->setContextProperty(QStringLiteral("vault"), &vault);
            QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
            QVERIFY2(component.isReady(), qPrintable(component.errorString()));
            QScopedPointer<QObject> root(component.create());
            QVERIFY(root);

            QVERIFY(QMetaObject::invokeMethod(root.data(), "openPath",
                                              Q_ARG(QVariant, first), Q_ARG(QVariant, false),
                                              Q_ARG(QVariant, QVariant())));
            QTRY_COMPARE(root->property("currentPath").toString(), first);
            QVERIFY(QMetaObject::invokeMethod(root.data(), "openPath",
                                              Q_ARG(QVariant, second), Q_ARG(QVariant, true),
                                              Q_ARG(QVariant, QVariant())));
            QTRY_COMPARE(root->property("currentPath").toString(), second);
            QVERIFY(QMetaObject::invokeMethod(root.data(), "setReadMode",
                                              Q_ARG(QVariant, false)));
            QVERIFY(QMetaObject::invokeMethod(root.data(), "saveWorkspace"));
        }

        // A fresh window restores both tabs, the active tab (Second.md), and edit mode.
        {
            Backend backend;
            Vault vault;
            vault.setRoot(dir.path());
            QQmlEngine engine;
            engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
            engine.rootContext()->setContextProperty(QStringLiteral("vault"), &vault);
            QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
            QVERIFY2(component.isReady(), qPrintable(component.errorString()));
            QScopedPointer<QObject> root(component.create());
            QVERIFY(root);

            QTRY_COMPARE(root->property("currentPath").toString(), second);
            QCOMPARE(root->property("tabs").toList().size(), 2);
            QTRY_COMPARE(root->property("readMode").toBool(), false);
        }
    }

    void followsAndOpensOmawriteUrlsInApp() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        const QString first = dir.filePath(QStringLiteral("First Note.md"));
        const QString second = dir.filePath(QStringLiteral("Second Note.md"));
        auto writeNote = [](const QString &path, const QByteArray &text) {
            QFile f(path);
            QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
            QCOMPARE(f.write(text), qint64(text.size()));
        };
        writeNote(first, "# First\n");
        writeNote(second, "# Second\n");

        Backend backend;
        Vault vault;
        vault.setRoot(dir.path());
        QTRY_VERIFY(!vault.indexing());

        QQmlEngine engine;
        engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
        engine.rootContext()->setContextProperty(QStringLiteral("vault"), &vault);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QScopedPointer<QObject> root(component.create());
        QVERIFY(root);

        QVERIFY(QMetaObject::invokeMethod(root.data(), "openPath",
                                          Q_ARG(QVariant, first), Q_ARG(QVariant, false),
                                          Q_ARG(QVariant, QVariant())));
        QTRY_COMPARE(root->property("currentPath").toString(), first);

        // Following an omawrite:// link in a note opens the target directly in Write.
        QVERIFY(QMetaObject::invokeMethod(root.data(), "followLink",
                                          Q_ARG(QVariant, Backend::noteUrl(second)),
                                          Q_ARG(QVariant, false)));
        QTRY_COMPARE(root->property("currentPath").toString(), second);

        // An external omawrite:// URI forwarded via D-Bus opens in a new tab.
        QVERIFY(QMetaObject::invokeMethod(root.data(), "openExternalPath",
                                          Q_ARG(QVariant, first)));
        QTRY_COMPARE(root->property("currentPath").toString(), first);
        QCOMPARE(root->property("tabs").toList().size(), 2);
    }

    void togglesExpandAndCollapseAllFolders() {
        QTemporaryDir dir;
        QVERIFY(dir.isValid());
        makeVault(dir.path());
        write(dir.filePath("Notes/Deep/Leaf.md"), "# Leaf\n");

        Backend backend;
        Vault vault;
        vault.setRoot(dir.path());
        vault.setSetting("expanded", "[]");
        QTRY_VERIFY(!vault.indexing());
        QCOMPARE(vault.folders(), (QStringList{"Inbox", "Notes", "Notes/Deep"}));

        QQmlEngine engine;
        engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
        engine.rootContext()->setContextProperty(QStringLiteral("vault"), &vault);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QFINDTESTDATA("../src/Main.qml")));
        QVERIFY2(component.isReady(), qPrintable(component.errorString()));
        QScopedPointer<QObject> object(component.create());
        auto *window = qobject_cast<QQuickWindow *>(object.data());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));

        auto *toggleButton = window->findChild<QObject *>(QStringLiteral("toggleFoldersButton"));
        auto *fileTree = window->findChild<QObject *>(QStringLiteral("fileTree"));
        QVERIFY(toggleButton && fileTree);

        // Initially no folders are expanded: button offers Expand All.
        QCOMPARE(window->property("expandedFolders").toStringList(), QStringList{});
        QCOMPARE(toggleButton->property("iconName").toString(), QStringLiteral("expand"));
        QCOMPARE(toggleButton->property("tooltip").toString(), QStringLiteral("Expand All"));
        const int collapsedCount = fileTree->property("count").toInt();
        QCOMPARE(collapsedCount, 3); // Inbox, Notes, Gamma

        // Clicking expands every folder, including nested subfolders.
        QVERIFY(QMetaObject::invokeMethod(toggleButton, "clicked"));
        QTRY_COMPARE(window->property("expandedFolders").toStringList(),
                     (QStringList{"Inbox", "Notes", "Notes/Deep"}));
        QCOMPARE(toggleButton->property("iconName").toString(), QStringLiteral("collapse"));
        QCOMPARE(toggleButton->property("tooltip").toString(), QStringLiteral("Collapse All"));
        QTRY_VERIFY(fileTree->property("count").toInt() > collapsedCount);
        const QStringList expandedNames = names(vault.treeRows(window->property("expandedFolders").toStringList()));
        QVERIFY(expandedNames.contains(QStringLiteral("Deep")));
        QVERIFY(expandedNames.contains(QStringLiteral("Leaf")));
        QVERIFY(expandedNames.contains(QStringLiteral("Beta")));

        // Clicking again collapses every folder.
        QVERIFY(QMetaObject::invokeMethod(toggleButton, "clicked"));
        QTRY_COMPARE(window->property("expandedFolders").toStringList(), QStringList{});
        QCOMPARE(toggleButton->property("iconName").toString(), QStringLiteral("expand"));
        QCOMPARE(toggleButton->property("tooltip").toString(), QStringLiteral("Expand All"));
        QTRY_COMPARE(fileTree->property("count").toInt(), collapsedCount);

        // If only a nested folder is left in expandedFolders while its parent is collapsed,
        // no folder is visibly expanded, so the button offers Expand All and expands everything.
        QVERIFY(QMetaObject::invokeMethod(window, "setExpandedFolders",
                                          Q_ARG(QVariant, QStringList{QStringLiteral("Notes/Deep")})));
        QTRY_COMPARE(toggleButton->property("iconName").toString(), QStringLiteral("expand"));
        QVERIFY(QMetaObject::invokeMethod(toggleButton, "clicked"));
        QTRY_COMPARE(window->property("expandedFolders").toStringList(),
                     (QStringList{"Inbox", "Notes", "Notes/Deep"}));
        QCOMPARE(toggleButton->property("iconName").toString(), QStringLiteral("collapse"));
    }

private:
    QTemporaryDir m_settings;
};

QTEST_MAIN(VaultTest)
#include "vault_tests.moc"
