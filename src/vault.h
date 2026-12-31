#pragma once

#include <QDate>
#include <QFileSystemWatcher>
#include <QFutureWatcher>
#include <QHash>
#include <QObject>
#include <QSharedPointer>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>

// A folder of Markdown notes, as Obsidian keeps one: indexed in the
// background for the file tree, the quick switcher, vault search, [[wikilinks]]
// and backlinks. Nothing here edits a note's text; the editor stays Backend's.
class Vault : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString root READ root NOTIFY rootChanged)
    Q_PROPERTY(QString name READ name NOTIFY rootChanged)
    Q_PROPERTY(bool indexing READ indexing NOTIFY indexingChanged)
    Q_PROPERTY(int noteCount READ noteCount NOTIFY indexChanged)
    Q_PROPERTY(QVariantList bookmarks READ bookmarks NOTIFY bookmarksChanged)
    Q_PROPERTY(QVariantList recentFiles READ recentFiles NOTIFY recentFilesChanged)
    // Bumped on every new index, so QML bindings that call into the index
    // can depend on it and run again.
    Q_PROPERTY(int revision READ revision NOTIFY indexChanged)

public:
    struct Link {
        QString target;  // as written, less any #heading, ^block or |alias
        bool embed = false;
    };

    struct Task {
        QString line;
        QString text;
        QDate due;
        int position;
        int marker;
        bool completed;
    };

    struct Note {
        QString rel;      // path inside the vault, with its extension
        QString name;     // file name less .md
        qint64 modified = 0;
        qint64 size = 0;
        int words = 0;
        bool markdown = true;
        QString text;     // kept for vault search and backlink context
        QList<Link> links;
        QList<Task> tasks;
    };

    struct Index {
        QHash<QString, Note> notes;                // by rel
        QHash<QString, QStringList> children;      // folder rel ("" is the root) -> sorted child rels
        QHash<QString, int> folderWords;           // folder rel -> words in all notes under it
        QHash<QString, QStringList> byName;        // lower-case name -> note rels
        QHash<QString, QString> byPath;            // lower-case rel (notes less .md) -> rel
        QHash<QString, QStringList> backlinks;     // target rel -> source rels
        QStringList folders;
    };

    explicit Vault(QObject *parent = nullptr);
    ~Vault() override;

    QString root() const { return m_root; }
    QString name() const;
    bool indexing() const { return m_indexing; }
    int noteCount() const;
    int revision() const { return m_revision; }

    // A vault is any folder; one with .obsidian in it, or above a file, is
    // found on its own.
    Q_INVOKABLE void setRoot(const QString &path);
    Q_INVOKABLE void close();
    Q_INVOKABLE QString vaultForFile(const QString &path) const;
    Q_INVOKABLE void rescan();

    Q_INVOKABLE QString absolutePath(const QString &rel) const;
    Q_INVOKABLE QString relativePath(const QString &absolute) const;
    Q_INVOKABLE bool contains(const QString &absolute) const;

    // The tree as rows, folders first, descending only into expanded folders.
    Q_INVOKABLE QVariantList treeRows(const QStringList &expanded) const;
    // Every non-hidden folder in the vault, as paths relative to root.
    Q_INVOKABLE QStringList folders() const;
    // Folders that hold a path, so the tree can reveal it.
    Q_INVOKABLE QStringList ancestors(const QString &rel) const;
    Q_INVOKABLE QVariantList quickSwitch(const QString &query, int limit = 50) const;
    Q_INVOKABLE QVariantList search(const QString &query, int limit = 200) const;
    Q_INVOKABLE QVariantList linkCompletions(const QString &query, int limit = 12) const;

    // Where a [[target]] written in fromAbsolute leads, or "" when no note
    // has that name.
    Q_INVOKABLE QString resolve(const QString &target, const QString &fromAbsolute = {}) const;
    Q_INVOKABLE QVariantList backlinks(const QString &absolute) const;
    Q_INVOKABLE int backlinkCount(const QString &absolute) const;
    Q_INVOKABLE QVariantList outgoingLinks(const QString &text, const QString &fromAbsolute) const;

    // Where a new note goes, as the vault's Obsidian settings say.
    Q_INVOKABLE QString newNotePath(const QString &name, const QString &fromAbsolute = {}) const;
    Q_INVOKABLE QString notePathIn(const QString &folderRel, const QString &name) const;
    Q_INVOKABLE QString createNote(const QString &absolute);
    Q_INVOKABLE bool fileExists(const QString &absolute) const;
    QVariantList bookmarks() const;
    Q_INVOKABLE void setBookmarked(const QString &absolute, bool bookmarked);
    QVariantList recentFiles() const;
    Q_INVOKABLE void recordRecentFile(const QString &absolute);
    Q_INVOKABLE QVariantList templates() const;
    Q_INVOKABLE QString templateText(const QString &absolute, const QString &notePath) const;
    Q_INVOKABLE QVariantList tasks(bool completed) const;
    Q_INVOKABLE QString dailyNotePath(const QString &isoDate) const;
    Q_INVOKABLE QVariantList dailyNotesInMonth(int year, int month) const;
    // The window's vault layout (tabs, panels, open folders), kept with the
    // app's other settings.
    Q_INVOKABLE QVariant setting(const QString &key, const QVariant &fallback = {}) const;
    Q_INVOKABLE void setSetting(const QString &key, const QVariant &value);
    Q_INVOKABLE QString createFolder(const QString &parentRel, const QString &name);
    Q_INVOKABLE bool moveToTrash(const QString &rel);

    Q_INVOKABLE static QVariantList outline(const QString &text);
    Q_INVOKABLE static QString tableOfContents(const QString &text);
    Q_INVOKABLE static QVariantList properties(const QString &text);
    Q_INVOKABLE static int readerHeadingPosition(QObject *quickTextDocument, int index,
                                                 const QString &text);

    // Pure helpers, shared with Backend's read mode and the tests.
    static int frontmatterLength(const QString &text);
    static QList<Link> extractLinks(const QString &text);
    static QString resolveIn(const Index &index, const QString &target, const QString &fromRel);
    static Index scan(const QString &root, const Index &previous);
    static int fuzzyScore(const QString &candidate, const QString &query);

signals:
    void rootChanged();
    void indexingChanged();
    void indexChanged();
    void bookmarksChanged();
    void recentFilesChanged();
    void statusMessage(const QString &message);

private:
    void startScan();
    QString m_scanRoot;
    void finishScan();
    void watchFolders();
    QVariantMap noteRow(const Note &note) const;

    QString m_root;
    QSharedPointer<const Index> m_index;
    QFutureWatcher<Index> m_scanWatcher;
    bool m_indexing = false;
    bool m_rescanPending = false;
    int m_revision = 0;
    QFileSystemWatcher m_watcher;
    QTimer m_rescanTimer;
};
