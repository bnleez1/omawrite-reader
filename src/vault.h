#pragma once

#include <QDateTime>
#include <QFutureWatcher>
#include <QHash>
#include <QObject>
#include <QTimer>
#include <QUrl>
#include <QVariantList>
#include <memory>

class Vault : public QObject {
    Q_OBJECT
    Q_PROPERTY(QUrl root READ root NOTIFY rootChanged)
    Q_PROPERTY(QUrl suggestedRoot READ suggestedRoot CONSTANT)
    Q_PROPERTY(QVariantList captures READ captures CONSTANT)
    Q_PROPERTY(int revision READ revision NOTIFY indexChanged)
    Q_PROPERTY(bool indexing READ indexing NOTIFY indexingChanged)

public:
    explicit Vault(QObject *parent = nullptr);

    QUrl root() const;
    QUrl suggestedRoot() const;
    QVariantList captures() const;
    int revision() const { return m_revision; }
    bool indexing() const { return m_scanning; }

    Q_INVOKABLE bool select(const QUrl &folder);
    Q_INVOKABLE void refresh();
    Q_INVOKABLE bool contains(const QUrl &file) const;
    Q_INVOKABLE QVariantList browse(const QString &directory) const;
    Q_INVOKABLE QVariantList search(const QString &query, bool fullText) const;
    Q_INVOKABLE QVariantList backlinks(const QUrl &file) const;
    Q_INVOKABLE QVariantMap follow(const QUrl &from, const QString &link) const;
    Q_INVOKABLE QVariantMap createNote(const QString &kind, const QVariantMap &values);
    Q_INVOKABLE static QString properties(const QString &markdown);
    static QString withoutProperties(const QString &markdown);

signals:
    void rootChanged();
    void indexChanged();
    void indexingChanged();

private:
    friend class OmawriteTest;

    struct Link {
        QString target;
        bool wiki;
    };

    struct Entry {
        QDateTime modified;
        qint64 size;
        QString content;
        QList<Link> links;
        bool note;
    };

    struct Index {
        QString root;
        QHash<QString, Entry> files;
        QStringList notes;
        QHash<QString, QStringList> children;
        QHash<QString, QStringList> names;
        QHash<QString, QStringList> incoming;
    };

    static std::shared_ptr<const Index> scan(const QString &root, const std::shared_ptr<const Index> &previous);
    static QList<Link> links(const QString &markdown);
    static QStringList resolve(const Index &index, const QString &from, const QString &target, bool wiki);
    static QVariantMap makeEntry(const QString &root, const QString &relative, bool folder = false);
    QVariantMap create(const QString &kind, const QVariantMap &values, const QDateTime &now);

    QString m_root;
    std::shared_ptr<const Index> m_index;
    QFutureWatcher<std::shared_ptr<const Index>> m_scan;
    QTimer m_refresh;
    bool m_scanning = false;
    bool m_refreshPending = false;
    int m_revision = 0;
};
