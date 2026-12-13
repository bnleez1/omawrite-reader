#include "vault.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QLocale>
#include <QRegularExpression>
#include <QSettings>
#include <QSet>
#include <QTemporaryFile>
#include <utility>
#include <QtConcurrentRun>
#include <algorithm>
#include <md4c.h>

namespace {
constexpr auto vaultSetting = "vaultFolder";
constexpr auto preferredVault = "/run/media/ben/MyData/Google Drive/W/Write";
const QString templateRoot = QStringLiteral("99_System/Templates/");
const QString journalRoot = QStringLiteral("05_Knowledge_Base/Journal/");
const QString dailyTemplate = QStringLiteral("teaching/Daily Note Template.md");

struct Capture {
    const char *id;
    QString (*label)();
    const char *directory;
    const char *fileName;
    const char *templateName;
    QStringList fields;
};

const QList<Capture> captureTypes = {
    {"material", [] { return Vault::tr("New Material"); }, "02_Creation/Active_Courses/Teaching_Materials",
     "{{VALUE:Material name}}", "teaching/New Material Template.md", {QStringLiteral("Material name")}},
    {"page", [] { return Vault::tr("New Page"); }, "02_Creation/Concepts_&_Themes/Pages",
     "{{VALUE:Page name}}", "teaching/New Page Template.md", {QStringLiteral("Page name")}},
    {"permanent", [] { return Vault::tr("New Permanent Note"); }, "05_Knowledge_Base/Permanent Notes",
     "{{VALUE:Note title}}", "teaching/New Permanent Note Template.md", {QStringLiteral("Note title")}},
    {"assignment", [] { return Vault::tr("New Assignment"); }, "02_Creation/Active_Courses",
     "{{VALUE:Assignment Title}}", "teaching/New Assignment Template.md", {QStringLiteral("Assignment Title")}},
    {"module", [] { return Vault::tr("New Weekly Module"); }, "02_Creation/Active_Courses",
     "Week {{VALUE:Week Number}} - {{VALUE:Module Title}}", "teaching/New Weekly Lesson Module Template.md",
     {QStringLiteral("Week Number"), QStringLiteral("Module Title")}},
    {"course", [] { return Vault::tr("New Course Hub"); }, "02_Creation/Active_Courses",
     "Course Hub - {{VALUE:Course Name}}", "teaching/Course Hub Template.md", {QStringLiteral("Course Name")}},
    {"substack", [] { return Vault::tr("New Substack Draft"); }, "03_Outputs/Substack",
     "{{VALUE:Post Title}}", "04_Substack_Draft.md", {QStringLiteral("Post Title")}},
};

bool isNote(const QString &path) {
    return path.endsWith(QStringLiteral(".md"), Qt::CaseInsensitive)
        || path.endsWith(QStringLiteral(".markdown"), Qt::CaseInsensitive);
}

bool isAttachment(const QString &path) {
    static const QStringList extensions = {QStringLiteral("pdf"), QStringLiteral("png"),
        QStringLiteral("jpg"), QStringLiteral("jpeg"), QStringLiteral("gif"), QStringLiteral("svg"),
        QStringLiteral("webp"), QStringLiteral("avif"), QStringLiteral("bmp")};
    return extensions.contains(QFileInfo(path).suffix().toLower());
}

bool within(const QString &root, const QString &path) {
    return !root.isEmpty() && (path == root || path.startsWith(root + QLatin1Char('/')));
}

QString directoryOf(const QString &path) {
    return path.section(QLatin1Char('/'), 0, -2);
}

QString stem(const QString &path) {
    const QFileInfo file(path);
    return isNote(path) ? file.completeBaseName() : file.fileName();
}

QString normalizeRelative(const QString &path) {
    const QString clean = QDir::cleanPath(path);
    if (clean == QLatin1String("..") || clean.startsWith(QLatin1String("../")) || QDir::isAbsolutePath(clean))
        return {};
    return clean;
}

bool skip(const QString &relative, const QFileInfo &info) {
    return info.isSymLink() || info.fileName().startsWith(QLatin1Char('.'))
        || info.fileName().contains(QLatin1String(".sync-conflict-"), Qt::CaseInsensitive)
        || relative == QLatin1String("99_System/OpenBrain");
}

QRegularExpressionMatch frontmatter(const QString &text) {
    static const QRegularExpression delimiters(
        QStringLiteral(R"(\A\x{FEFF}?---[ \t]*\r?\n(.*?)(?:^)(?:---|\.\.\.)[ \t]*(?:\r?\n|\z))"),
        QRegularExpression::MultilineOption | QRegularExpression::DotMatchesEverythingOption);
    return delimiters.match(text);
}

QString dateValue(const QDateTime &now, const QString &format) {
    if (format == QLatin1String("YYYYMMDDHHmm"))
        return now.toString(QStringLiteral("yyyyMMddHHmm"));
    if (format == QLatin1String("dddd, MMMM D, YYYY"))
        return QLocale(QLocale::English).toString(now.date(), QStringLiteral("dddd, MMMM d, yyyy"));
    return now.date().toString(Qt::ISODate);
}

QString expand(const QString &source, const QVariantMap &values, const QDateTime &now, const QString &title) {
    static const QRegularExpression tokens(QStringLiteral(
        R"token(\{\{\s*(?:VALUE:([^{}]+)|date(?::([^{}]+))?|(title))\s*\}\}|<%\s*(?:tp\.date\.now\("([^"]+)"\)|(tp\.file\.title))\s*%>)token"));
    QString result;
    qsizetype offset = 0;
    auto iterator = tokens.globalMatch(source);
    while (iterator.hasNext()) {
        const auto match = iterator.next();
        result += source.sliced(offset, match.capturedStart() - offset);
        if (match.capturedStart(1) >= 0)
            result += values.value(match.captured(1).trimmed()).toString();
        else if (match.capturedStart(3) >= 0 || match.capturedStart(5) >= 0)
            result += title;
        else
            result += dateValue(now, match.capturedStart(4) >= 0 ? match.captured(4) : match.captured(2));
        offset = match.capturedEnd();
    }
    return result + source.sliced(offset);
}

QVariantMap error(const QString &message) {
    return {{QStringLiteral("error"), message}};
}

QUrl fileUrl(const QString &root, const QString &path) {
    return QUrl::fromLocalFile(QDir(root).filePath(path));
}
}

Vault::Vault(QObject *parent) : QObject(parent) {
    m_refresh.setInterval(4000);
    connect(&m_refresh, &QTimer::timeout, this, &Vault::refresh);
    connect(&m_scan, &QFutureWatcherBase::finished, this, [this] {
        const auto next = m_scan.result();
        m_scanning = false;
        if (next && next != m_index && next->root == m_root) {
            m_index = next;
            ++m_revision;
            emit indexChanged();
        }
        emit indexingChanged();
        if (std::exchange(m_refreshPending, false))
            refresh();
    });
    const QString remembered = QSettings().value(QLatin1String(vaultSetting)).toString();
    if (!remembered.isEmpty())
        select(QUrl::fromLocalFile(remembered));
}

QUrl Vault::root() const {
    return m_root.isEmpty() ? QUrl() : QUrl::fromLocalFile(m_root);
}

QUrl Vault::suggestedRoot() const {
    const QString path = QString::fromLatin1(preferredVault);
    return QUrl::fromLocalFile(QDir(path).exists() ? path : QDir::homePath());
}

QVariantList Vault::captures() const {
    QVariantList result;
    for (const auto &capture : captureTypes) {
        result.append(QVariantMap{{QStringLiteral("id"), QString::fromLatin1(capture.id)},
            {QStringLiteral("label"), capture.label()}, {QStringLiteral("fields"), capture.fields}});
    }
    return result;
}

bool Vault::select(const QUrl &folder) {
    if (!folder.isLocalFile())
        return false;
    const QFileInfo info(folder.toLocalFile());
    const QString path = info.canonicalFilePath();
    if (!info.isDir() || !info.isReadable() || path.isEmpty() || path == QDir::rootPath())
        return false;
    if (path == m_root)
        return true;
    m_root = path;
    m_index.reset();
    QSettings().setValue(QLatin1String(vaultSetting), m_root);
    ++m_revision;
    emit rootChanged();
    emit indexChanged();
    m_refresh.start();
    refresh();
    return true;
}

void Vault::refresh() {
    if (m_root.isEmpty())
        return;
    // A finished worker whose signal has not been delivered still owns its result.
    if (m_scanning) {
        m_refreshPending = true;
        return;
    }
    m_scanning = true;
    m_scan.setFuture(QtConcurrent::run(&Vault::scan, m_root, m_index));
    emit indexingChanged();
}

bool Vault::contains(const QUrl &file) const {
    if (!file.isLocalFile())
        return false;
    const QFileInfo info(file.toLocalFile());
    const QString canonical = info.canonicalFilePath();
    return within(m_root, canonical.isEmpty() ? info.absoluteFilePath() : canonical);
}

QString Vault::properties(const QString &markdown) {
    return frontmatter(markdown).captured(1);
}

QString Vault::withoutProperties(const QString &markdown) {
    const auto match = frontmatter(markdown);
    return match.hasMatch() ? markdown.sliced(match.capturedEnd()) : markdown;
}

QList<Vault::Link> Vault::links(const QString &markdown) {
    QList<Link> result;
    const QByteArray bytes = withoutProperties(markdown).toUtf8();
    const MD_PARSER parser = {0, MD_DIALECT_GITHUB | MD_FLAG_WIKILINKS,
        [](MD_BLOCKTYPE, void *, void *) { return 0; },
        [](MD_BLOCKTYPE, void *, void *) { return 0; },
        [](MD_SPANTYPE type, void *detail, void *userdata) {
            auto &list = *static_cast<QList<Link> *>(userdata);
            if (type == MD_SPAN_A || type == MD_SPAN_WIKILINK) {
                const bool wiki = type == MD_SPAN_WIKILINK;
                const MD_ATTRIBUTE target = wiki ? static_cast<MD_SPAN_WIKILINK_DETAIL *>(detail)->target
                    : static_cast<MD_SPAN_A_DETAIL *>(detail)->href;
                list.append({QString::fromUtf8(target.text, target.size), wiki});
            }
            return 0;
        },
        [](MD_SPANTYPE, void *, void *) { return 0; },
        [](MD_TEXTTYPE, const MD_CHAR *, MD_SIZE, void *) { return 0; }, nullptr, nullptr};
    md_parse(bytes.constData(), static_cast<MD_SIZE>(bytes.size()), &parser, &result);
    return result;
}

std::shared_ptr<const Vault::Index> Vault::scan(const QString &root, const std::shared_ptr<const Index> &previous) {
    const QFileInfo rootInfo(root);
    if (!rootInfo.isDir() || rootInfo.canonicalFilePath() != root)
        return {};
    auto result = std::make_shared<Index>();
    result->root = root;
    QStringList directories = {QString()};
    bool filesChanged = !previous;
    while (!directories.isEmpty()) {
        const QString directory = directories.takeLast();
        const QFileInfoList files = QDir(QDir(root).filePath(directory)).entryInfoList(
            QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::Name | QDir::DirsFirst);
        for (const QFileInfo &info : files) {
            const QString relative = directory.isEmpty() ? info.fileName() : directory + QLatin1Char('/') + info.fileName();
            if (skip(relative, info))
                continue;
            if (info.isDir()) {
                result->children[directory].append(relative);
                result->children[relative];
                directories.append(relative);
                continue;
            }
            const bool note = isNote(relative);
            if (!note && !isAttachment(relative))
                continue;
            Entry entry{info.lastModified(), info.size(), {}, {}, note};
            const auto cached = previous ? previous->files.constFind(relative) : QHash<QString, Entry>::const_iterator{};
            const bool unchanged = previous && cached != previous->files.constEnd()
                && cached->modified == entry.modified && cached->size == entry.size;
            filesChanged |= !unchanged;
            if (note) {
                if (unchanged) {
                    entry = *cached;
                } else {
                    QFile file(info.absoluteFilePath());
                    if (file.open(QIODevice::ReadOnly)) {
                        entry.content = QString::fromUtf8(file.readAll());
                        entry.links = links(entry.content);
                    } else {
                        entry.modified = {};
                    }
                }
                result->notes.append(relative);
                result->children[directory].append(relative);
            }
            result->names[stem(relative).toCaseFolded()].append(relative);
            result->files.insert(relative, entry);
        }
    }
    if (!filesChanged && result->files.size() == previous->files.size() && result->children == previous->children)
        return previous;
    std::sort(result->notes.begin(), result->notes.end());
    for (const QString &from : std::as_const(result->notes)) {
        const auto entry = result->files.constFind(from);
        QSet<QString> targets;
        for (const Link &link : entry->links) {
            const auto matches = resolve(*result, from, link.target, link.wiki);
            if (matches.size() == 1 && matches.first() != from && isNote(matches.first()))
                targets.insert(matches.first());
        }
        for (const QString &to : std::as_const(targets))
            result->incoming[to].append(from);
    }
    return result;
}

QStringList Vault::resolve(const Index &index, const QString &from, const QString &target, bool wiki) {
    const QUrl url = wiki ? QUrl() : QUrl(target);
    if (!wiki && (!url.isRelative() || !url.authority().isEmpty()))
        return {};
    const QString path = wiki ? target.section(QLatin1Char('#'), 0, 0).trimmed() : url.path();
    if (path.isEmpty())
        return index.files.contains(from) ? QStringList{from} : QStringList{};
    const bool explicitRelative = path.startsWith(QLatin1String("./")) || path.startsWith(QLatin1String("../"));
    const bool fromRoot = path.startsWith(QLatin1Char('/'));
    const QString direct = normalizeRelative(fromRoot ? path.mid(1)
        : ((!wiki || explicitRelative) && !directoryOf(from).isEmpty()
            ? directoryOf(from) + QLatin1Char('/') + path : path));
    if (direct.isEmpty())
        return {};

    const auto exact = [&index](const QString &requested) -> QStringList {
        if (index.files.contains(requested))
            return {requested};
        for (const QString &extension : {QStringLiteral(".md"), QStringLiteral(".markdown")}) {
            if (index.files.contains(requested + extension))
                return {requested + extension};
        }
        return {};
    };
    if (!wiki || explicitRelative || fromRoot)
        return exact(direct);

    const QStringList byName = index.names.value(stem(direct).toCaseFolded());
    if (!direct.contains(QLatin1Char('/')))
        return byName;
    const QStringList rooted = exact(direct);
    if (!rooted.isEmpty())
        return rooted;
    QStringList partials;
    for (const QString &candidate : byName) {
        const QString candidateWithoutExtension = isNote(candidate)
            ? candidate.left(candidate.lastIndexOf(QLatin1Char('.'))) : candidate;
        if (candidate.endsWith(QLatin1Char('/') + direct, Qt::CaseInsensitive)
            || candidateWithoutExtension.endsWith(QLatin1Char('/') + direct, Qt::CaseInsensitive)) {
            partials.append(candidate);
        }
    }
    return partials;
}

QVariantMap Vault::makeEntry(const QString &root, const QString &relative, bool folder) {
    return {{QStringLiteral("path"), relative}, {QStringLiteral("name"), folder ? QFileInfo(relative).fileName() : stem(relative)},
        {QStringLiteral("url"), fileUrl(root, relative)}, {QStringLiteral("folder"), folder},
        {QStringLiteral("attachment"), !folder && !isNote(relative)}};
}

QVariantList Vault::browse(const QString &directory) const {
    QVariantList result;
    if (m_index) {
        for (const QString &path : m_index->children.value(directory))
            result.append(makeEntry(m_root, path, !m_index->files.contains(path)));
    }
    return result;
}

QVariantList Vault::search(const QString &query, bool fullText) const {
    QVariantList result;
    if (!m_index)
        return result;
    const QString needle = query.trimmed();
    constexpr qsizetype limit = 200;
    for (const QString &path : m_index->notes) {
        const auto entry = m_index->files.constFind(path);
        int position = -1;
        if (fullText && !needle.isEmpty())
            position = entry->content.indexOf(needle, 0, Qt::CaseInsensitive);
        if (!path.contains(needle, Qt::CaseInsensitive) && position < 0)
            continue;
        auto row = makeEntry(m_root, path);
        if (position >= 0)
            row.insert(QStringLiteral("preview"), entry->content.mid(qMax(0, position - 45), needle.size() + 90).simplified());
        result.append(row);
        if (result.size() >= limit)
            break;
    }
    return result;
}

QVariantList Vault::backlinks(const QUrl &file) const {
    QVariantList result;
    if (m_index && contains(file)) {
        const QString relative = QDir(m_root).relativeFilePath(file.toLocalFile());
        for (const QString &path : m_index->incoming.value(relative))
            result.append(makeEntry(m_root, path));
    }
    return result;
}

QVariantMap Vault::follow(const QUrl &from, const QString &link) const {
    const bool wiki = link.startsWith(QLatin1String("write-wiki:"));
    const QUrl url(link);
    if (!wiki && (url.scheme() == QLatin1String("https") || url.scheme() == QLatin1String("http")
                  || url.scheme() == QLatin1String("mailto"))) {
        return {{QStringLiteral("external"), url}};
    }
    if (!m_index || !contains(from))
        return error(tr("Open a note in the vault to follow this link."));
    const QString target = wiki ? QUrl::fromPercentEncoding(link.mid(11).toUtf8()) : link;
    const QString heading = wiki ? target.section(QLatin1Char('#'), 1) : url.fragment(QUrl::FullyDecoded);
    QStringList matches = resolve(*m_index, QDir(m_root).relativeFilePath(from.toLocalFile()), target, wiki);
    std::sort(matches.begin(), matches.end());
    QVariantList candidates;
    for (const QString &relative : std::as_const(matches)) {
        const auto destination = fileUrl(m_root, relative);
        const QFileInfo info(destination.toLocalFile());
        if (!info.isFile() || info.canonicalFilePath() != info.absoluteFilePath())
            continue;
        if (matches.size() == 1 && !isNote(relative))
            return {{QStringLiteral("external"), destination}};
        candidates.append(makeEntry(m_root, relative));
    }
    if (candidates.isEmpty())
        return error(tr("Linked file was not found in this vault."));
    return {{QStringLiteral("candidates"), candidates}, {QStringLiteral("heading"), heading}};
}

QVariantMap Vault::createNote(const QString &kind, const QVariantMap &values) {
    return create(kind, values, QDateTime::currentDateTime());
}

QVariantMap Vault::create(const QString &kind, const QVariantMap &values, const QDateTime &now) {
    if (m_root.isEmpty() || QFileInfo(m_root).canonicalFilePath() != m_root)
        return error(tr("Open a writable vault first."));
    QString destination;
    QString templateFile;
    if (kind == QLatin1String("daily")) {
        destination = journalRoot + now.toString(QStringLiteral("yyyy/yyyy-MM-dd")) + QStringLiteral(".md");
        templateFile = dailyTemplate;
    } else {
        const auto capture = std::find_if(captureTypes.begin(), captureTypes.end(), [&kind](const Capture &item) {
            return kind == QLatin1String(item.id);
        });
        if (capture == captureTypes.end())
            return error(tr("Unknown note template."));
        static const QRegularExpression unsafe(QStringLiteral(R"([\x00-\x1f/\\])"));
        for (const QString &field : capture->fields) {
            const QString value = values.value(field).toString().trimmed();
            if (value.isEmpty() || value == QLatin1String(".") || value == QLatin1String("..")
                || unsafe.match(value).hasMatch()) {
                return error(tr("Enter a valid value for %1.").arg(field));
            }
        }
        const QString name = expand(QString::fromLatin1(capture->fileName), values, now, {}).trimmed();
        if (name.startsWith(QLatin1Char('.')))
            return error(tr("The note name cannot begin with a dot."));
        destination = QString::fromLatin1(capture->directory) + QLatin1Char('/') + name + QStringLiteral(".md");
        templateFile = QString::fromLatin1(capture->templateName);
    }

    const QDir root(m_root);
    const auto url = fileUrl(m_root, destination);
    const QString path = url.toLocalFile();
    const QFileInfo existing(path);
    if (existing.isFile() && existing.canonicalFilePath() == path)
        return {{QStringLiteral("url"), url}};
    const auto templatePath = root.filePath(templateRoot + templateFile);
    QFile input(templatePath);
    if (QFileInfo(templatePath).canonicalFilePath() != templatePath || !input.open(QIODevice::ReadOnly))
        return error(tr("Template not available: %1").arg(templateFile));
    const QByteArray bytes = input.readAll();
    if (input.error() != QFileDevice::NoError)
        return error(tr("Could not read template: %1").arg(templateFile));
    const QByteArray rendered = expand(QString::fromUtf8(bytes), values, now, stem(destination)).toUtf8();

    QString parent = m_root;
    for (const QString &component : directoryOf(destination).split(QLatin1Char('/'), Qt::SkipEmptyParts)) {
        const QString child = QDir(parent).filePath(component);
        if (!QFileInfo::exists(child) && !QDir(parent).mkdir(component) && !QFileInfo(child).isDir())
            return error(tr("Could not create the note folder."));
        if (!QFileInfo(child).isDir() || QFileInfo(child).canonicalFilePath() != child)
            return error(tr("The note folder must be inside the vault."));
        parent = child;
    }

    QTemporaryFile output(QDir(parent).filePath(QStringLiteral(".write-note-XXXXXX")));
    if (!output.open())
        return error(tr("Could not create %1.").arg(destination));
    if (output.write(rendered) != rendered.size() || !output.flush())
        return error(tr("Could not save %1.").arg(destination));
    output.close();
    if (!output.rename(path)) {
        const QFileInfo appeared(path);
        if (appeared.isFile() && appeared.canonicalFilePath() == path)
            return {{QStringLiteral("url"), url}};
        return error(tr("Could not save %1.").arg(destination));
    }
    output.setAutoRemove(false);
    refresh();
    return {{QStringLiteral("url"), url}};
}
