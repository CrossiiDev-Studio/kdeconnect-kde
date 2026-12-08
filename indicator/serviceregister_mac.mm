/*
 * SPDX-FileCopyrightText: 2020 Weixuan XIAO <veyx.shaw@gmail.com>
 *
 * SPDX-License-Identifier: GPL-2.0-only OR GPL-3.0-only OR LicenseRef-KDE-Accepted-GPL
 */

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

#include <QFile>
#include <QProcess>
#include <QApplication>
#include <QTimer>

#include "daemon.h"

@interface KDEConnectSendFileService : NSObject
- (void)sendViaKDEConnect:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error;
@end

@interface KdeConnectWakeObserver : NSObject
- (void)workspaceDidWake:(NSNotification *)notification;
- (void)screensDidWake:(NSNotification *)notification;
@end

static KDEConnectSendFileService *sendFileService = nil;
static KdeConnectWakeObserver *wakeObserver = nil;

static void triggerLanRediscovery()
{
    // Delay slightly: interfaces may not be ready the instant screens/system wake.
    QTimer::singleShot(500, qApp, []() {
        if (Daemon::instance()) {
            Daemon::instance()->forceOnNetworkChange();
        }
    });
}

static void cleanup_service()
{
    if (wakeObserver != nil) {
        [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:wakeObserver];
        [wakeObserver release];
        wakeObserver = nil;
    }
    if (sendFileService != nil)
        [sendFileService release];

    sendFileService = nil;
}

void registerServices() {
    // LSUIElement apps with no windows are otherwise eligible for macOS automatic termination.
    [[NSProcessInfo processInfo] disableAutomaticTermination:@"kdeconnect"];
    [[NSProcessInfo processInfo] disableSuddenTermination];

    NSLog(@"Registering KDE Connect Send File Service");
    KDEConnectSendFileService *sendFileService = [[KDEConnectSendFileService alloc] init]; 
    qAddPostRoutine(cleanup_service);   // Remove after quit

    NSRegisterServicesProvider(sendFileService, @"SendViaKDEConnect");

    // Display sleep often drops the LAN link without login1 PrepareForSleep; rediscover on wake.
    wakeObserver = [[KdeConnectWakeObserver alloc] init];
    NSNotificationCenter *workspaceCenter = [[NSWorkspace sharedWorkspace] notificationCenter];
    [workspaceCenter addObserver:wakeObserver
                        selector:@selector(workspaceDidWake:)
                            name:NSWorkspaceDidWakeNotification
                          object:nil];
    [workspaceCenter addObserver:wakeObserver
                        selector:@selector(screensDidWake:)
                            name:NSWorkspaceScreensDidWakeNotification
                          object:nil];

    NSLog(@"KDE Connect Send File Service registered");
}

@implementation KdeConnectWakeObserver

- (void)workspaceDidWake:(NSNotification *)notification
{
    Q_UNUSED(notification);
    NSLog(@"KDE Connect: system wake -> LAN rediscovery");
    triggerLanRediscovery();
}

- (void)screensDidWake:(NSNotification *)notification
{
    Q_UNUSED(notification);
    NSLog(@"KDE Connect: screens wake -> LAN rediscovery");
    triggerLanRediscovery();
}

@end

@implementation KDEConnectSendFileService

- (void)sendViaKDEConnect:(NSPasteboard *)pboard userData:(NSString *)userData error:(NSString **)error {
    Q_UNUSED(userData);
    Q_UNUSED(error);

    NSAlert *alert = nil;
    // NSPasteboardTypeFileURL is first introduced in macOS 13, avoid to use it now
    NSArray *filePathArray = [pboard propertyListForType:NSFilenamesPboardType];
    for (NSString *path in filePathArray) {
        BOOL isDirectory = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory]) {
            if (!isDirectory) {
                if (QFile::exists(QCoreApplication::applicationDirPath() + QStringLiteral("/kdeconnect-handler"))) {
                    QProcess kdeconnect_handler;
                    kdeconnect_handler.setProgram(QCoreApplication::applicationDirPath() + QStringLiteral("/kdeconnect-handler"));
                    kdeconnect_handler.setArguments({QString::fromNSString(path)});
                    kdeconnect_handler.startDetached();
                } else {
                    alert = [[NSAlert alloc] init];
                    [alert setInformativeText:@"Cannot find kdeconnect-handler"];
                }
            } else {
                alert = [[NSAlert alloc] init];
                [alert setInformativeText:@"Cannot share a directory"];
            }
        }
        break;  // Now we only support single file sharing
    }

    if ([filePathArray count] < 1) {
        alert = [[NSAlert alloc] init];
        [alert setInformativeText:@"Cannot share selected item"];
    }

    if (alert) {
        [alert setMessageText:@"Share file failed"];
        [alert addButtonWithTitle:@"OK"];
        [alert setAlertStyle:NSAlertStyleCritical];
        [alert runModal];
        [alert release];
    }
}

@end