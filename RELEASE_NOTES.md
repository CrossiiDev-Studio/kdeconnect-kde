# Release Notes — CrossiiDev-Studio macOS Local Fixes

**Project:** [CrossiiDev-Studio/kdeconnect-kde](https://github.com/CrossiiDev-Studio/kdeconnect-kde)  
**Upstream:** [invent.kde.org/network/kdeconnect-kde](https://invent.kde.org/network/kdeconnect-kde) (also mirrored at [github.com/kde/kdeconnect-kde](https://github.com/kde/kdeconnect-kde))  
**Channel:** Debug / local macOS fixes build (not an official KDE release)  
**Date:** 2026-12-10 (quit/relaunch + Direct-TCP follow-up)

This fork packages local macOS stability and reconnect patches on top of upstream KDE Connect desktop sources. It is intended for Craft Debug builds on macOS. It is **not** an official KDE Connect release and is **not** submitted to invent.kde.org from this workflow.

Detailed technical write-up: [`.cursor/plans/macos-local-fixes-today.en.md`](.cursor/plans/macos-local-fixes-today.en.md)

---

## Highlights

- More reliable reconnect after display sleep and Wi-Fi churn (wake hooks; when unreachable, full LanLinkProvider hard-restart + direct TCP fallback).
- Fewer fatal crashes from ImageIO / KF6Notifications icon paths on macOS.
- Menubar indicator less likely to be silently killed by Automatic Termination (TAL).
- Private D-Bus session address applied in-process so the embedded daemon can start cleanly.
- Helper scripts for Craft Debug launch and continuous logging.
- Menubar tray icon loads from a bundled Qt resource (no missing Craft icon path).
- “Open app” launches `kdeconnect-app` from inside the `.app` bundle.
- Direct-TCP after hard-restart binds to the LAN interface and retries (avoids Qt “Host unreachable” while OS ping works).
- After Quit, the app can be started again (private dbus cleanup + Craft dbus path without relying only on a live `craftRoot` env).

---

## Changes

### Cannot relaunch after Quit

**Problem:** Closing the menubar app left orphan Craft `dbus-daemon` processes and/or an empty `/tmp/private_dbus_address`. Dock/Finder relaunch without Craft env could not find `dbus-daemon` and exited after ~15s.

**Changes:**

- Stronger `stopDBusDaemon` cleanup; resolve dbus via `craftRoot`/`KDEROOT`/local Craft fallback; kill stale private dbus on start.
- Debug script exports `craftRoot`/`KDEROOT` and kills orphan dbus; `Info.plist` `LSEnvironment` for Dock relaunch.

**Files:** `core/dbushelper.cpp`, `core/dbushelper.h`, `indicator/main.cpp`, `indicator/Info.plist`, `scripts/macos-debug/run-kdeconnect-debug.sh`

### Direct-TCP HostUnreachable after hard-restart

**Problem:** After display sleep, hard-restart + Direct-TCP failed instantly with Qt `NetworkError` (“Host unreachable”) even though the Pixel answered ping/TCP 1716. Only a full process restart restored mDNS/SSL.

**Changes:**

- Bind outbound `QSslSocket` to a same-subnet LAN IPv4 before `connectToHost` (skip lo0 / `127.x` aliases).
- Recreate the TCP `Server` on hard-restart; schedule staggered Direct-TCP + mDNS re-query attempts.
- Skip loopback interfaces when broadcasting UDP discovery.

**Files:** `core/backends/lan/lanlinkprovider.cpp`, `core/backends/lan/lanlinkprovider.h`

### Menubar icon missing / Open App broken (Craft Debug)

**Problem:** The indicator looked up `kdeconnectindicator.svg` via `AppLocalDataLocation`, but Craft’s macOS packager omits `share/icons` (and the `share/kdeconnect-icons` workaround was not in the `.app` Resources). Separately, `kdeconnect-app` installed only to Craft `bin/`, not `Contents/MacOS`, so OpenConfig’s `applicationDirPath()/kdeconnect-app` launch failed.

**Changes:**

- Embed `kdeconnectindicator.svg` in `icons/custom_icons.qrc` and load it from the resource in `indicatorhelper_mac.cpp` (GenericDataLocation fallback).
- On Apple, install `kdeconnect-app` with the same `Contents/MacOS` destination as the other helpers.

**Files:** `icons/custom_icons.qrc`, `indicator/indicatorhelper_mac.cpp`, `app/CMakeLists.txt`, `core/openconfig.cpp`

### Reconnect after sleep / network change

**Problem:** After display sleep or link drop, the process could stay alive with port 1716 open while discovery stayed stuck until a full app restart.

**Changes:**

- macOS wake hooks (`NSWorkspaceDidWake` / `ScreensDidWake`) call delayed `Daemon::forceOnNetworkChange()`.
- When LAN links are empty (stuck unreachable): full `LanLinkProvider` stop + recreate `MdnshDiscovery` + start (cold-start equivalent), then after 3s direct TCP reconnect using last known peer addresses for trusted devices.
- When already linked: soft UDP rebind + mDNS restart only (avoids tearing down a healthy session).
- Refresh mDNS announcer host addresses on each `startAnnouncing()`.

**Files:** `core/backends/lan/lanlinkprovider.cpp`, `core/backends/lan/lanlinkprovider.h`, `core/backends/lan/mdnsh_wrapper.cpp`, `core/backends/lan/mdnshdiscovery.cpp`, `indicator/serviceregister_mac.mm`

### Notification / alert ImageIO crashes

**Problem:** `SIGBUS` in ImageIO when KF6Notifications or native alerts loaded icons, killing the menubar process (daemon is in-process).

**Changes:**

- Skip notification pixmaps / icon names on macOS (notifications, desktop daemon simple notifications, telephony).
- On D-Bus startup failure, log with `qCritical` only — do not show `QMessageBox` (avoids NSAlert/ImageIO).

**Files:** `plugins/notifications/notification.cpp`, `daemon/desktop_daemon.cpp`, `plugins/telephony/telephonyplugin.cpp`, `indicator/main.cpp`

### Automatic Termination (TAL)

**Problem:** LSUIElement menubar apps can be terminated silently by macOS TAL with little useful crash evidence.

**Changes:**

- `NSSupportsAutomaticTermination` / `NSSupportsSuddenTermination` set to false in `indicator/Info.plist`.
- Runtime `disableAutomaticTermination` / `disableSuddenTermination` in `serviceregister_mac.mm`.

### Private D-Bus environment

**Problem:** `launchctl setenv` for the private bus did not update the current process environment, so Qt D-Bus could still see an invalid session.

**Change:** After setting launchctl env, also `qputenv` for `DBUS_LAUNCHD_SESSION_BUS_SOCKET` and `DBUS_SESSION_BUS_ADDRESS` in `core/dbushelper.cpp`.

### Debug tooling

New helpers under `scripts/macos-debug/` to launch the Craft Debug `/Applications/KDE Connect.app` with Craft library paths, `QT_LOGGING_RULES`, continuous append logging, and process detach so the app outlives the launching shell.

---

## How to run (macOS Craft Debug)

1. Build/install via [Craft](https://community.kde.org/Craft) into your CraftRoot and deploy `/Applications/KDE Connect.app` (or adjust script paths).
2. Start with logging:

```bash
./scripts/macos-debug/run-kdeconnect-debug.sh
tail -f ~/Library/Logs/kdeconnect-debug.log
```

Useful reconnect markers in logs / system log:

- `KDE Connect: screens wake -> LAN rediscovery`
- `Hard-restarting LanLinkProvider after network change` (stuck / no LAN links)
- `Outbound socket bound to ...` then `Direct reconnect` / `Stuck-unreachable reconnect attempt`
- `Restarting mDNS discovery after network change` (soft path while linked)
- `MDNS Discovered ...` then reachable again

---

## Known limitations

- Not an official KDE release; macOS remains community / best-effort relative to Linux.
- Notification banners on macOS may be text-only (icons intentionally skipped to avoid crashes).
- TCP keepalive can leave the UI looking “connected” for ~60s after the phone leaves Wi-Fi before reachability flips.
- Debug launch script defaults assume a local CraftRoot path; override or edit for other machines.
- Soft reconnect without the hard mDNS path can still occur in some cases; prefer verifying the log markers above after sleep.

---

## Suggested verification

- [ ] Start via `run-kdeconnect-debug.sh`; log shows daemon start
- [ ] Paired phone becomes `Reachable: true`
- [ ] Display sleep 1–3 minutes, then wake: rediscovery markers and reachable again without killing the app
- [ ] Wi-Fi toggle: disconnect then reconnect without app kill
- [ ] Phone notification / share: no ImageIO crash
- [ ] Long idle: process still alive (TAL disabled)
- [ ] Menubar shows KDE Connect tray icon (mask/template)
- [ ] Indicator menu → Open app starts `kdeconnect-app` UI

---

## License

Same as upstream KDE Connect: [GNU GPL v2](https://www.gnu.org/licenses/gpl-2.0.html) and [GNU GPL v3](https://www.gnu.org/licenses/gpl-3.0.html).
