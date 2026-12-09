/*
 * SPDX-FileCopyrightText: 2019 Weixuan XIAO <veyx.shaw@gmail.com>
 *
 * SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
 */

#include "indicatorhelper.h"

#include <KLocalizedString>
#include <QApplication>
#include <QDebug>
#include <QFile>
#include <QIcon>
#include <QStandardPaths>

#include "serviceregister_mac.h"
#include <dbushelper.h>
#include <kdeconnectconfig.h>

IndicatorHelper::IndicatorHelper()
{
    registerServices();
}

IndicatorHelper::~IndicatorHelper()
{
}

void IndicatorHelper::systrayIconHook(KStatusNotifierItem &systray)
{
    // Prefer the Qt resource: Craft macOS packaging omits share/icons (and often
    // share/kdeconnect-icons) from the .app bundle, so AppLocalDataLocation lookup fails.
    QIcon icon;
    const QString resourceIcon = QStringLiteral(":/icons/kdeconnect/kdeconnectindicator.svg");
    if (QFile::exists(resourceIcon)) {
        icon = QIcon(resourceIcon);
    } else {
        const QString iconPathInBundle = QStringLiteral("kdeconnect-icons/hicolor/scalable/apps/kdeconnectindicator.svg");
        icon = QIcon(QStandardPaths::locate(QStandardPaths::GenericDataLocation, iconPathInBundle));
    }
    icon.setIsMask(true); // Make icon adapt to menu bar color
    systray.setIconByPixmap(icon);
}
