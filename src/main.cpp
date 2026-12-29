#include <QFont>
#include <QFontDatabase>
#include <QApplication>
#include <QIcon>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQmlError>
#include <QQuickStyle>
#include <QUrl>
#include <QWindow>
#include <QFile>

#include "backend.h"
#include "cli.h"
#include "portalfilepicker.h"
#include "remoteopener.h"
#include "systemtheme.h"
#include "translator.h"
#include "vault.h"

#include <QDir>
#include <QFileInfo>
#include <QSettings>
#ifdef OMAWRITE_HAS_WEBENGINE
#include <QtWebEngineQuick>
#endif

int main(int argc, char *argv[]) {
    // Answered before the application exists, so it needs no display.
    if (const std::optional<int> exitCode = Cli::handleArguments(argc, argv))
        return *exitCode;

#ifdef OMAWRITE_HAS_WEBENGINE
    QtWebEngineQuick::initialize();
#endif

    QApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("omawrite"));
    app.setDesktopFileName(QStringLiteral("omawrite"));
    app.setWindowIcon(QIcon::fromTheme(QStringLiteral("omawrite")));

    const QStringList args = app.arguments();
    const QString rawArgument = args.size() > 1 ? args.at(1) : QString();
    const bool isOmawriteUri = rawArgument.trimmed().startsWith(
        QLatin1String("omawrite:"), Qt::CaseInsensitive);
    const QString argument = Backend::resolveOpenTarget(rawArgument);
    if (isOmawriteUri && !argument.isEmpty()
            && RemoteOpener::sendToRunningInstance(rawArgument)) {
        return 0;
    }

    QFontDatabase::addApplicationFont(QStringLiteral(":/fonts/IBMPlexMono-Regular.ttf"));
    QFontDatabase::addApplicationFont(QStringLiteral(":/fonts/IBMPlexMono-Italic.ttf"));
    QFontDatabase::addApplicationFont(QStringLiteral(":/fonts/IBMPlexMono-Bold.ttf"));
    QFontDatabase::addApplicationFont(QStringLiteral(":/fonts/IBMPlexMono-BoldItalic.ttf"));
    app.setOrganizationName(QStringLiteral("Omacom"));
    app.setOrganizationDomain(QStringLiteral("omacom.io"));

    QQuickStyle::setStyle(QStringLiteral("Material"));

    // Installed before anything is translated, and every qsTr() binding is
    // re-evaluated when the Omarchy language changes.
    Translator translator;
    app.installTranslator(&translator);

    Backend backend(&app);
    PortalFilePicker filePicker(&app);
    Vault vault(&app);
    QObject::connect(&vault, &Vault::statusMessage, &backend, &Backend::setStatus);
    SystemTheme systemTheme(&app);
    backend.setDarkMode(systemTheme.darkMode());
    QObject::connect(&systemTheme, &SystemTheme::darkModeChanged, &backend,
                     &Backend::setDarkMode);

    // Carry the text scale into the default font, so the chrome that inherits
    // it (dialog titles, buttons) grows along with the writing area.
    const QFont interfaceFont(QStringLiteral("IBM Plex Mono"));
    const qreal basePointSize = interfaceFont.pointSizeF() > 0
        ? interfaceFont.pointSizeF()
        : app.font().pointSizeF();
    const int basePixelSize = interfaceFont.pixelSize() > 0
        ? interfaceFont.pixelSize()
        : app.font().pixelSize();
    const auto applyInterfaceFont = [&app, interfaceFont, basePointSize, basePixelSize](qreal textScale) {
        QFont scaled = interfaceFont;
        if (basePointSize > 0)
            scaled.setPointSizeF(basePointSize * textScale);
        else if (basePixelSize > 0)
            scaled.setPixelSize(qMax(1, qRound(basePixelSize * textScale)));
        else
            scaled.setPointSizeF(10.0 * textScale);
        app.setFont(scaled);
    };

    // The desktop sets the baseline; the backend folds the user's own text
    // size into it and reports the total.
    backend.setDesktopTextScale(systemTheme.textScale());
    applyInterfaceFont(backend.textScale());
    QObject::connect(&systemTheme, &SystemTheme::textScaleChanged, &backend,
                     &Backend::setDesktopTextScale);
    QObject::connect(&backend, &Backend::textScaleChanged, &app,
                     [&backend, applyInterfaceFont]() {
        applyInterfaceFont(backend.textScale());
    });

    QQmlApplicationEngine engine;
    QObject::connect(&engine, &QQmlApplicationEngine::warnings, &app,
                     [](const QList<QQmlError> &warnings) {
        for (const QQmlError &warning : warnings)
            qWarning().noquote() << warning.toString();
    });
    QObject::connect(&translator, &Translator::changed, &engine, &QQmlEngine::retranslate);
    QObject::connect(&translator, &Translator::changed, &backend, &Backend::retranslate);
    engine.rootContext()->setContextProperty(QStringLiteral("translator"), &translator);
    engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
    engine.rootContext()->setContextProperty(QStringLiteral("filePicker"), &filePicker);
    engine.rootContext()->setContextProperty(QStringLiteral("vault"), &vault);
#ifdef OMAWRITE_HAS_WEBENGINE
    engine.rootContext()->setContextProperty(QStringLiteral("webEngineAvailable"), true);
#else
    engine.rootContext()->setContextProperty(QStringLiteral("webEngineAvailable"), false);
#endif

    // A folder argument opens as a vault; a file opens inside the Obsidian
    // vault that holds it, and otherwise the last vault comes back.
    const bool folderArgument = !argument.isEmpty() && QFileInfo(argument).isDir();
    QString vaultRoot = QSettings().value(QStringLiteral("vault/root")).toString();
    if (folderArgument)
        vaultRoot = argument;
    else if (!argument.isEmpty() && !vault.vaultForFile(argument).isEmpty())
        vaultRoot = vault.vaultForFile(argument);
    if (!vaultRoot.isEmpty() && QFileInfo(vaultRoot).isDir())
        vault.setRoot(vaultRoot);
    // Main.qml restores the vault's tabs only when nothing was asked for.
    engine.rootContext()->setContextProperty(QStringLiteral("launchedWithFile"),
                                             !argument.isEmpty() && !folderArgument);

    engine.load(QUrl(QStringLiteral("qrc:/Main.qml")));
    if (engine.rootObjects().isEmpty()) {
        qCritical() << "Could not load the Omawrite interface; resource available:"
                    << QFile::exists(QStringLiteral(":/Main.qml"));
        return -1;
    }

    QObject *window = engine.rootObjects().constFirst();
    backend.setParentWindow(qobject_cast<QWindow *>(window));

    RemoteOpener remoteOpener(&app);
    remoteOpener.registerService();
    QObject::connect(&remoteOpener, &RemoteOpener::openRequested, window,
                     [window](const QString &path) {
        QMetaObject::invokeMethod(window, "openExternalPath", Q_ARG(QVariant, path));
    });

    if (!argument.isEmpty() && !folderArgument) {
        if (argument.endsWith(QLatin1String(".pdf"), Qt::CaseInsensitive)) {
            const QVariant url = QUrl::fromLocalFile(argument);
            QMetaObject::invokeMethod(window, "requestOpen", Q_ARG(QVariant, url));
        } else {
            backend.openOrStartFile(QUrl::fromLocalFile(argument));
        }
    }

    return app.exec();
}
