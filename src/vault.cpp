#include "vault.h"

#include "backend.h"

#include <QCollator>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQuickTextDocument>
#include <QRegularExpression>
#include <QSet>
#include <QSettings>
#include <QStringDecoder>
#include <QTextBlock>
#include <QTextDocument>
#include <QUrl>
#include <QtConcurrent>

#include <algorithm>
#include <functional>

namespace {

const QString rootSetting = QStringLiteral("vault/root");

QString bookmarkGroup(const QString &root) {
    return QStringLiteral("vaultBookmarks/") + QString::fromLatin1(QUrl::toPercentEncoding(root));
}

QString recentFilesGroup(const QString &root) {
    return QStringLiteral("vaultRecentFiles/") + QString::fromLatin1(QUrl::toPercentEncoding(root));
}

bool isBookmarkable(const QString &path) {
    return path.endsWith(QLatin1String(".md"), Qt::CaseInsensitive)
        || path.endsWith(QLatin1String(".markdown"), Qt::CaseInsensitive)
        || path.endsWith(QLatin1String(".txt"), Qt::CaseInsensitive)
        || path.endsWith(QLatin1String(".pdf"), Qt::CaseInsensitive);
}

// The kinds of file Obsidian lists besides notes.
bool listedAttachment(const QString &suffix) {
    static const QSet<QString> kinds = {
        QStringLiteral("pdf"), QStringLiteral("png"), QStringLiteral("jpg"),
        QStringLiteral("jpeg"), QStringLiteral("gif"), QStringLiteral("webp"),
        QStringLiteral("svg"), QStringLiteral("bmp"), QStringLiteral("avif"),
        QStringLiteral("mp3"), QStringLiteral("m4a"), QStringLiteral("wav"),
        QStringLiteral("ogg"), QStringLiteral("flac"), QStringLiteral("mp4"),
        QStringLiteral("webm"), QStringLiteral("mov"), QStringLiteral("canvas"),
        QStringLiteral("base")};
    return kinds.contains(suffix);
}

QString parentRel(const QString &rel) {
    const int slash = rel.lastIndexOf(QLatin1Char('/'));
    return slash < 0 ? QString() : rel.left(slash);
}

QString stripMd(const QString &path) {
    return path.endsWith(QLatin1String(".md"), Qt::CaseInsensitive) ? path.chopped(3) : path;
}

QString displayName(const QString &rel, bool markdown) {
    const QString file = rel.mid(rel.lastIndexOf(QLatin1Char('/')) + 1);
    return markdown ? stripMd(file) : file;
}

QString readText(const QString &path) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    QByteArray raw = file.readAll();
    if (raw.startsWith("\xEF\xBB\xBF"))
        raw.remove(0, 3);
    raw.replace("\r", "");
    QStringDecoder decoder(QStringDecoder::Utf8, QStringConverter::Flag::Stateless);
    return decoder.decode(raw);
}

// Splits text into lines with the offset each starts at.
struct Line {
    int start;
    QString text;
};

QList<Line> splitLines(const QString &text) {
    QList<Line> lines;
    int start = 0;
    while (start <= text.size()) {
        int end = text.indexOf(QLatin1Char('\n'), start);
        if (end < 0)
            end = text.size();
        lines.append({start, text.mid(start, end - start)});
        start = end + 1;
    }
    return lines;
}

bool fenceLine(const QString &line) {
    const QString trimmed = line.trimmed();
    return trimmed.startsWith(QLatin1String("```")) || trimmed.startsWith(QLatin1String("~~~"));
}

const QRegularExpression &wikilinkPattern() {
    static const QRegularExpression pattern(QStringLiteral("(!?)\\[\\[([^\\[\\]\\n]+?)\\]\\]"));
    return pattern;
}

// The note part of a link's inside: less |alias, #heading and ^block.
QString linkTarget(const QString &inside) {
    QString target = inside.section(QLatin1Char('|'), 0, 0);
    const int hash = target.indexOf(QLatin1Char('#'));
    if (hash >= 0)
        target.truncate(hash);
    const int caret = target.indexOf(QLatin1Char('^'));
    if (caret >= 0)
        target.truncate(caret);
    return target.trimmed();
}

QString snippet(const QString &line, int at, int length) {
    const int from = qMax(0, at - 50);
    const int to = qMin(int(line.size()), at + length + 70);
    QString text = line.mid(from, to - from).trimmed();
    if (from > 0)
        text.prepend(QStringLiteral("…"));
    if (to < line.size())
        text.append(QStringLiteral("…"));
    return text;
}

QString sanitizedName(QString name) {
    static const QRegularExpression forbidden(QStringLiteral("[\\\\/:*?\"<>|#^\\[\\]]"));
    name.replace(forbidden, QStringLiteral(" "));
    name = name.simplified();
    if (name.endsWith(QLatin1String(".md"), Qt::CaseInsensitive))
        name.chop(3);
    return name;
}

QString cleanHeading(QString text) {
    static const QRegularExpression wikilink(QStringLiteral("\\[\\[([^\\]|]*\\|)?([^\\]]*)\\]\\]"));
    text.replace(wikilink, QStringLiteral("\\2"));
    static const QRegularExpression mdlink(QStringLiteral("\\[([^\\]]*)\\]\\([^)]*\\)"));
    text.replace(mdlink, QStringLiteral("\\1"));
    for (const char *marker : {"**", "__", "~~", "==", "`"})
        text.remove(QLatin1String(marker));
    return text.trimmed();
}

QList<Vault::Task> extractTasks(const QString &text) {
    static const QRegularExpression checkbox(QStringLiteral(
        R"(^[ \t]*(?:[-+*]|[0-9]{1,9}[.)])[ \t]+\[([ xX])\](?:[ \t]+(.*))?$)"));
    static const QRegularExpression dueDate(QStringLiteral(R"(\s*📅\s*(\d{4}-\d{2}-\d{2})\b)"));
    const int frontmatter = Vault::frontmatterLength(text);
    QList<Vault::Task> tasks;
    bool inFence = false;
    for (const Line &line : splitLines(text)) {
        if (line.start < frontmatter)
            continue;
        if (fenceLine(line.text)) {
            inFence = !inFence;
            continue;
        }
        const auto match = checkbox.match(line.text);
        if (inFence || !match.hasMatch())
            continue;
        QString label = match.captured(2).trimmed();
        const auto dateMatch = dueDate.match(label);
        const QDate date = QDate::fromString(dateMatch.captured(1), Qt::ISODate);
        if (date.isValid())
            label.remove(dateMatch.capturedStart(), dateMatch.capturedLength());
        tasks.append({line.text, label.trimmed(), date, line.start, int(match.capturedStart(1)),
                      match.captured(1) != QLatin1String(" ")});
    }
    return tasks;
}

struct DailyNotes {
    QString folder;
    QString format = QStringLiteral("yyyy-MM-dd");
};

DailyNotes readDailyNotes(const QString &root) {
    DailyNotes result;
    QFile file(QDir(root).filePath(QStringLiteral(".obsidian/daily-notes.json")));
    if (!file.open(QIODevice::ReadOnly))
        return result;
    const auto settings = QJsonDocument::fromJson(file.readAll()).object();
    const QString folder = settings.value(QStringLiteral("folder")).toString();
    const auto parts = folder.split(QLatin1Char('/'), Qt::SkipEmptyParts);
    if (!QDir::isAbsolutePath(folder) && std::none_of(parts.begin(), parts.end(),
            [](const QString &part) { return part.startsWith(QLatin1Char('.')); }))
        result.folder = folder;
    QString format = settings.value(QStringLiteral("format")).toString();
    static const QRegularExpression supported(QStringLiteral(R"(^(?:YYYY|YY|MMMM|MMM|MM|M|DD|D|dddd|ddd|[-_ .])+$)"));
    if (format.contains(QLatin1String("YYYY")) && format.contains(QLatin1Char('M'))
        && format.contains(QLatin1Char('D')) && supported.match(format).hasMatch()) {
        format.replace(QLatin1String("Y"), QLatin1String("y")).replace(QLatin1String("D"), QLatin1String("d"));
        result.format = format;
    }
    return result;
}

QString dailyPath(const QString &root, const DailyNotes &settings, const QDate &date) {
    if (root.isEmpty() || !date.isValid())
        return {};
    const QString folder = QDir(root).absoluteFilePath(settings.folder);
    const QString path = QDir::cleanPath(QDir(folder).filePath(date.toString(settings.format) + QStringLiteral(".md")));
    const QString canonicalRoot = QFileInfo(root).canonicalFilePath();
    // Check the closest existing ancestor so a symlink cannot redirect
    // creation outside the vault when the note or folder is still missing.
    QFileInfo existing(path);
    while (!existing.exists() && !existing.isSymLink())
        existing = QFileInfo(existing.absolutePath());
    const QString canonical = existing.canonicalFilePath();
    if (canonicalRoot.isEmpty() || canonical.isEmpty()
        || (canonical != canonicalRoot && !canonical.startsWith(canonicalRoot + QLatin1Char('/'))))
        return {};
    return path;
}

} // namespace

Vault::Vault(QObject *parent)
    : QObject(parent), m_index(QSharedPointer<const Index>::create()) {
    m_rescanTimer.setSingleShot(true);
    m_rescanTimer.setInterval(700);
    connect(&m_rescanTimer, &QTimer::timeout, this, &Vault::startScan);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this,
            [this]() { m_rescanTimer.start(); });
    connect(&m_scanWatcher, &QFutureWatcher<Index>::finished, this, &Vault::finishScan);
    connect(this, &Vault::indexChanged, this, &Vault::bookmarksChanged);
    connect(this, &Vault::indexChanged, this, &Vault::recentFilesChanged);
}

Vault::~Vault() {
    m_scanWatcher.waitForFinished();
}

QString Vault::name() const {
    return m_root.isEmpty() ? QString() : QFileInfo(m_root).fileName();
}

int Vault::noteCount() const {
    int count = 0;
    for (const Note &note : m_index->notes)
        count += note.markdown ? 1 : 0;
    return count;
}

void Vault::setRoot(const QString &path) {
    const QString cleaned = path.isEmpty() ? QString()
                                           : QDir::cleanPath(QFileInfo(path).absoluteFilePath());
    if (!cleaned.isEmpty() && !QFileInfo(cleaned).isDir()) {
        emit statusMessage(tr("%1 is not a folder.").arg(QFileInfo(cleaned).fileName()));
        return;
    }
    if (cleaned == m_root)
        return;
    m_root = cleaned;
    m_index = QSharedPointer<const Index>::create();
    if (!m_watcher.directories().isEmpty())
        m_watcher.removePaths(m_watcher.directories());
    QSettings().setValue(rootSetting, m_root);
    ++m_revision;
    emit rootChanged();
    emit indexChanged();
    if (!m_root.isEmpty())
        startScan();
}

void Vault::close() {
    setRoot(QString());
}

QString Vault::vaultForFile(const QString &path) const {
    QDir dir = QFileInfo(path).absoluteDir();
    do {
        if (QFileInfo(dir.filePath(QStringLiteral(".obsidian"))).isDir())
            return dir.absolutePath();
    } while (dir.cdUp());
    return {};
}

void Vault::rescan() {
    if (!m_root.isEmpty())
        m_rescanTimer.start(m_rescanTimer.isActive() ? m_rescanTimer.remainingTime() : 150);
}

void Vault::startScan() {
    if (m_root.isEmpty())
        return;
    if (m_scanWatcher.isRunning()) {
        m_rescanPending = true;
        return;
    }
    m_scanRoot = m_root;
    if (!m_indexing) {
        m_indexing = true;
        emit indexingChanged();
    }
    const QString root = m_root;
    const QSharedPointer<const Index> previous = m_index;
    m_scanWatcher.setFuture(QtConcurrent::run([root, previous]() {
        return Vault::scan(root, *previous);
    }));
}

void Vault::finishScan() {
    const bool current = m_scanRoot == m_root;
    if (current) {
        m_index = QSharedPointer<const Index>::create(m_scanWatcher.result());
        watchFolders();
        ++m_revision;
        emit indexChanged();
    }
    if (m_rescanPending || !current) {
        m_rescanPending = false;
        startScan();
        return;
    }
    m_indexing = false;
    emit indexingChanged();
}

void Vault::watchFolders() {
    QStringList wanted{m_root};
    for (const QString &folder : m_index->folders)
        wanted << m_root + QLatin1Char('/') + folder;
    const QStringList watched = m_watcher.directories();
    const QSet<QString> wantedSet(wanted.begin(), wanted.end());
    const QSet<QString> watchedSet(watched.begin(), watched.end());
    const QStringList stale = QSet<QString>(watchedSet).subtract(wantedSet).values();
    const QStringList fresh = QSet<QString>(wantedSet).subtract(watchedSet).values();
    if (!stale.isEmpty())
        m_watcher.removePaths(stale);
    if (!fresh.isEmpty())
        m_watcher.addPaths(fresh);
}

Vault::Index Vault::scan(const QString &root, const Index &previous) {
    Index index;
    const QDir rootDir(root);
    // Hidden entries (.obsidian, .trash, .git) are left out, as Obsidian does.
    QDirIterator it(root, QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot,
                    QDirIterator::Subdirectories);
    while (it.hasNext()) {
        it.next();
        const QFileInfo info = it.fileInfo();
        const QString rel = rootDir.relativeFilePath(info.absoluteFilePath());
        if (rel.startsWith(QLatin1Char('.')) || rel.contains(QLatin1String("/.")))
            continue;
        if (info.isDir()) {
            index.folders << rel;
            index.children[parentRel(rel)] << rel;
            continue;
        }
        const QString suffix = info.suffix().toLower();
        const bool markdown = suffix == QLatin1String("md");
        if (!markdown && !listedAttachment(suffix))
            continue;

        Note note;
        const auto known = previous.notes.constFind(rel);
        if (known != previous.notes.constEnd()
            && known->modified == info.lastModified().toMSecsSinceEpoch()
            && known->size == info.size()) {
            note = *known;
        } else {
            note.rel = rel;
            note.markdown = markdown;
            note.name = displayName(rel, markdown);
            note.modified = info.lastModified().toMSecsSinceEpoch();
            note.size = info.size();
            if (markdown) {
                note.text = readText(info.absoluteFilePath());
                note.words = Backend::countWords(note.text.mid(frontmatterLength(note.text)));
                note.links = extractLinks(note.text);
                note.tasks = extractTasks(note.text);
            }
        }
        index.notes.insert(rel, note);
        index.children[parentRel(rel)] << rel;
        index.byName[note.name.toLower()] << rel;
        index.byPath.insert((markdown ? stripMd(rel) : rel).toLower(), rel);
    }

    std::sort(index.folders.begin(), index.folders.end());
    QCollator collator;
    collator.setNumericMode(true);
    collator.setCaseSensitivity(Qt::CaseInsensitive);
    const QSet<QString> folderSet(index.folders.begin(), index.folders.end());
    for (auto it = index.children.begin(); it != index.children.end(); ++it) {
        std::sort(it->begin(), it->end(), [&](const QString &a, const QString &b) {
            const bool aDir = folderSet.contains(a);
            const bool bDir = folderSet.contains(b);
            if (aDir != bDir)
                return aDir;
            const auto aNote = index.notes.constFind(a);
            const auto bNote = index.notes.constFind(b);
            const QString aName = aNote != index.notes.constEnd() ? aNote->name : a.section('/', -1);
            const QString bName = bNote != index.notes.constEnd() ? bNote->name : b.section('/', -1);
            return collator.compare(aName, bName) < 0;
        });
    }

    for (const Note &note : std::as_const(index.notes)) {
        if (!note.markdown)
            continue;
        for (QString folder = parentRel(note.rel);; folder = parentRel(folder)) {
            index.folderWords[folder] += note.words;
            if (folder.isEmpty())
                break;
        }
        QSet<QString> seen;
        for (const Link &link : note.links) {
            const QString target = resolveIn(index, link.target, note.rel);
            if (!target.isEmpty() && target != note.rel && !seen.contains(target)) {
                seen.insert(target);
                index.backlinks[target] << note.rel;
            }
        }
    }
    for (auto it = index.backlinks.begin(); it != index.backlinks.end(); ++it)
        std::sort(it->begin(), it->end());
    return index;
}

int Vault::frontmatterLength(const QString &text) {
    if (!text.startsWith(QLatin1String("---")))
        return 0;
    int lineEnd = text.indexOf(QLatin1Char('\n'));
    if (lineEnd < 0 || text.left(lineEnd).trimmed() != QLatin1String("---"))
        return 0;
    int start = lineEnd + 1;
    while (start <= text.size()) {
        int end = text.indexOf(QLatin1Char('\n'), start);
        if (end < 0)
            end = text.size();
        const QString line = text.mid(start, end - start).trimmed();
        if (line == QLatin1String("---") || line == QLatin1String("..."))
            return qMin(int(text.size()), end + 1);
        start = end + 1;
    }
    return 0;
}

QList<Vault::Link> Vault::extractLinks(const QString &text) {
    QList<Link> links;
    static const QRegularExpression inlineCode(QStringLiteral("`[^`\\n]*`"));
    static const QRegularExpression markdownLink(
        QStringLiteral("(!?)\\[[^\\]\\n]*\\]\\((?:<([^>\\n]+)>|((?:[^()\\s]|\\([^()\\s]*\\))+))(?:\\s+\"[^\"]*\")?\\)"));
    bool inFence = false;
    for (const Line &line : splitLines(text)) {
        if (fenceLine(line.text)) {
            inFence = !inFence;
            continue;
        }
        if (inFence || (!line.text.contains(QLatin1Char('[')) ))
            continue;
        QString prose = line.text;
        prose.replace(inlineCode, QStringLiteral(" "));
        QRegularExpressionMatchIterator wiki = wikilinkPattern().globalMatch(prose);
        while (wiki.hasNext()) {
            const QRegularExpressionMatch match = wiki.next();
            links.append({linkTarget(match.captured(2)), !match.captured(1).isEmpty()});
        }
        QRegularExpressionMatchIterator md = markdownLink.globalMatch(prose);
        while (md.hasNext()) {
            const QRegularExpressionMatch match = md.next();
            const QString raw = match.capturedStart(2) >= 0 ? match.captured(2) : match.captured(3);
            const QString destination = QUrl::fromPercentEncoding(raw.toUtf8());
            if (destination.contains(QLatin1String("://")) || destination.startsWith(QLatin1Char('#'))
                || destination.startsWith(QLatin1String("mailto:")))
                continue;
            links.append({linkTarget(destination), !match.captured(1).isEmpty()});
        }
    }
    return links;
}

QString Vault::resolveIn(const Index &index, const QString &target, const QString &fromRel) {
    // A relative path first means what it says from the linking note's folder.
    if (target.startsWith(QLatin1String("./")) || target.startsWith(QLatin1String("../"))) {
        const QString joined = QDir::cleanPath(parentRel(fromRel) + QLatin1Char('/') + target.trimmed());
        if (!joined.startsWith(QLatin1String(".."))) {
            const QString key = joined.toLower();
            const QString found = index.byPath.value(stripMd(key), index.byPath.value(key));
            if (!found.isEmpty())
                return found;
        }
    }
    QString wanted = target.trimmed();
    while (wanted.startsWith(QLatin1String("./")) || wanted.startsWith(QLatin1String("../")))
        wanted = wanted.mid(wanted.indexOf(QLatin1Char('/')) + 1);
    if (wanted.startsWith(QLatin1Char('/')))
        wanted = wanted.mid(1);
    if (wanted.isEmpty())
        return fromRel;
    const QString lower = wanted.toLower();
    const QString stem = stripMd(lower);
    const QString fromFolder = parentRel(fromRel).toLower();

    QStringList candidates;
    if (!stem.contains(QLatin1Char('/'))) {
        candidates = index.byName.value(stem);
        // A note named for its own extension wins; an attachment is named whole.
        QStringList notes;
        for (const QString &rel : std::as_const(candidates))
            if (index.notes.value(rel).markdown)
                notes << rel;
        if (!notes.isEmpty())
            candidates = notes;
        else if (candidates.isEmpty())
            candidates = index.byName.value(lower);
    } else {
        // A path names one note from the vault's top, or ends the path of one.
        for (const QString &want : {stem, lower}) {
            const QString exact = index.byPath.value(want);
            if (!exact.isEmpty())
                return exact;
        }
        const QString last = stem.section(QLatin1Char('/'), -1);
        for (const QString &key : {last, lower.section(QLatin1Char('/'), -1)}) {
            for (const QString &rel : index.byName.value(key)) {
                const QString path = index.notes.value(rel).markdown ? stripMd(rel).toLower() : rel.toLower();
                if (path.endsWith(QLatin1Char('/') + stem) || path.endsWith(QLatin1Char('/') + lower))
                    candidates << rel;
            }
            if (!candidates.isEmpty())
                break;
        }
        // A path that no longer holds the note (the folders were moved since)
        // still finds it by name.
        if (candidates.isEmpty())
            candidates = index.byName.value(last);
        if (candidates.isEmpty())
            candidates = index.byName.value(lower.section(QLatin1Char('/'), -1));
    }
    if (candidates.isEmpty())
        return {};
    std::sort(candidates.begin(), candidates.end(), [&](const QString &a, const QString &b) {
        const bool aHere = parentRel(a).toLower() == fromFolder;
        const bool bHere = parentRel(b).toLower() == fromFolder;
        if (aHere != bHere)
            return aHere;
        if (a.size() != b.size())
            return a.size() < b.size();
        return a < b;
    });
    return candidates.constFirst();
}

QString Vault::absolutePath(const QString &rel) const {
    if (m_root.isEmpty())
        return {};
    return rel.isEmpty() ? m_root : m_root + QLatin1Char('/') + rel;
}

QString Vault::relativePath(const QString &absolute) const {
    if (!contains(absolute))
        return {};
    return QDir(m_root).relativeFilePath(QDir::cleanPath(absolute));
}

bool Vault::contains(const QString &absolute) const {
    return !m_root.isEmpty() && QDir::cleanPath(absolute).startsWith(m_root + QLatin1Char('/'));
}

QVariantMap Vault::noteRow(const Note &note) const {
    return {{QStringLiteral("path"), note.rel},
            {QStringLiteral("absolute"), absolutePath(note.rel)},
            {QStringLiteral("name"), note.name},
            {QStringLiteral("folder"), parentRel(note.rel)},
            {QStringLiteral("words"), note.words},
            {QStringLiteral("markdown"), note.markdown}};
}

QVariantList Vault::treeRows(const QStringList &expanded) const {
    QVariantList rows;
    const QSet<QString> open(expanded.begin(), expanded.end());
    const QSet<QString> folders(m_index->folders.begin(), m_index->folders.end());
    std::function<void(const QString &, int)> walk = [&](const QString &folder, int depth) {
        for (const QString &rel : m_index->children.value(folder)) {
            if (folders.contains(rel)) {
                const bool isOpen = open.contains(rel);
                rows.append(QVariantMap{{QStringLiteral("path"), rel},
                                        {QStringLiteral("name"), rel.section('/', -1)},
                                        {QStringLiteral("depth"), depth},
                                        {QStringLiteral("folder"), true},
                                        {QStringLiteral("expanded"), isOpen},
                                        {QStringLiteral("words"), m_index->folderWords.value(rel)}});
                if (isOpen)
                    walk(rel, depth + 1);
            } else {
                QVariantMap row = noteRow(m_index->notes.value(rel));
                row.insert(QStringLiteral("depth"), depth);
                row.insert(QStringLiteral("folder"), false);
                rows.append(row);
            }
        }
    };
    walk(QString(), 0);
    return rows;
}

QStringList Vault::folders() const {
    return m_index->folders;
}

QStringList Vault::ancestors(const QString &rel) const {
    QStringList folders;
    for (QString folder = parentRel(rel); !folder.isEmpty(); folder = parentRel(folder))
        folders.prepend(folder);
    return folders;
}

int Vault::fuzzyScore(const QString &candidate, const QString &query) {
    if (query.isEmpty())
        return 0;
    const QString text = candidate.toLower();
    const QString wanted = query.toLower();
    if (text == wanted)
        return 1000;
    int score = text.startsWith(wanted) ? 300 : (text.contains(wanted) ? 150 : 0);
    int position = 0;
    int previous = -2;
    for (const QChar c : wanted) {
        if (c.isSpace())
            continue;
        const int found = text.indexOf(c, position);
        if (found < 0)
            return -1;
        score += 10;
        if (found == previous + 1)
            score += 15;
        if (found == 0 || !text.at(found - 1).isLetterOrNumber())
            score += 20;
        score -= qMin(10, found - position);
        previous = found;
        position = found + 1;
    }
    return score - text.size() / 4;
}

QVariantList Vault::quickSwitch(const QString &query, int limit) const {
    struct Scored {
        int score;
        const Note *note;
    };
    QList<Scored> scored;
    const QString wanted = query.trimmed();
    for (const Note &note : m_index->notes) {
        int score;
        if (wanted.isEmpty()) {
            if (!note.markdown)
                continue;
            score = 0;
        } else {
            score = fuzzyScore(note.name, wanted);
            const int pathScore = fuzzyScore(stripMd(note.rel), wanted);
            if (pathScore >= 0)
                score = qMax(score, pathScore - 40);
            if (score < 0)
                continue;
            if (!note.markdown)
                score -= 25;
        }
        scored.append({score, &note});
    }
    std::sort(scored.begin(), scored.end(), [&](const Scored &a, const Scored &b) {
        if (wanted.isEmpty())
            return a.note->modified > b.note->modified;
        if (a.score != b.score)
            return a.score > b.score;
        return a.note->rel < b.note->rel;
    });
    QVariantList rows;
    for (const Scored &item : std::as_const(scored)) {
        if (rows.size() >= limit)
            break;
        rows.append(noteRow(*item.note));
    }
    return rows;
}

QVariantList Vault::linkCompletions(const QString &query, int limit) const {
    const QVariantList matches = quickSwitch(query, limit);
    QVariantList rows;
    for (QVariant row : matches) {
        QVariantMap map = row.toMap();
        const QString name = map.value(QStringLiteral("name")).toString();
        const bool markdown = map.value(QStringLiteral("markdown")).toBool();
        const QString rel = map.value(QStringLiteral("path")).toString();
        const bool unique = m_index->byName.value(name.toLower()).size() <= 1;
        map.insert(QStringLiteral("insert"), unique ? name : (markdown ? stripMd(rel) : rel));
        rows.append(map);
    }
    return rows;
}

QVariantList Vault::search(const QString &query, int limit) const {
    QStringList terms;
    static const QRegularExpression termPattern(QStringLiteral("\"([^\"]+)\"|(\\S+)"));
    QRegularExpressionMatchIterator it = termPattern.globalMatch(query);
    while (it.hasNext()) {
        const QRegularExpressionMatch match = it.next();
        terms << (match.capturedStart(1) >= 0 ? match.captured(1) : match.captured(2));
    }
    if (terms.isEmpty())
        return {};

    struct Hit {
        const Note *note;
        bool nameMatch;
        int count;
    };
    QList<Hit> hits;
    for (const Note &note : m_index->notes) {
        if (!note.markdown)
            continue;
        bool all = true;
        bool nameMatch = true;
        for (const QString &term : std::as_const(terms)) {
            const bool inName = note.name.contains(term, Qt::CaseInsensitive);
            nameMatch = nameMatch && inName;
            if (!inName && !note.text.contains(term, Qt::CaseInsensitive)) {
                all = false;
                break;
            }
        }
        if (all)
            hits.append({&note, nameMatch, int(note.text.count(terms.constFirst(), Qt::CaseInsensitive))});
    }
    std::sort(hits.begin(), hits.end(), [](const Hit &a, const Hit &b) {
        if (a.nameMatch != b.nameMatch)
            return a.nameMatch;
        if (a.count != b.count)
            return a.count > b.count;
        return a.note->rel < b.note->rel;
    });

    QVariantList rows;
    for (const Hit &hit : std::as_const(hits)) {
        if (rows.size() >= limit)
            break;
        QVariantMap row = noteRow(*hit.note);
        QVariantList snippets;
        int lineNumber = 0;
        for (const Line &line : splitLines(hit.note->text)) {
            ++lineNumber;
            if (snippets.size() >= 3)
                break;
            for (const QString &term : std::as_const(terms)) {
                const int at = line.text.indexOf(term, 0, Qt::CaseInsensitive);
                if (at < 0)
                    continue;
                snippets.append(QVariantMap{{QStringLiteral("line"), lineNumber},
                                            {QStringLiteral("text"), snippet(line.text, at, term.size())},
                                            {QStringLiteral("position"), line.start + at},
                                            {QStringLiteral("length"), int(term.size())}});
                break;
            }
        }
        row.insert(QStringLiteral("count"), hit.count);
        row.insert(QStringLiteral("snippets"), snippets);
        rows.append(row);
    }
    return rows;
}

QString Vault::resolve(const QString &target, const QString &fromAbsolute) const {
    const QString rel = resolveIn(*m_index, linkTarget(target), relativePath(fromAbsolute));
    return rel.isEmpty() ? QString() : absolutePath(rel);
}

QVariantList Vault::backlinks(const QString &absolute) const {
    const QString rel = relativePath(absolute);
    if (rel.isEmpty())
        return {};
    QVariantList rows;
    QStringList sources = m_index->backlinks.value(rel);
    std::sort(sources.begin(), sources.end());
    for (const QString &source : std::as_const(sources)) {
        const Note note = m_index->notes.value(source);
        QVariantMap row = noteRow(note);
        QVariantList snippets;
        int lineNumber = 0;
        for (const Line &line : splitLines(note.text)) {
            ++lineNumber;
            if (snippets.size() >= 3)
                break;
            QRegularExpressionMatchIterator wiki = wikilinkPattern().globalMatch(line.text);
            while (wiki.hasNext()) {
                const QRegularExpressionMatch match = wiki.next();
                if (resolveIn(*m_index, linkTarget(match.captured(2)), source) == rel) {
                    snippets.append(QVariantMap{
                        {QStringLiteral("line"), lineNumber},
                        {QStringLiteral("text"), snippet(line.text, int(match.capturedStart()),
                                                         int(match.capturedLength()))},
                        {QStringLiteral("position"), line.start + int(match.capturedStart())},
                        {QStringLiteral("length"), int(match.capturedLength())}});
                    break;
                }
            }
        }
        row.insert(QStringLiteral("snippets"), snippets);
        rows.append(row);
    }
    return rows;
}

int Vault::backlinkCount(const QString &absolute) const {
    const QString rel = relativePath(absolute);
    return rel.isEmpty() ? 0 : int(m_index->backlinks.value(rel).size());
}

QVariantList Vault::outgoingLinks(const QString &text, const QString &fromAbsolute) const {
    QVariantList rows;
    QSet<QString> seen;
    const QString fromRel = relativePath(fromAbsolute);
    for (const Link &link : extractLinks(text)) {
        if (link.target.isEmpty() || seen.contains(link.target.toLower()))
            continue;
        seen.insert(link.target.toLower());
        const QString rel = m_root.isEmpty() ? QString() : resolveIn(*m_index, link.target, fromRel);
        rows.append(QVariantMap{{QStringLiteral("target"), link.target},
                                {QStringLiteral("absolute"), rel.isEmpty() ? QString() : absolutePath(rel)},
                                {QStringLiteral("exists"), !rel.isEmpty()},
                                {QStringLiteral("embed"), link.embed}});
    }
    return rows;
}

QString Vault::newNotePath(const QString &requestedName, const QString &fromAbsolute) const {
    if (m_root.isEmpty())
        return {};
    QString folder = m_root;
    QFile settings(m_root + QStringLiteral("/.obsidian/app.json"));
    if (settings.open(QIODevice::ReadOnly)) {
        const QJsonObject app = QJsonDocument::fromJson(settings.readAll()).object();
        const QString location = app.value(QStringLiteral("newFileLocation")).toString();
        if (location == QLatin1String("current") && contains(fromAbsolute))
            folder = QFileInfo(fromAbsolute).absolutePath();
        else if (location == QLatin1String("folder")) {
            const QString configured = app.value(QStringLiteral("newFileFolderPath")).toString();
            if (!configured.isEmpty())
                folder = QDir::cleanPath(m_root + QLatin1Char('/') + configured);
        }
    }
    QString name = sanitizedName(requestedName);
    if (name.contains(QLatin1Char('/')))
        name = name.section(QLatin1Char('/'), -1);
    if (name.isEmpty())
        name = tr("Untitled");
    QString path = folder + QLatin1Char('/') + name + QStringLiteral(".md");
    for (int n = 1; QFileInfo::exists(path); ++n)
        path = folder + QLatin1Char('/') + name + QStringLiteral(" %1.md").arg(n);
    return path;
}

QString Vault::notePathIn(const QString &folderRel, const QString &requestedName) const {
    if (m_root.isEmpty())
        return {};
    QString name = sanitizedName(requestedName);
    if (name.isEmpty())
        name = tr("Untitled");
    const QString folder = absolutePath(folderRel);
    QString path = folder + QLatin1Char('/') + name + QStringLiteral(".md");
    for (int n = 1; QFileInfo::exists(path); ++n)
        path = folder + QLatin1Char('/') + name + QStringLiteral(" %1.md").arg(n);
    return path;
}

bool Vault::fileExists(const QString &absolute) const {
    return !absolute.isEmpty() && QFileInfo(absolute).isFile();
}

QVariantList Vault::bookmarks() const {
    if (m_root.isEmpty())
        return {};

    QSettings settings;
    settings.beginGroup(bookmarkGroup(m_root));
    QStringList paths;
    for (const QString &key : settings.childKeys())
        paths.append(settings.value(key).toString());
    paths.sort(Qt::CaseInsensitive);

    QVariantList rows;
    for (const QString &rel : std::as_const(paths)) {
        const QString absolute = absolutePath(rel);
        if (!contains(absolute) || !isBookmarkable(rel))
            continue;
        rows.append(QVariantMap{
            {QStringLiteral("absolute"), absolute},
            {QStringLiteral("name"), displayName(rel, rel.endsWith(QLatin1String(".md"), Qt::CaseInsensitive))},
            {QStringLiteral("folder"), parentRel(rel)},
            {QStringLiteral("available"), fileExists(absolute)},
        });
    }
    return rows;
}

void Vault::setBookmarked(const QString &absolute, bool bookmarked) {
    const QString rel = relativePath(absolute);
    if (!isBookmarkable(rel) || (bookmarked && !fileExists(absolute)))
        return;

    // Independent keys let separate Write windows save different bookmarks.
    QSettings settings;
    settings.beginGroup(bookmarkGroup(m_root));
    const QString key = QString::fromLatin1(QUrl::toPercentEncoding(rel));
    if (bookmarked)
        settings.setValue(key, rel);
    else
        settings.remove(key);
    settings.sync();
    if (settings.status() != QSettings::NoError)
        emit statusMessage(tr("Could not save the bookmark."));
    emit bookmarksChanged();
}

QVariantList Vault::recentFiles() const {
    if (m_root.isEmpty())
        return {};

    QSettings settings;
    settings.beginGroup(recentFilesGroup(m_root));
    QList<QPair<qint64, QString>> entries;
    for (const QString &key : settings.childKeys()) {
        const QString rel = QUrl::fromPercentEncoding(key.toLatin1());
        if (contains(absolutePath(rel)) && isBookmarkable(rel) && fileExists(absolutePath(rel)))
            entries.append({settings.value(key).toLongLong(), rel});
    }
    std::sort(entries.begin(), entries.end(), std::greater<>());

    QVariantList rows;
    for (const auto &[timestamp, rel] : std::as_const(entries)) {
        if (rows.size() == 30)
            break;
        const bool markdown = rel.endsWith(QLatin1String(".md"), Qt::CaseInsensitive);
        rows.append(QVariantMap{{QStringLiteral("absolute"), absolutePath(rel)},
                                {QStringLiteral("name"), displayName(rel, markdown)},
                                {QStringLiteral("folder"), parentRel(rel)},
                                {QStringLiteral("available"), true}});
    }
    return rows;
}

void Vault::recordRecentFile(const QString &absolute) {
    const QString rel = relativePath(absolute);
    if (!isBookmarkable(rel) || !fileExists(absolute))
        return;
    QSettings settings;
    settings.beginGroup(recentFilesGroup(m_root));
    settings.setValue(QString::fromLatin1(QUrl::toPercentEncoding(rel)), QDateTime::currentMSecsSinceEpoch());
    // A long-running vault should not accumulate a settings entry per file.
    QStringList keys = settings.childKeys();
    if (keys.size() > 30) {
        std::sort(keys.begin(), keys.end(), [&settings](const QString &a, const QString &b) {
            return settings.value(a).toLongLong() > settings.value(b).toLongLong();
        });
        for (qsizetype i = 30; i < keys.size(); ++i)
            settings.remove(keys.at(i));
    }
    settings.sync();
    emit recentFilesChanged();
}

QVariantList Vault::templates() const {
    if (m_root.isEmpty())
        return {};
    QString folder = QStringLiteral("Templates");
    QFile config(absolutePath(QStringLiteral(".obsidian/templates.json")));
    if (config.open(QIODevice::ReadOnly)) {
        const QString configured = QJsonDocument::fromJson(config.readAll()).object()
            .value(QStringLiteral("folder")).toString();
        if (!configured.isEmpty() && contains(absolutePath(configured)))
            folder = QDir::cleanPath(configured);
    }

    QStringList matches;
    for (const Note &note : m_index->notes) {
        if (note.markdown && note.rel.startsWith(folder + QLatin1Char('/')))
            matches.append(note.rel);
    }
    matches.sort(Qt::CaseInsensitive);
    QVariantList rows;
    for (const QString &rel : std::as_const(matches)) {
        QVariantMap row = noteRow(m_index->notes.value(rel));
        row.insert(QStringLiteral("available"), fileExists(absolutePath(rel)));
        rows.append(row);
    }
    return rows;
}

namespace {
QString formatMomentDateTime(const QDateTime &dt, const QString &momentFormat) {
    if (momentFormat.isEmpty())
        return dt.date().toString(Qt::ISODate);
    QString qtFmt;
    qtFmt.reserve(momentFormat.size());
    for (qsizetype i = 0; i < momentFormat.size();) {
        const QStringView rest = QStringView(momentFormat).mid(i);
        if (rest.startsWith(QLatin1String("YYYY"))) {
            qtFmt += QLatin1String("yyyy");
            i += 4;
        } else if (rest.startsWith(QLatin1String("YY"))) {
            qtFmt += QLatin1String("yy");
            i += 2;
        } else if (rest.startsWith(QLatin1String("MMMM"))) {
            qtFmt += QLatin1String("MMMM");
            i += 4;
        } else if (rest.startsWith(QLatin1String("MMM"))) {
            qtFmt += QLatin1String("MMM");
            i += 3;
        } else if (rest.startsWith(QLatin1String("MM"))) {
            qtFmt += QLatin1String("MM");
            i += 2;
        } else if (rest.startsWith(QLatin1String("dddd"))) {
            qtFmt += QLatin1String("dddd");
            i += 4;
        } else if (rest.startsWith(QLatin1String("ddd"))) {
            qtFmt += QLatin1String("ddd");
            i += 3;
        } else if (rest.startsWith(QLatin1String("DD"))) {
            qtFmt += QLatin1String("dd");
            i += 2;
        } else if (rest.startsWith(QLatin1String("D"))) {
            qtFmt += QLatin1String("d");
            i += 1;
        } else if (rest.startsWith(QLatin1String("HH"))) {
            qtFmt += QLatin1String("HH");
            i += 2;
        } else if (rest.startsWith(QLatin1String("hh"))) {
            qtFmt += QLatin1String("hh");
            i += 2;
        } else if (rest.startsWith(QLatin1String("mm"))) {
            qtFmt += QLatin1String("mm");
            i += 2;
        } else if (rest.startsWith(QLatin1String("ss"))) {
            qtFmt += QLatin1String("ss");
            i += 2;
        } else if (rest.startsWith(QLatin1String("A"))) {
            qtFmt += QLatin1String("AP");
            i += 1;
        } else if (rest.startsWith(QLatin1String("a"))) {
            qtFmt += QLatin1String("ap");
            i += 1;
        } else {
            qtFmt += momentFormat.at(i);
            ++i;
        }
    }
    return dt.toString(qtFmt);
}
} // namespace

QString Vault::templateText(const QString &absolute, const QString &notePath) const {
    const QVariantList available = templates();
    const auto selected = std::find_if(available.cbegin(), available.cend(), [&absolute](const QVariant &entry) {
        return entry.toMap().value(QStringLiteral("absolute")).toString() == absolute;
    });
    if (selected == available.cend())
        return {};

    const QDateTime now = QDateTime::currentDateTime();
    const QString title = notePath.isEmpty() ? tr("Untitled") : QFileInfo(notePath).completeBaseName();
    QString text = readText(absolute);

    // Core Obsidian template tokens: {{title}}, {{date}}, {{time}}, {{date:FMT}}, {{time:FMT}}
    static const QRegularExpression braceToken(
        QStringLiteral(R"(\{\{\s*(title|date|time)(?::([^}]+))?\s*\}\})"));
    {
        QString out;
        qsizetype offset = 0;
        auto matches = braceToken.globalMatch(text);
        while (matches.hasNext()) {
            const auto match = matches.next();
            out += text.mid(offset, match.capturedStart() - offset);
            const QString key = match.captured(1);
            const QString fmt = match.captured(2).trimmed();
            if (key == QLatin1String("title"))
                out += title;
            else if (key == QLatin1String("date"))
                out += fmt.isEmpty() ? now.date().toString(Qt::ISODate)
                                     : formatMomentDateTime(now, fmt);
            else
                out += fmt.isEmpty() ? now.time().toString(QStringLiteral("HH:mm"))
                                     : formatMomentDateTime(now, fmt);
            offset = match.capturedEnd();
        }
        text = out + text.mid(offset);
    }

    // Templater tokens: <% tp.date.now("FMT") %>, <% tp.file.title %>,
    // <% tp.file.creation_date("FMT") %>, <% tp.file.last_modified_date("FMT") %>
    static const QRegularExpression tpToken(
        QStringLiteral(R"(<%-?\s*tp\.(date\.now|file\.title|file\.creation_date|file\.last_modified_date)(?:\(\s*(?:["']([^"']*)["'])?\s*\))?\s*-?%>)"));
    {
        QString out;
        qsizetype offset = 0;
        auto matches = tpToken.globalMatch(text);
        while (matches.hasNext()) {
            const auto match = matches.next();
            out += text.mid(offset, match.capturedStart() - offset);
            const QString fn = match.captured(1);
            const QString fmt = match.captured(2).trimmed();
            if (fn == QLatin1String("file.title"))
                out += title;
            else
                out += formatMomentDateTime(now, fmt);
            offset = match.capturedEnd();
        }
        text = out + text.mid(offset);
    }

    return text;
}

QVariantList Vault::tasks(bool completed) const {
    using Entry = QPair<const Note *, const Task *>;
    QList<Entry> entries;
    for (const Note &note : m_index->notes)
        for (const Task &task : note.tasks)
            if (task.completed == completed)
                entries.append({&note, &task});

    std::sort(entries.begin(), entries.end(), [](const Entry &a, const Entry &b) {
        const auto *left = a.second;
        const auto *right = b.second;
        if (left->due.isValid() != right->due.isValid())
            return left->due.isValid();
        if (left->due != right->due)
            return left->due < right->due;
        if (a.first->rel != b.first->rel)
            return a.first->rel < b.first->rel;
        return left->position < right->position;
    });

    QVariantList rows;
    for (const auto &[note, task] : std::as_const(entries)) {
        rows.append(QVariantMap{{QStringLiteral("path"), absolutePath(note->rel)},
                                {QStringLiteral("note"), stripMd(note->rel)},
                                {QStringLiteral("text"), task->text},
                                {QStringLiteral("line"), task->line},
                                {QStringLiteral("due"), task->due.toString(Qt::ISODate)},
                                {QStringLiteral("position"), task->position},
                                {QStringLiteral("marker"), task->marker},
                                {QStringLiteral("completed"), task->completed}});
    }
    return rows;
}

QString Vault::dailyNotePath(const QString &isoDate) const {
    if (m_root.isEmpty())
        return {};
    return dailyPath(m_root, readDailyNotes(m_root), QDate::fromString(isoDate, Qt::ISODate));
}

QVariantList Vault::dailyNotesInMonth(int year, int month) const {
    QVariantList days;
    const QDate first(year, month, 1);
    if (m_root.isEmpty() || !first.isValid())
        return days;
    const DailyNotes settings = readDailyNotes(m_root);
    for (int day = 1; day <= first.daysInMonth(); ++day) {
        if (fileExists(dailyPath(m_root, settings, QDate(year, month, day))))
            days.append(day);
    }
    return days;
}

QVariant Vault::setting(const QString &key, const QVariant &fallback) const {
    return QSettings().value(QStringLiteral("vaultLayout/") + key, fallback);
}

void Vault::setSetting(const QString &key, const QVariant &value) {
    QSettings().setValue(QStringLiteral("vaultLayout/") + key, value);
}

QString Vault::createNote(const QString &absolute) {
    if (absolute.isEmpty())
        return {};
    if (QFileInfo::exists(absolute))
        return absolute;
    QDir().mkpath(QFileInfo(absolute).absolutePath());
    QFile file(absolute);
    if (!file.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
        emit statusMessage(tr("Could not create %1.").arg(QFileInfo(absolute).fileName()));
        return {};
    }
    file.close();
    rescan();
    return absolute;
}

QString Vault::createFolder(const QString &parent, const QString &requestedName) {
    const QString name = sanitizedName(requestedName);
    if (m_root.isEmpty() || name.isEmpty())
        return {};
    const QString rel = parent.isEmpty() ? name : parent + QLatin1Char('/') + name;
    if (!QDir().mkpath(absolutePath(rel))) {
        emit statusMessage(tr("Could not create %1.").arg(name));
        return {};
    }
    rescan();
    return rel;
}

bool Vault::moveToTrash(const QString &rel) {
    if (rel.isEmpty() || m_root.isEmpty())
        return false;
    const QString path = absolutePath(rel);
    if (!QFile::moveToTrash(path)) {
        emit statusMessage(tr("Could not move %1 to the trash.").arg(rel.section('/', -1)));
        return false;
    }
    emit statusMessage(tr("Moved %1 to the trash.").arg(rel.section('/', -1)));
    rescan();
    return true;
}

QVariantList Vault::outline(const QString &text) {
    QVariantList headings;
    QSet<QString> anchors;
    static const QRegularExpression heading(QStringLiteral("^ {0,3}(#{1,6})[ \\t]+(.*?)(?:[ \\t]+#+)?[ \\t]*$"));
    static const QRegularExpression punctuation(QStringLiteral(R"([^\p{L}\p{M}\p{N}_ -])"));
    const int skip = frontmatterLength(text);
    bool inFence = false;
    for (const Line &line : splitLines(text)) {
        if (line.start < skip)
            continue;
        if (fenceLine(line.text)) {
            inFence = !inFence;
            continue;
        }
        if (inFence || !line.text.contains(QLatin1Char('#')))
            continue;
        const QRegularExpressionMatch match = heading.match(line.text);
        if (!match.hasMatch() || match.captured(2).trimmed().isEmpty())
            continue;
        const QString title = cleanHeading(match.captured(2));
        const QString base = title.toLower().remove(punctuation).replace(QLatin1Char(' '), QLatin1Char('-'));
        QString anchor = base;
        for (int i = 1; anchor.isEmpty() || anchors.contains(anchor); ++i)
            anchor = base + QLatin1Char('-') + QString::number(i);
        anchors.insert(anchor);
        headings.append(QVariantMap{{QStringLiteral("level"), int(match.capturedLength(1))},
                                    {QStringLiteral("text"), title},
                                    {QStringLiteral("anchor"), anchor},
                                    {QStringLiteral("position"), line.start}});
    }
    return headings;
}

QString Vault::tableOfContents(const QString &text) {
    QStringList lines;
    QList<int> levels;
    const QVariantList headings = outline(text);
    for (const QVariant &heading : headings) {
        const QVariantMap row = heading.toMap();
        const int level = row.value(QStringLiteral("level")).toInt();
        while (!levels.isEmpty() && levels.last() >= level)
            levels.removeLast();
        const QString indent(levels.size() * 4, QLatin1Char(' '));
        levels.append(level);

        QString label = row.value(QStringLiteral("text")).toString();
        label.replace(QLatin1String("\\"), QLatin1String("\\\\"));
        label.replace(QLatin1String("["), QLatin1String("\\["));
        label.replace(QLatin1String("]"), QLatin1String("\\]"));
        const QString anchor = QString::fromLatin1(QUrl::toPercentEncoding(row.value(QStringLiteral("anchor")).toString()));
        lines.append(indent + QStringLiteral("- [%1](#%2)").arg(label, anchor));
    }
    return lines.join(QLatin1Char('\n'));
}

QVariantList Vault::properties(const QString &text) {
    const int length = frontmatterLength(text);
    if (length == 0)
        return {};
    QList<Line> lines = splitLines(text.left(length));
    QVariantList rows;
    QVariantMap current;
    QStringList items;
    const auto unquote = [](QString value) {
        value = value.trimmed();
        if (value.size() >= 2
            && ((value.startsWith(QLatin1Char('"')) && value.endsWith(QLatin1Char('"')))
                || (value.startsWith(QLatin1Char('\'')) && value.endsWith(QLatin1Char('\'')))))
            value = value.mid(1, value.size() - 2);
        return value;
    };
    const auto flush = [&]() {
        if (current.isEmpty())
            return;
        if (!items.isEmpty()) {
            current.insert(QStringLiteral("items"), items);
            current.insert(QStringLiteral("value"), items.join(QStringLiteral(", ")));
        }
        rows.append(current);
        current.clear();
        items.clear();
    };
    static const QRegularExpression keyValue(QStringLiteral("^([^\\s:#-][^:]*):(?:\\s+(.*))?$"));
    static const QRegularExpression listItem(QStringLiteral("^\\s*-\\s+(.*)$"));
    for (int i = 1; i + 1 < lines.size(); ++i) {
        const QString line = lines.at(i).text;
        const QString trimmed = line.trimmed();
        if (trimmed == QLatin1String("---") || trimmed == QLatin1String("..."))
            break;
        if (trimmed.isEmpty() || trimmed.startsWith(QLatin1Char('#')))
            continue;
        const QRegularExpressionMatch item = listItem.match(line);
        if (item.hasMatch() && !current.isEmpty()) {
            items << unquote(item.captured(1));
            continue;
        }
        const QRegularExpressionMatch pair = keyValue.match(line);
        if (!pair.hasMatch())
            continue;
        flush();
        QString value = pair.captured(2).trimmed();
        current.insert(QStringLiteral("key"), pair.captured(1).trimmed());
        if (value.startsWith(QLatin1Char('[')) && value.endsWith(QLatin1Char(']'))
            && !value.startsWith(QLatin1String("[["))) {
            for (const QString &part : value.mid(1, value.size() - 2).split(QLatin1Char(',')))
                if (!part.trimmed().isEmpty())
                    items << unquote(part);
        }
        current.insert(QStringLiteral("value"), unquote(value));
    }
    flush();
    return rows;
}

int Vault::readerHeadingPosition(QObject *quickTextDocument, int index, const QString &text) {
    auto *quick = qobject_cast<QQuickTextDocument *>(quickTextDocument);
    if (!quick || !quick->textDocument())
        return -1;
    int count = 0;
    int byIndex = -1;
    const QString wanted = text.simplified();
    for (QTextBlock block = quick->textDocument()->begin(); block.isValid(); block = block.next()) {
        if (block.blockFormat().headingLevel() <= 0)
            continue;
        if (!wanted.isEmpty() && block.text().simplified() == wanted)
            return block.position();
        if (count++ == index)
            byIndex = block.position();
    }
    return byIndex;
}
