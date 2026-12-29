#include "remoteopener.h"

#include "backend.h"

#include <QDBusMessage>
#include <QDBusReply>

RemoteOpener::RemoteOpener(QObject *parent, const QDBusConnection &bus)
    : QObject(parent), m_bus(bus) {}

RemoteOpener::~RemoteOpener() {
    if (m_registered && m_bus.isConnected()) {
        m_bus.unregisterObject(QString::fromLatin1(ObjectPath));
        m_bus.unregisterService(QString::fromLatin1(ServiceName));
    }
}

bool RemoteOpener::registerService() {
    if (m_registered || !m_bus.isConnected())
        return m_registered;

    if (!m_bus.registerObject(QString::fromLatin1(ObjectPath), this,
                              QDBusConnection::ExportScriptableSlots)) {
        return false;
    }

    if (!m_bus.registerService(QString::fromLatin1(ServiceName))) {
        m_bus.unregisterObject(QString::fromLatin1(ObjectPath));
        return false;
    }

    m_registered = true;
    return true;
}

bool RemoteOpener::sendToRunningInstance(const QString &target, const QDBusConnection &bus) {
    if (!bus.isConnected() || target.trimmed().isEmpty())
        return false;

    QDBusMessage call = QDBusMessage::createMethodCall(
        QString::fromLatin1(ServiceName),
        QString::fromLatin1(ObjectPath),
        QString::fromLatin1(InterfaceName),
        QStringLiteral("openTarget"));
    call << target;

    const QDBusReply<bool> reply(bus.call(call, QDBus::Block, 500));
    return reply.isValid() && reply.value();
}

bool RemoteOpener::openTarget(const QString &target) {
    const QString path = Backend::resolveOpenTarget(target);
    if (path.isEmpty())
        return false;
    emit openRequested(path);
    return true;
}
