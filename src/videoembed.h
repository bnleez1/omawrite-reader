#pragma once

#include <QString>
#include <QVariantList>
#include <optional>

struct VideoEmbedInfo {
    QString provider;
    QString title;
    QString sourceUrl;
    QString embedUrl;
};

class VideoEmbed {
public:
    static std::optional<VideoEmbedInfo> resolve(const QString &rawUrl,
                                                 const QString &title = {},
                                                 bool allowGenericIframe = false);
    static QVariantList extractFromMarkdown(const QString &markdown);
    static QString replaceInReadingHtml(const QString &html, const QVariantList &embeds);
};
