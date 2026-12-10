/**
 * SPDX-FileCopyrightText: 2014 Albert Vaca <albertvaka@gmail.com>
 *
 * SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
 */

#include "dbushelper.h"
#include "core_debug.h"

#include <QCoreApplication>
#include <QDebug>
#include <QFile>
#include <QFileInfo>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QUrl>

#include "kdeconnectconfig.h"

#ifdef Q_OS_MACOS
#include <KLocalizedString>
#include <QRegularExpression>
#include <QRegularExpressionMatch>
#include <QStandardPaths>
#include <QThread>
#endif

namespace DBusHelper
{

void filterNonExportableCharacters(QString &s)
{
    static QRegularExpression regexp(QStringLiteral("[^A-Za-z0-9_]"), QRegularExpression::CaseInsensitiveOption);
    s.replace(regexp, QLatin1String("_"));
}

#ifdef Q_OS_MACOS

const QString PrivateDbusAddr = QStringLiteral("unix:tmpdir=/tmp");
const QString PrivateDBusAddressPath = QStringLiteral("/tmp/private_dbus_address");
const QString DBUS_LAUNCHD_SESSION_BUS_SOCKET = QStringLiteral("DBUS_LAUNCHD_SESSION_BUS_SOCKET");

QProcess *m_dbusProcess = nullptr;

void setLaunchctlEnv(const QString &env)
{
    QProcess setLaunchdDBusEnv;
    setLaunchdDBusEnv.setProgram(QStringLiteral("launchctl"));
    setLaunchdDBusEnv.setArguments({QStringLiteral("setenv"), DBUS_LAUNCHD_SESSION_BUS_SOCKET, env});
    setLaunchdDBusEnv.start();
    setLaunchdDBusEnv.waitForFinished();
}

void unsetLaunchctlEnv()
{
    QProcess unsetLaunchdDBusEnv;
    unsetLaunchdDBusEnv.setProgram(QStringLiteral("launchctl"));
    unsetLaunchdDBusEnv.setArguments({QStringLiteral("unsetenv"), DBUS_LAUNCHD_SESSION_BUS_SOCKET});
    unsetLaunchdDBusEnv.start();
    unsetLaunchdDBusEnv.waitForFinished();
}

static QString craftPrefix()
{
    const QByteArray craftRoot = qgetenv("craftRoot"); // typically .../CraftRoot/craft
    if (!craftRoot.isEmpty()) {
        return QFileInfo(QString::fromLocal8Bit(craftRoot) + QLatin1String("/..")).absoluteFilePath();
    }
    const QByteArray kdeRoot = qgetenv("KDEROOT");
    if (!kdeRoot.isEmpty()) {
        return QString::fromLocal8Bit(kdeRoot);
    }
    // Local Craft Debug deploy fallback (CrossiiDev-Studio macOS builds).
    const QString localCraft = QStringLiteral("/Users/dominiklieger/_Apps/CraftRoot");
    if (QFile::exists(localCraft + QLatin1String("/bin/dbus-daemon"))) {
        return localCraft;
    }
    return {};
}

static void cleanupPrivateDBusArtifacts()
{
    unsetLaunchctlEnv();
    qunsetenv(DBUS_LAUNCHD_SESSION_BUS_SOCKET.toUtf8().constData());
    qunsetenv("DBUS_SESSION_BUS_ADDRESS");
    QFile::remove(PrivateDBusAddressPath);
}

void stopDBusDaemon()
{
    if (m_dbusProcess != nullptr) {
        const qint64 pid = m_dbusProcess->processId();
        m_dbusProcess->terminate();
        if (!m_dbusProcess->waitForFinished(3000)) {
            m_dbusProcess->kill();
            m_dbusProcess->waitForFinished(2000);
        }
        delete m_dbusProcess;
        m_dbusProcess = nullptr;
        // Belt-and-suspenders: SIGTERM to parent sometimes leaves the child reparented to launchd.
        if (pid > 0) {
            QProcess::execute(QStringLiteral("kill"), {QStringLiteral("-TERM"), QString::number(pid)});
        }
    }
    cleanupPrivateDBusArtifacts();
}

int startDBusDaemon()
{
    if (m_dbusProcess) {
        return 0;
    }

    qAddPostRoutine(stopDBusDaemon);

    // Always clear stale launchctl/env/address from a previous quit that skipped cleanup.
    cleanupPrivateDBusArtifacts();

    const QString prefix = craftPrefix();
    // Previous SIGTERM/pkill exits often leave Craft private dbus-daemons reparented to launchd.
    if (!prefix.isEmpty()) {
        QProcess::execute(QStringLiteral("pkill"), {QStringLiteral("-f"), prefix + QLatin1String("/bin/dbus-daemon --print-address")});
    }
    QStringList dbusSearchPaths = {QCoreApplication::applicationDirPath()};
    if (!prefix.isEmpty()) {
        dbusSearchPaths << prefix + QLatin1String("/bin");
    }
    QString dbusDaemonExecutable = QStandardPaths::findExecutable(QStringLiteral("dbus-daemon"), dbusSearchPaths);
    if (dbusDaemonExecutable.isEmpty()) {
        dbusDaemonExecutable = QStandardPaths::findExecutable(QStringLiteral("dbus-daemon"));
    }

    QString kdeconnectDBusConfiguration = QStandardPaths::locate(QStandardPaths::AppDataLocation, QStringLiteral("dbus-1/session.conf"));
    if (kdeconnectDBusConfiguration.isEmpty() && !prefix.isEmpty()) {
        kdeconnectDBusConfiguration = prefix + QLatin1String("/share/dbus-1/session.conf");
    }

    if (dbusDaemonExecutable.isEmpty() || !QFile::exists(dbusDaemonExecutable)) {
        qCCritical(KDECONNECT_CORE) << "dbus-daemon not found. Set craftRoot/KDEROOT or install dbus into the app bundle.";
        return -1;
    }
    if (kdeconnectDBusConfiguration.isEmpty() || !QFile::exists(kdeconnectDBusConfiguration)) {
        qCCritical(KDECONNECT_CORE) << "dbus session.conf not found at" << kdeconnectDBusConfiguration;
        return -1;
    }

    // Truncate address file for the new daemon stdout
    {
        QFile privateDBusAddressFile(PrivateDBusAddressPath);
        if (!privateDBusAddressFile.open(QFile::WriteOnly | QFile::Truncate)) {
            qCCritical(KDECONNECT_CORE) << "Cannot prepare private dbus address file";
            return -1;
        }
    }

    m_dbusProcess = new QProcess();
    m_dbusProcess->setUnixProcessParameters(QProcess::UnixProcessFlag::CloseFileDescriptors);
    m_dbusProcess->setProgram(dbusDaemonExecutable);
    m_dbusProcess->setArguments({QStringLiteral("--print-address"),
                                 QStringLiteral("--nofork"),
                                 QStringLiteral("--config-file"),
                                 kdeconnectDBusConfiguration,
                                 QStringLiteral("--address"),
                                 PrivateDbusAddr});
    m_dbusProcess->setWorkingDirectory(QCoreApplication::applicationDirPath());
    m_dbusProcess->setStandardOutputFile(PrivateDBusAddressPath);
    m_dbusProcess->start();
    if (!m_dbusProcess->waitForStarted(5000)) {
        qCCritical(KDECONNECT_CORE) << "Failed to start dbus-daemon:" << m_dbusProcess->errorString() << dbusDaemonExecutable;
        delete m_dbusProcess;
        m_dbusProcess = nullptr;
        cleanupPrivateDBusArtifacts();
        return -1;
    }

    QFile dbusAddressFile(PrivateDBusAddressPath);

    if (!dbusAddressFile.open(QFile::ReadOnly | QFile::Text)) {
        qCCritical(KDECONNECT_CORE) << "Private DBus enabled but error read private dbus address conf";
        stopDBusDaemon();
        return -1;
    }

    QTextStream in(&dbusAddressFile);

    qCDebug(KDECONNECT_CORE) << "Waiting for private dbus";

    int retry = 0;
    QString addr = in.readLine();
    while (addr.length() == 0 && retry < 150) {
        qCDebug(KDECONNECT_CORE) << "Retry reading private DBus address";
        QThread::msleep(100);
        retry++;
        // Re-open: QFile may not see appended stdout without seek
        dbusAddressFile.seek(0);
        addr = in.readLine(); // Read until first not empty line
    }

    if (addr.length() == 0) {
        qCCritical(KDECONNECT_CORE) << "Private DBus enabled but read private dbus address failed";
        stopDBusDaemon();
        return -2;
    }

    qCDebug(KDECONNECT_CORE) << "Private dbus address: " << addr;

    QRegularExpressionMatch path;
    if (!addr.contains(QRegularExpression(QStringLiteral("path=(?<path>/tmp/dbus-[A-Za-z0-9]+)")), &path)) {
        qCCritical(KDECONNECT_CORE) << "Fail to parse dbus address";
        stopDBusDaemon();
        return -3;
    }

    QString dbusAddress = path.captured(QStringLiteral("path"));
    qCDebug(KDECONNECT_CORE) << "DBus address: " << dbusAddress;
    if (dbusAddress.isEmpty()) {
        qCCritical(KDECONNECT_CORE) << "Fail to extract dbus address";
        stopDBusDaemon();
        return -4;
    }

    setLaunchctlEnv(dbusAddress);
    // Current process does not inherit launchctl setenv; Qt needs the socket in-process too.
    const QByteArray socketPath = QFile::encodeName(dbusAddress);
    qputenv(DBUS_LAUNCHD_SESSION_BUS_SOCKET.toUtf8().constData(), socketPath);
    QByteArray sessionBusAddress = QByteArrayLiteral("unix:path=");
    sessionBusAddress += socketPath;
    qputenv("DBUS_SESSION_BUS_ADDRESS", sessionBusAddress);

    if (!QDBusConnection::sessionBus().isConnected()) {
        qCCritical(KDECONNECT_CORE) << "Invalid env:" << dbusAddress;
        stopDBusDaemon();
        return -5;
    }

    qCDebug(KDECONNECT_CORE) << "Private D-Bus daemon launched and connected.";
    return 0;
}

#endif // Q_OS_MACOS

} // namespace DBusHelper
