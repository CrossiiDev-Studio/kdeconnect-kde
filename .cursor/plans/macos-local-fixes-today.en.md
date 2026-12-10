# macOS KDE Connect - Local Fixes (2026-12-08)

English summary of **all local changes** made in this checkout today.  
Companion (German / merge notes): [`macos-reconnect-local-fixes.plan.md`](./macos-reconnect-local-fixes.plan.md)

**Workspace:** `/Users/dominiklieger/_Apps/kdeconnect-kde`  
**Deploy target:** `/Applications/KDE Connect.app` (Craft Debug build)  
**Craft root:** `/Users/dominiklieger/_Apps/CraftRoot`  
**Policy:** Do **not** push or open MRs against **KDE upstream** (invent.kde.org). Publishing these fixes on the **CrossiiDev-Studio GitHub fork** is intentional and separate from upstream submission.

---

## Overview / problem

On macOS, the menubar KDE Connect app (LSUIElement; daemon embedded in-process) showed several related failures against a paired Pixel 9:

1. App silently disappearing or dying without a useful crash report.
2. Crashes (`EXC_BAD_ACCESS` / `SIGBUS` in ImageIO) when showing notifications or D-Bus error alerts.
3. Connection loss after display sleep / WLAN churn: process still alive, port 1716 listening, peer sometimes reachable via ping/`dns-sd`, but **no reconnect until full app restart**.
4. UI appearing "still connected" for up to ~60s after the phone leaves Wi-Fi (TCP keepalive latency).

Fixes below are grouped by issue. All are **uncommitted local patches** unless you choose to commit locally later.

---

## 1. Debug build + continuous logging

### Symptom
Stock/app launches without Craft library paths and without durable debug logs, so disconnects and crashes were hard to diagnose.

### Root cause
Craft Debug builds need CraftRoot `DYLD_*`, plugin, and QML paths. Double-clicking the `.app` alone is not enough. Agent/shell sessions can also reap background children if the process is not detached.

### What changed
Untracked tooling under `scripts/macos-debug/`:

| File | Role |
|------|------|
| `run-kdeconnect-debug.sh` | Sources Craft env, clears stale D-Bus env, starts `/Applications/KDE Connect.app`, appends logs |
| `detach-exec.py` | Double-fork + `setsid` so the app outlives the launching shell |
| `run-craft-build.sh` | Craft build helper |
| `finish-install.sh` / `status-build.sh` | Install/status helpers |

Log file: `~/Library/Logs/kdeconnect-debug.log`  
PID file: `~/Library/Logs/kdeconnect-debug.pid`

### Why it works
Same binary as the patched app, but with the runtime env Craft expects and continuous `QT_LOGGING_RULES` for `kdeconnect.*`.

### How to verify
```bash
/Users/dominiklieger/_Apps/kdeconnect-kde/scripts/macos-debug/run-kdeconnect-debug.sh
tail -f ~/Library/Logs/kdeconnect-debug.log
```
Expect a `===== KDE Connect debug start ... =====` banner and `Daemon start completed`.

---

## 2. Private D-Bus address in-process (`qputenv`)

### Symptom
Startup failures with invalid/missing D-Bus session; UI paths complaining that `org.kde.kdeconnect` is unknown while the embedded daemon is still coming up.

### Root cause
On macOS, `DBusHelper::startDBusDaemon()` writes the private bus path via `launchctl setenv`, but **the current process does not inherit that**. Qt's `QDBusConnection::sessionBus()` still saw a bad/empty env.

### What changed
`core/dbushelper.cpp` - after `setLaunchctlEnv(dbusAddress)`, also:

- `qputenv(DBUS_LAUNCHD_SESSION_BUS_SOCKET, ...)`
- `qputenv("DBUS_SESSION_BUS_ADDRESS", "unix:path=...")`

### Why it works
The indicator process that spawned the private `dbus-daemon` can connect immediately without relying on launchd env inheritance.

### How to verify
Clean start via debug script; log should show private D-Bus address and `Daemon start completed` without quitting on "Invalid env".

---

## 3. Remove startup `QMessageBox` (ImageIO SIGBUS)

### Symptom
Crash on D-Bus failure during startup: IPS stacks through NSAlert / ImageIO (`SIGBUS` at bad address / `0xbad4007` class failures).

### Root cause
`QMessageBox::critical` on macOS becomes a native alert. With incomplete Craft icon packaging, ImageIO can SIGBUS while loading alert icons - killing the whole process (indicator + embedded daemon).

### What changed
`indicator/main.cpp` - on D-Bus start failure, only `qCritical(...)` and return; no `QMessageBox`.

### Why it works
Avoids the native alert/ImageIO path entirely when startup already failed.

### How to verify
No new IPS from alert icon load. If D-Bus fails, process exits with a log line instead of a crash dialog.

---

## 4. Disable macOS Automatic Termination (TAL)

### Symptom
App process gone with no new crash report; system logs showed `_kLSApplicationWouldBeTerminatedByTALKey=1` and MenuBarAgent pending exit for `anon`/menubar apps.

### Root cause
LSUIElement apps with no windows are eligible for Automatic Termination / TAL. The menubar indicator looked "idle" to the system.

### What changed
- `indicator/Info.plist`: `NSSupportsAutomaticTermination` = false, `NSSupportsSuddenTermination` = false  
- `indicator/serviceregister_mac.mm`: `[[NSProcessInfo processInfo] disableAutomaticTermination:...]` and `disableSuddenTermination`

(Also ensure deployed `/Applications/KDE Connect.app/Contents/Info.plist` has the same keys after installs.)

### Why it works
Opts the process out of TAL/sudden termination so the menubar + embedded daemon can keep running without a dock window.

### How to verify
App stays alive for long idle periods; Activity Monitor still shows `KDE Connect`; no silent TAL kill. Log should keep receiving traffic without a new `debug start` banner.

---

## 5. Notification icon crashes (ImageIO / KF6Notifications)

### Symptom
IPS: `SIGBUS` in `PNGWritePlugin` / `CGImageDestinationFinalize` / `-[_NSConcreteUserNotification setContentImage:]`, often after a small payload download (notification icon) or battery-low path. Stacks through `kdeconnect_notifications` or `BatteryPlugin` -> `sendSimpleNotification`.

### Root cause
KF6Notifications on macOS encodes notification icons via ImageIO. Craft Debug packaging + that path can fatal SIGBUS. This killed the entire indicator process (daemon is in-process).

### What changed (macOS-only guards)

| File | Change |
|------|--------|
| `plugins/notifications/notification.cpp` | Skip `setPixmap`; text-only notifications |
| `daemon/desktop_daemon.cpp` | Skip `setIconName` in `sendSimpleNotification` and pairing confirmation |
| `plugins/telephony/telephonyplugin.cpp` | Skip call photo pixmap / icon name |

### Why it works
Notifications still fire as text; ImageIO `setContentImage` is not exercised for those paths.

### How to verify
- Phone notification with icon: Mac stays up; banner may be icon-less.  
- Battery-low via D-Bus `sendSimpleNotification(..., "battery-040")` or Android `ACTION_BATTERY_LOW`: no crash.  
- Note: `dumpsys battery set level` alone does **not** set `thresholdEvent=1`; use `am broadcast -a android.intent.action.BATTERY_LOW` (and reset `wasLowBattery` with `BATTERY_OKAY` if needed).

---

## 6. Reconnect fix (stuck discovery after sleep / WLAN)

### Symptom
After display sleep or link drop: app alive, UDP/TCP 1716 listening, Pixel sometimes pingable and visible to system `dns-sd`, but KDE Connect never logs `MDNS Discovered` / SSL until **full app restart**. `forceOnNetworkChange` alone often only broadcast UDP without recovering.

### Root cause
1. Linux `login1` PrepareForSleep/Wake in `LinkProvider` does nothing useful on macOS.  
2. Soft mDNS `onNetworkChange` (stop/start on the same Announcer/Discoverer) can leave `mdns.h` discovery silent after sleep - `dns-sd` still sees peers, but no `MDNS Discovered` (seen 2026-12-09 11:46-14:40).  
3. Cold start works because it builds a **new** `MdnshDiscovery`, binds UDP, listens TCP, then announces/queries - phone often connects inbound (`newTcpConnection`) before mDNS completes.  
4. Soft path never recreated those objects or the TCP listen stack.

### What changed

| File | Change |
|------|--------|
| `core/backends/lan/lanlinkprovider.cpp` / `.h` | macOS 500 ms debounce; if `m_links` empty: full stop + delete/new `MdnshDiscovery` + start; else soft UDP rebind + mDNS restart; cache last peer IPs; after 3s `reconnectTrustedPeersFromCache()` |
| `core/backends/lan/mdnsh_wrapper.cpp` | Refresh host addresses in `startAnnouncing()` |
| `core/backends/lan/mdnshdiscovery.cpp` | Keep stop/start restart (fallback / non-macOS soft path) |
| `indicator/serviceregister_mac.mm` | `NSWorkspaceDidWake` + `NSWorkspaceScreensDidWake` -> delayed `Daemon::forceOnNetworkChange()` |

### Why it works
When stuck unreachable, rediscovery now mirrors cold start (fresh mDNS objects + full LAN start). Direct TCP to last known peer IP covers the case where mDNS query still misses while the phone listens on 1716. Soft path while linked avoids dropping a healthy session on every wake.

### Log markers (fix path fired)
- `KDE Connect: screens wake -> LAN rediscovery` (NSLog / `log show`)
- `Hard-restarting LanLinkProvider after network change` (no LAN links)
- `Outbound socket bound to ...` then Direct-TCP / `Stuck-unreachable reconnect attempt`
- `Restarting mDNS discovery after network change` (soft path while linked)
- Ideally: `MDNS Discovered ...` / inbound `newTcpConnection` then `Reachable: true`

### How to verify
1. Connect Pixel.  
2. Close lid / display sleep 1-3 minutes, reopen.  
3. Confirm wake + mDNS restart lines, then reachable again **without** killing the app.  
4. Optional: toggle Wi-Fi; expect `Reachable: false` after keepalive (~60s), then recovery after network is back (possibly via wake/network-change path).

---

## Debug / logging setup (quick reference)

```bash
# Start patched app with Craft env + logging
/Users/dominiklieger/_Apps/kdeconnect-kde/scripts/macos-debug/run-kdeconnect-debug.sh

# Live logs
tail -f ~/Library/Logs/kdeconnect-debug.log

# Wake NSLog lines
log show --last 30m --predicate 'eventMessage CONTAINS "KDE Connect:" AND eventMessage CONTAINS "wake"' --style compact
```

Menubar-only app (no Dock icon). Check Activity Monitor, `netstat`/`nc` on 1716, or D-Bus `isReachable`.

Private D-Bus address is often written to `/tmp/private_dbus_address`.

Rebuild note: if `craft --compile` fails on Ninja vs existing Unix Makefiles cache, build targets with `make` in  
`CraftRoot/build/kde/applications/kdeconnect-kde/work/build` (`kdeconnectcore`, `kdeconnect-indicator`) and copy binary/dylib into `/Applications/KDE Connect.app` and CraftRoot `lib`/`Frameworks`.

---

## Upstream vs fork policy

- Do **not** push or open MRs against **invent.kde.org** / official KDE Connect from this casual workflow.
- The **CrossiiDev-Studio** GitHub fork may carry these macOS fixes, README, and release notes.
- When updating from upstream, merge/rebase carefully and re-apply or resolve conflicts (see German plan).

Upstream contribution, if ever desired, must be a separate intentional workflow.

---

## Suggested test checklist

- [ ] Start via `run-kdeconnect-debug.sh`; log shows daemon start  
- [ ] Pixel paired and `Reachable: true`; TCP to phone `:1716` established  
- [ ] Display sleep 1-3 min -> wake: `screens wake` + `Restarting mDNS` + reachable again  
- [ ] Wi-Fi off/on (Mac and/or phone): disconnect then reconnect without app kill  
- [ ] Phone notification / share: no ImageIO crash (icons may be missing)  
- [ ] No new `KDE Connect-*.ips` under `~/Library/Logs/DiagnosticReports/`  
- [ ] Long idle: process still alive (TAL disabled)

---

## File index (tracked local diffs)

| Path | Issues addressed |
|------|------------------|
| `scripts/macos-debug/*` (untracked) | Debug/logging |
| `core/dbushelper.cpp` | D-Bus env |
| `indicator/main.cpp` | Startup QMessageBox crash |
| `indicator/Info.plist` | TAL plist |
| `indicator/serviceregister_mac.mm` | TAL API + wake rediscovery |
| `plugins/notifications/notification.cpp` | Notification pixmap crash |
| `daemon/desktop_daemon.cpp` | Notification icon crash |
| `plugins/telephony/telephonyplugin.cpp` | Telephony icon crash |
| `core/backends/lan/mdnshdiscovery.cpp` | Hard mDNS restart |
| `core/backends/lan/lanlinkprovider.cpp` | UDP rebind + macOS debounce |
| `AGENTS.md` | Local-only agent policy |

Approximate tracked diff size (2026-12-08): on the order of **~130 insertions** across these files (exact numbers change as you edit).
