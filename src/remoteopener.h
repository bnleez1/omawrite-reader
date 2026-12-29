#pragma once

#include <QDBusConnection>
#include <QObject>
#include <QString>

// Forwards omawrite:// URIs to an already-running Omawrite window over the
// session bus, so clicking a note link opens a tab instead of a second app.
class RemoteOpener : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "io.omacom.omawrite.App")

public:
    static constexpr auto ServiceName = "io.omacom.omawrite";
    static constexpr auto ObjectPath = "/io/omacom/omawrite";
    static constexpr auto InterfaceName = "io.omacom.omawrite.App";

    explicit RemoteOpener(QObject *parent = nullptr,
                          const QDBusConnection &bus = QDBusConnection::sessionBus());
    ~RemoteOpener() override;

    bool registerService();
    static bool sendToRunningInstance(const QString &target,
                                      const QDBusConnection &bus = QDBusConnection::sessionBus());

public slots:
    Q_SCRIPTABLE bool openTarget(const QString &target);

signals:
    void openRequested(const QString &path);

private:
    QDBusConnection m_bus;
    bool m_registered = false;
};
