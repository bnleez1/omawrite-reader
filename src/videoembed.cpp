#include "videoembed.h"

#include "vault.h"

#include <QRegularExpression>
#include <QUrl>
#include <QUrlQuery>
#include <QVariantMap>

namespace {

int parseTimestampSeconds(const QString &value) {
    if (value.isEmpty())
        return 0;
    bool ok = false;
    const int plain = value.toInt(&ok);
    if (ok && plain > 0)
        return plain;

    static const QRegularExpression hmsRe(
        QStringLiteral("^(?:(\\d+)h)?(?:(\\d+)m)?(?:(\\d+)s?)?$"),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpressionMatch m = hmsRe.match(value);
    if (!m.hasMatch())
        return 0;
    const int h = m.captured(1).toInt();
    const int min = m.captured(2).toInt();
    const int s = m.captured(3).toInt();
    return h * 3600 + min * 60 + s;
}

QString decodeHtmlEntities(QString text) {
    text.replace(QLatin1String("&amp;"), QLatin1String("&"));
    text.replace(QLatin1String("&quot;"), QLatin1String("\""));
    text.replace(QLatin1String("&#39;"), QLatin1String("'"));
    text.replace(QLatin1String("&lt;"), QLatin1String("<"));
    text.replace(QLatin1String("&gt;"), QLatin1String(">"));
    return text;
}

QString extractHtmlAttribute(const QString &tag, const QString &name) {
    const QRegularExpression re(
        QStringLiteral("\\b%1\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))").arg(name),
        QRegularExpression::CaseInsensitiveOption);
    const QRegularExpressionMatch match = re.match(tag);
    if (!match.hasMatch())
        return {};
    if (!match.captured(1).isEmpty())
        return decodeHtmlEntities(match.captured(1));
    if (!match.captured(2).isEmpty())
        return decodeHtmlEntities(match.captured(2));
    return decodeHtmlEntities(match.captured(3));
}

QString stripHtmlComments(QString text) {
    static const QRegularExpression commentRe(
        QStringLiteral("<!--.*?-->"), QRegularExpression::DotMatchesEverythingOption);
    text.replace(commentRe, QString());
    return text;
}

QString stripFencedCode(const QString &text) {
    const QStringList lines = text.split(QLatin1Char('\n'));
    QStringList kept;
    kept.reserve(lines.size());
    bool inFence = false;
    QChar fenceChar;
    int fenceLen = 0;

    static const QRegularExpression fenceRe(QStringLiteral("^\\s{0,3}(`{3,}|~{3,})"));
    for (const QString &line : lines) {
        const QRegularExpressionMatch m = fenceRe.match(line);
        if (m.hasMatch()) {
            const QString marker = m.captured(1);
            if (!inFence) {
                inFence = true;
                fenceChar = marker.at(0);
                fenceLen = marker.size();
            } else if (marker.at(0) == fenceChar && marker.size() >= fenceLen) {
                inFence = false;
            }
            kept.append(QString());
            continue;
        }
        kept.append(inFence ? QString() : line);
    }
    return kept.join(QLatin1Char('\n'));
}

QString escapeHtml(QString text) {
    text.replace(QLatin1Char('&'), QLatin1String("&amp;"));
    text.replace(QLatin1Char('<'), QLatin1String("&lt;"));
    text.replace(QLatin1Char('>'), QLatin1String("&gt;"));
    text.replace(QLatin1Char('"'), QLatin1String("&quot;"));
    return text;
}

QString buildBadgeHtml(int index, const QVariantMap &embed) {
    const QString title = embed.value(QStringLiteral("title")).toString().trimmed();
    const QString provider = embed.value(QStringLiteral("provider")).toString().trimmed();
    QString label = title.isEmpty() ? provider : title;
    if (!title.isEmpty() && !provider.isEmpty()
        && !title.contains(provider, Qt::CaseInsensitive)) {
        label += QStringLiteral(" (%1)").arg(provider);
    }
    if (label.isEmpty())
        label = QStringLiteral("Video");
    return QStringLiteral("<a href=\"videoembed:%1\">▶ %2</a>")
        .arg(index)
        .arg(escapeHtml(label));
}

int findEmbedIndex(const QVariantList &embeds, const QString &embedUrl) {
    for (int i = 0; i < embeds.size(); ++i) {
        if (embeds.at(i).toMap().value(QStringLiteral("embedUrl")).toString() == embedUrl)
            return i;
    }
    return -1;
}

} // namespace

std::optional<VideoEmbedInfo> VideoEmbed::resolve(const QString &rawUrl,
                                                  const QString &title,
                                                  bool allowGenericIframe) {
    const QString trimmed = rawUrl.trimmed();
    const QUrl url(trimmed);
    if (!url.isValid() || (url.scheme() != QLatin1String("https") && url.scheme() != QLatin1String("http")))
        return std::nullopt;

    const QString host = url.host().toLower();
    const QString path = url.path();
    const QUrlQuery query(url);

    // YouTube (watch, shorts, live, embed, youtu.be, music.youtube.com, youtube-nocookie.com)
    if (host == QLatin1String("youtu.be")
        || host == QLatin1String("youtube.com")
        || host == QLatin1String("www.youtube.com")
        || host == QLatin1String("m.youtube.com")
        || host == QLatin1String("music.youtube.com")
        || host == QLatin1String("youtube-nocookie.com")
        || host == QLatin1String("www.youtube-nocookie.com")) {
        QString videoId;
        if (host == QLatin1String("youtu.be")) {
            videoId = path.mid(1).section(QLatin1Char('/'), 0, 0);
        } else if (path == QLatin1String("/watch")) {
            videoId = query.queryItemValue(QStringLiteral("v"));
        } else if (path.startsWith(QLatin1String("/embed/"))) {
            videoId = path.mid(7).section(QLatin1Char('/'), 0, 0);
        } else if (path.startsWith(QLatin1String("/shorts/"))) {
            videoId = path.mid(8).section(QLatin1Char('/'), 0, 0);
        } else if (path.startsWith(QLatin1String("/live/"))) {
            videoId = path.mid(6).section(QLatin1Char('/'), 0, 0);
        }

        static const QRegularExpression ytIdRe(QStringLiteral("^[A-Za-z0-9_-]{6,20}$"));
        if (ytIdRe.match(videoId).hasMatch()) {
            QString embedUrl = QStringLiteral("https://www.youtube.com/embed/%1").arg(videoId);
            int startSec = parseTimestampSeconds(query.queryItemValue(QStringLiteral("t")));
            if (startSec <= 0)
                startSec = parseTimestampSeconds(query.queryItemValue(QStringLiteral("start")));
            if (startSec > 0)
                embedUrl += QStringLiteral("?start=%1").arg(startSec);
            return VideoEmbedInfo{
                QStringLiteral("YouTube"),
                title.trimmed(),
                QStringLiteral("https://www.youtube.com/watch?v=%1").arg(videoId),
                embedUrl,
            };
        }
        return std::nullopt;
    }

    // Odysee (odysee.com/@channel/video:id, odysee.com/video:id, odysee.com/$/embed/...)
    if (host == QLatin1String("odysee.com") || host == QLatin1String("www.odysee.com")) {
        if (path.startsWith(QLatin1String("/$/embed/")) && path.size() > 9) {
            return VideoEmbedInfo{
                QStringLiteral("Odysee"),
                title.trimmed(),
                trimmed,
                trimmed,
            };
        }
        // Video pages on Odysee have a claim path like /@channel:a/video:b or /video:b
        // and never start with /$/ (except /$/embed/ handled above).
        if (path.size() > 2 && !path.startsWith(QLatin1String("/$/"))
            && (path.contains(QLatin1Char(':')) || path.count(QLatin1Char('/')) >= 2)) {
            QString cleanPath = path;
            while (cleanPath.startsWith(QLatin1Char('/')))
                cleanPath.remove(0, 1);
            return VideoEmbedInfo{
                QStringLiteral("Odysee"),
                title.trimmed(),
                trimmed,
                QStringLiteral("https://odysee.com/$/embed/%1").arg(cleanPath),
            };
        }
        return std::nullopt;
    }

    // Vimeo (vimeo.com/123456789, vimeo.com/123456789/hash, player.vimeo.com/video/123456789)
    if (host == QLatin1String("vimeo.com")
        || host == QLatin1String("www.vimeo.com")
        || host == QLatin1String("player.vimeo.com")) {
        static const QRegularExpression playerRe(QStringLiteral("^/video/(\\d+)"));
        static const QRegularExpression pageRe(QStringLiteral("^/(\\d+)(?:/([A-Za-z0-9]+))?/?$"));
        if (host == QLatin1String("player.vimeo.com")) {
            const QRegularExpressionMatch m = playerRe.match(path);
            if (m.hasMatch()) {
                return VideoEmbedInfo{
                    QStringLiteral("Vimeo"),
                    title.trimmed(),
                    QStringLiteral("https://vimeo.com/%1").arg(m.captured(1)),
                    trimmed,
                };
            }
        } else {
            const QRegularExpressionMatch m = pageRe.match(path);
            if (m.hasMatch()) {
                QString embedUrl =
                    QStringLiteral("https://player.vimeo.com/video/%1").arg(m.captured(1));
                if (!m.captured(2).isEmpty())
                    embedUrl += QStringLiteral("?h=%1").arg(m.captured(2));
                return VideoEmbedInfo{
                    QStringLiteral("Vimeo"),
                    title.trimmed(),
                    trimmed,
                    embedUrl,
                };
            }
        }
        return std::nullopt;
    }

    // Loom (loom.com/share/ID, loom.com/embed/ID)
    if (host == QLatin1String("loom.com") || host == QLatin1String("www.loom.com")) {
        static const QRegularExpression loomRe(QStringLiteral("^/(?:share|embed)/([A-Za-z0-9]+)"));
        const QRegularExpressionMatch m = loomRe.match(path);
        if (m.hasMatch()) {
            return VideoEmbedInfo{
                QStringLiteral("Loom"),
                title.trimmed(),
                QStringLiteral("https://www.loom.com/share/%1").arg(m.captured(1)),
                QStringLiteral("https://www.loom.com/embed/%1").arg(m.captured(1)),
            };
        }
        return std::nullopt;
    }

    // Dailymotion (dailymotion.com/video/ID, dai.ly/ID, geo.dailymotion.com)
    if (host == QLatin1String("dailymotion.com")
        || host == QLatin1String("www.dailymotion.com")
        || host == QLatin1String("dai.ly")) {
        static const QRegularExpression dmRe(QStringLiteral("^/(?:video|embed/video)/([A-Za-z0-9]+)"));
        static const QRegularExpression shortRe(QStringLiteral("^/([A-Za-z0-9]+)/?$"));
        const QRegularExpressionMatch m =
            host == QLatin1String("dai.ly") ? shortRe.match(path) : dmRe.match(path);
        if (m.hasMatch()) {
            return VideoEmbedInfo{
                QStringLiteral("Dailymotion"),
                title.trimmed(),
                QStringLiteral("https://www.dailymotion.com/video/%1").arg(m.captured(1)),
                QStringLiteral("https://www.dailymotion.com/embed/video/%1").arg(m.captured(1)),
            };
        }
        return std::nullopt;
    }

    // Rumble (rumble.com/embed/ID)
    if (host == QLatin1String("rumble.com") || host == QLatin1String("www.rumble.com")) {
        static const QRegularExpression rumbleRe(QStringLiteral("^/embed/([A-Za-z0-9]+)"));
        const QRegularExpressionMatch m = rumbleRe.match(path);
        if (m.hasMatch()) {
            return VideoEmbedInfo{
                QStringLiteral("Rumble"),
                title.trimmed(),
                trimmed,
                QStringLiteral("https://rumble.com/embed/%1/").arg(m.captured(1)),
            };
        }
        return std::nullopt;
    }

    // Generic <iframe> embeds (e.g., PeerTube, Google Slides, Streamable)
    if (allowGenericIframe && url.scheme() == QLatin1String("https") && !host.isEmpty()) {
        QString provider = host;
        if (provider.startsWith(QLatin1String("www.")))
            provider.remove(0, 4);
        return VideoEmbedInfo{
            provider,
            title.trimmed(),
            trimmed,
            trimmed,
        };
    }

    return std::nullopt;
}

QVariantList VideoEmbed::extractFromMarkdown(const QString &markdown) {
    const QString body = stripFencedCode(
        stripHtmlComments(markdown.mid(Vault::frontmatterLength(markdown))));

    struct Found {
        qsizetype pos;
        VideoEmbedInfo info;
    };
    QList<Found> matches;

    // 1. Raw <iframe ... src="...">...</iframe>
    static const QRegularExpression iframeRe(
        QStringLiteral("<iframe\\b([^>]*)>.*?</iframe>"),
        QRegularExpression::CaseInsensitiveOption | QRegularExpression::DotMatchesEverythingOption);
    for (auto it = iframeRe.globalMatch(body); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        const QString attrs = m.captured(1);
        const QString src = extractHtmlAttribute(attrs, QStringLiteral("src"));
        const QString title = extractHtmlAttribute(attrs, QStringLiteral("title"));
        if (auto info = resolve(src, title, true))
            matches.append({m.capturedStart(), *info});
    }

    // 2. Obsidian / Markdown image-embed syntax: ![title](url)
    static const QRegularExpression mdEmbedRe(
        QStringLiteral("!\\[([^\\]]*)\\]\\((https?://[^\\s)]+)\\)"));
    for (auto it = mdEmbedRe.globalMatch(body); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        if (auto info = resolve(m.captured(2), m.captured(1), false))
            matches.append({m.capturedStart(), *info});
    }

    // 3. Standalone bare video URL on its own line (optionally wrapped in <...>)
    static const QRegularExpression bareUrlRe(
        QStringLiteral("(?m)^[ \\t]*<?(https?://[^\\s<>\"'()]+)>?[ \\t]*$"));
    for (auto it = bareUrlRe.globalMatch(body); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        if (auto info = resolve(m.captured(1), QString(), false))
            matches.append({m.capturedStart(), *info});
    }

    std::sort(matches.begin(), matches.end(),
              [](const Found &a, const Found &b) { return a.pos < b.pos; });

    QVariantList result;
    QSet<QString> seen;
    for (const Found &item : matches) {
        if (seen.contains(item.info.embedUrl))
            continue;
        seen.insert(item.info.embedUrl);
        QVariantMap map;
        map.insert(QStringLiteral("provider"), item.info.provider);
        map.insert(QStringLiteral("title"), item.info.title);
        map.insert(QStringLiteral("sourceUrl"), item.info.sourceUrl);
        map.insert(QStringLiteral("embedUrl"), item.info.embedUrl);
        result.append(map);
    }
    return result;
}

QString VideoEmbed::replaceInReadingHtml(const QString &html, const QVariantList &embeds) {
    if (embeds.isEmpty())
        return html;

    QString out = html;

    // Replace raw <iframe>...</iframe> tags (which QTextDocument otherwise drops silently).
    static const QRegularExpression iframeRe(
        QStringLiteral("<iframe\\b([^>]*)>.*?</iframe>"),
        QRegularExpression::CaseInsensitiveOption | QRegularExpression::DotMatchesEverythingOption);
    QString replaced;
    qsizetype last = 0;
    for (auto it = iframeRe.globalMatch(out); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        const QString src = extractHtmlAttribute(m.captured(1), QStringLiteral("src"));
        const QString title = extractHtmlAttribute(m.captured(1), QStringLiteral("title"));
        replaced += out.mid(last, m.capturedStart() - last);
        if (auto info = resolve(src, title, true)) {
            const int idx = findEmbedIndex(embeds, info->embedUrl);
            if (idx >= 0) {
                replaced += QStringLiteral("<p>%1</p>")
                                .arg(buildBadgeHtml(idx, embeds.at(idx).toMap()));
            } else {
                replaced += m.captured(0);
            }
        } else {
            replaced += m.captured(0);
        }
        last = m.capturedEnd();
    }
    replaced += out.mid(last);
    out = replaced;

    // Replace <img src="video-url" ...> from ![title](video-url) (which QTextDocument
    // otherwise shows as a broken image icon).
    static const QRegularExpression imgRe(
        QStringLiteral("<img\\b([^>]*)/?>"), QRegularExpression::CaseInsensitiveOption);
    replaced.clear();
    last = 0;
    for (auto it = imgRe.globalMatch(out); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        const QString src = extractHtmlAttribute(m.captured(1), QStringLiteral("src"));
        const QString alt = extractHtmlAttribute(m.captured(1), QStringLiteral("alt"));
        replaced += out.mid(last, m.capturedStart() - last);
        if (auto info = resolve(src, alt, false)) {
            const int idx = findEmbedIndex(embeds, info->embedUrl);
            if (idx >= 0) {
                // Force the video badge into its own block so adjacent lines with
                // no blank line between them sit cleanly below the video card.
                replaced += QStringLiteral("</p><p>%1</p><p>")
                                .arg(buildBadgeHtml(idx, embeds.at(idx).toMap()));
            } else {
                replaced += m.captured(0);
            }
        } else {
            replaced += m.captured(0);
        }
        last = m.capturedEnd();
    }
    replaced += out.mid(last);
    static const QRegularExpression emptyParaRe(QStringLiteral("<p>\\s*</p>"),
                                                QRegularExpression::CaseInsensitiveOption);
    replaced.remove(emptyParaRe);
    out = replaced;

    // Replace standalone bare video URL paragraphs (whether autolinked in whole,
    // in part, or left as plain text by md4c) so inline embeds anchor in place.
    static const QRegularExpression paraRe(
        QStringLiteral("<p>(.*?)</p>"),
        QRegularExpression::CaseInsensitiveOption | QRegularExpression::DotMatchesEverythingOption);
    static const QRegularExpression tagRe(QStringLiteral("<[^>]+>"));
    replaced.clear();
    last = 0;
    for (auto it = paraRe.globalMatch(out); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        QString plain = m.captured(1);
        plain.remove(tagRe);
        plain = decodeHtmlEntities(plain).trimmed();
        replaced += out.mid(last, m.capturedStart() - last);
        if (plain.startsWith(QLatin1String("http://"))
            || plain.startsWith(QLatin1String("https://"))) {
            if (!plain.contains(QLatin1Char(' ')) && !plain.contains(QLatin1Char('\n'))) {
                if (auto info = resolve(plain, QString(), false)) {
                    const int idx = findEmbedIndex(embeds, info->embedUrl);
                    if (idx >= 0) {
                        replaced += QStringLiteral("<p>%1</p>")
                                        .arg(buildBadgeHtml(idx, embeds.at(idx).toMap()));
                        last = m.capturedEnd();
                        continue;
                    }
                }
            }
        }
        replaced += m.captured(0);
        last = m.capturedEnd();
    }
    replaced += out.mid(last);
    return replaced;
}
