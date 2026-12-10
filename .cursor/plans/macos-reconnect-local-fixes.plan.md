# macOS KDE Connect - lokale Fixes (kein Upstream-Push)

Stand: 2026-12-08  
Workspace: `/Users/dominiklieger/_Apps/kdeconnect-kde`  
Branch: `master` (tracking `origin/master`), **alles uncommitted / lokal**  
Basis-HEAD (ohne lokale Patches): siehe `git log -1` (z.B. `b7ffcd99e` Sync po/docbooks)

> Zweck: Dokumentation fuer dich, um nach Upstream-Updates lokal weiter zu mergen.  
> **Nicht** fuer Merge Requests / Push. Siehe AGENTS.md.

---

## 1. Problem / Symptome

- Verbindung Mac <-> Pixel 9 bricht ab (Display-Sleep, WLAN-Toggle, laengere Idle-Zeit).
- Mac-App wirkt manchmal tot (Menueleiste / kein Dock-Icon = LSUIElement).
- Nach Link-Drop: App laeuft noch, Port 1716 offen, Pixel per Ping/TCP erreichbar und `dns-sd` sieht `_kdeconnect._udp` - aber **kein Reconnect**, bis App-Neustart.
- Zusaetzlich Crashes (SIGBUS) beim Anzeigen von Notifications mit Icons (File-Transfer / Battery-Low).

---

## 2. Root Causes (gefunden)

| Thema | Ursache | Symptom |
|-------|---------|---------|
| **TAL / Automatic Termination** | LSUIElement-App ohne Fenster; macOS setzt `_kLSApplicationWouldBeTerminatedByTALKey=1` und beendet still | App tot ohne frischen Crash-Report |
| **QMessageBox / ImageIO** | D-Bus-Fehlerdialog -> NSAlert -> ImageIO SIGBUS (Craft Debug, unvollstaendige Icons) | Crash beim Start bei kaputtem D-Bus |
| **KF6Notifications / ImageIO** | `setPixmap` / `setIconName` -> `setContentImage` -> PNGWritePlugin SIGBUS | Crash nach Notification-Icon / Battery-Low |
| **Stuck mDNS Discovery** | Soft-`onNetworkChange` (stop/start auf denselben mdns.h-Objekten) bleibt stumm; Cold-Start baut frische Objekte + TCP/UDP neu; Linux-`login1` fehlt auf macOS | `screens wake`/`Restarting mDNS` ohne `MDNS Discovered`; App-Neustart fixt sofort (2026-12-09) |
| **Direct-TCP HostUnreachable** | Nach Hard-Restart: Qt `connectToHost` ohne lokalen Bind → oft falsche Source (z.B. lo0-Alias `127.25.x`); OS-Ping/nc via en0 ok, Qt ~5ms `NetworkError`; Cold-Start waehlt Route frisch | Hard-Restart + Direct-TCP scheitern stundenlang trotz erreichbarem Pixel (2026-12-10) |
| **Keepalive-Latenz** | TCP Keepalive ~30s + 3x10s (~60s), bis dead peer erkannt wird | UI zeigt noch "Connected" / `isReachable=true` obwohl Ping tot (BUG 476747) |

Unterscheide immer: **gekoppelt (paired)** vs **verbunden (reachable)**.

---

## 3. Reconnect-Fix (Kern)

Ziel: Nach Wake / Network-Change Discovery **hart** neu starten (wie nach App-Neustart), nicht nur UDP-Broadcast.

### Geaenderte Dateien

1. **`core/backends/lan/lanlinkprovider.cpp` / `.h`**  
   - macOS Debounce 500 ms  
   - Wenn `m_links` leer: **Hard-Restart** = `onStop` + neues `MdnshDiscovery` + neues `Server` + `onStart`  
   - Wenn Links aktiv: Soft UDP-Rebind + mDNS-Restart  
   - Cache letzte Peer-IPs; gestaffelte Retries (1.5/4/8/15s): mDNS-Requery + Direct-TCP  
   - Outbound `QSslSocket` auf macOS an LAN-IPv4 (gleiche Subnetz) binden vor `connectToHost`  
   - UDP-Broadcast: Loopback-Interfaces/`127.x`-Aliase ueberspringen

2. **`core/backends/lan/mdnsh_wrapper.cpp`**  
   - `startAnnouncing()` ruft `detectHostAddresses()` auf

3. **`core/backends/lan/mdnshdiscovery.cpp`**  
   - Fallback: `onStop(); onStart();`

4. **`indicator/serviceregister_mac.mm`**  
   - Wake-Hooks -> `forceOnNetworkChange()`; TAL disable

### Warum das hilft

Soft-mDNS blieb trotz Wake/Broadcast stumm (`dns-sd` sah Pixel). App-Neustart half, weil frische mDNS-Objekte + UDP/TCP-Start die Phone-Inbound-Connection ausloesten. Hard-Restart ohne Prozess-Kill bildet das nach; Direct-TCP deckt den Rest ab.

### Log-Marker (Fix-Pfad aktiv)

- `KDE Connect: screens wake -> LAN rediscovery`
- `Hard-restarting LanLinkProvider after network change`
- `Outbound socket bound to QHostAddress("192.168.178.x")`
- `Stuck-unreachable reconnect attempt after … ms`
- `Direct reconnect to trusted device ...`
- Soft: `Restarting mDNS discovery after network change`
- ideal: `MDNS Discovered` / `newTcpConnection` / `Reachable: true`

---

## 4. Weitere lokale Workarounds (getrennt vom Reconnect-Fix)

### 4.1 Crash-Schutz Notifications / Alerts

| Datei | Aenderung |
|-------|-----------|
| `indicator/main.cpp` | Kein `QMessageBox` bei D-Bus-Fail; nur `qCritical` |
| `plugins/notifications/notification.cpp` | macOS: kein `setPixmap` (text-only) |
| `daemon/desktop_daemon.cpp` | macOS: kein `setIconName` in `sendSimpleNotification` / Pairing |
| `plugins/telephony/telephonyplugin.cpp` | macOS: kein Call-Icon/Pixmap |

Ursache: KF6Notifications + ImageIO SIGBUS im Craft-Debug-Build.

### 4.2 D-Bus / Lifecycle

| Datei | Aenderung |
|-------|-----------|
| `core/dbushelper.cpp` | Nach `setLaunchctlEnv`: auch `qputenv` fuer `DBUS_LAUNCHD_SESSION_BUS_SOCKET` und `DBUS_SESSION_BUS_ADDRESS` (Prozess erbt launchctl sonst nicht) |
| `indicator/Info.plist` | `NSSupportsAutomaticTermination` / `SuddenTermination` = false |

### 4.3 Debug-Scripts (untracked: `scripts/macos-debug/`)

| Script | Rolle |
|--------|--------|
| `run-kdeconnect-debug.sh` | Startet `/Applications/KDE Connect.app` mit Craft-Env + Logging nach `~/Library/Logs/kdeconnect-debug.log` |
| `detach-exec.py` | Double-fork, damit Agent-/Shell-Sessions die App nicht mitreissen |
| `run-craft-build.sh` / `finish-install.sh` / `status-build.sh` | Build/Install-Helfer |

Deploy-Ziel Debug-Build: `/Applications/KDE Connect.app` (+ CraftRoot libs).  
Craft-Root: `/Users/dominiklieger/_Apps/CraftRoot`.

Hinweis: `craft --compile` kann an Generator Ninja vs. bestehendem Makefile scheitern; dann gezielt:
`make -C .../work/build kdeconnectcore kdeconnect-indicator` und Dylibs/Binary nach `/Applications` + CraftRoot kopieren.

---

## 5. Debug-Build starten / Logs

```bash
/Users/dominiklieger/_Apps/kdeconnect-kde/scripts/macos-debug/run-kdeconnect-debug.sh
```

```bash
tail -f ~/Library/Logs/kdeconnect-debug.log
# optional:
log show --last 30m --predicate 'eventMessage CONTAINS "KDE Connect:" AND eventMessage CONTAINS "wake"' --style compact
```

Menueleisten-App: **kein Dock-Icon**. Pruefen: Activity Monitor / Port 1716 / D-Bus `isReachable`.

Private D-Bus: Adresse oft in `/tmp/private_dbus_address` (vom App-Start).

---

## 6. Bei Upstream-Update lokal mergen / rebasen

Empfohlener Ablauf (kein Push):

1. **Backup der Patches** (falls Working Tree dirty):
   ```bash
   cd /Users/dominiklieger/_Apps/kdeconnect-kde
   git diff > ~/Desktop/kdeconnect-macos-local-$(date +%Y%m%d).patch
   # untracked scripts separat kopieren oder in Patch nicht enthalten
   cp -a scripts/macos-debug ~/Desktop/kdeconnect-macos-debug-scripts-$(date +%Y%m%d)
   ```

2. **Upstream holen** (nur fetch/pull lokal):
   ```bash
   git fetch origin
   git stash push -u -m "macos-local-fixes"   # inkl. untracked wenn gewuenscht
   git pull --rebase origin master            # oder: merge
   git stash pop
   ```

3. **Konfliktrisiken (hoch bei):**
   - `lanlinkprovider.cpp` / `mdnshdiscovery.cpp` (LAN/mDNS Upstream-Arbeit)
   - `serviceregister_mac.mm` / `indicator/main.cpp`
   - `desktop_daemon.cpp` / Notifications-Plugins
   - `dbushelper.cpp`

4. **Nach Merge:** Debug-Build neu bauen, nach `/Applications` deployen, Reconnect-Checkliste (unten) fahren.

5. Alternative: eigene **lokale Branch** nur auf dem Rechner (`git checkout -b local/macos-fixes`) und Upstream in diese Branch mergen - weiterhin ohne Push.

---

## 7. Was NICHT gepusht / als MR soll

Laut **AGENTS.md**:

- Keine voll-/ueberwiegend AI-engineerten MRs.
- Kein `git push` / kein automatisches MR ohne explizite User-Freigabe (Ban-Risiko).
- Craft-/Debug-Workarounds (ImageIO Icons aus, TAL-Plist) sind macOS-Debug-spezifisch und brauchen menschliche Design-Entscheidung vor Upstream.
- Reconnect-Fix (Wake + hartes mDNS) koennte upstream-interessant sein - aber nur nach Review/Plan durch dich und Maintainer-Regeln, nicht als Auto-MR.

Diese Datei ist **lokale** Roadmap/Notiz, kein MR-Text.

---

## 8. Test-Checkliste

- [ ] App starten via `run-kdeconnect-debug.sh`
- [ ] Pixel paired + `Reachable: true`, TCP 1716 ESTABLISHED
- [ ] **Display-Sleep** 1-3 Min, aufklappen  
      Log: `screens wake` -> `Restarting mDNS` -> ideal `MDNS Discovered` / `Reachable: true`
- [ ] **Mac-WLAN** aus/an; Reachable false (nach Keepalive ~60s) dann true
- [ ] **Pixel-WLAN** aus/an (haerter fuer Phone-seitig)
- [ ] Notification vom Pixel (ohne Crash; Icons ggf. text-only)
- [ ] Battery-Low nur mit `ACTION_BATTERY_LOW` testen (nicht nur `dumpsys set level`)
- [ ] Kein neuer IPS unter `~/Library/Logs/DiagnosticReports/` fuer `KDE Connect`

---

## 9. Aktueller Git-Stand (Snapshot 2026-12-08)

**Modified (9):**

- `core/backends/lan/lanlinkprovider.cpp`
- `core/backends/lan/mdnshdiscovery.cpp`
- `core/dbushelper.cpp`
- `daemon/desktop_daemon.cpp`
- `indicator/Info.plist`
- `indicator/main.cpp`
- `indicator/serviceregister_mac.mm`
- `plugins/notifications/notification.cpp`
- `plugins/telephony/telephonyplugin.cpp`

**Untracked:**

- `scripts/macos-debug/` (detach-exec.py, run-kdeconnect-debug.sh, run-craft-build.sh, finish-install.sh, status-build.sh)
- diese Plan-Datei unter `.cursor/plans/` (ggf. in `.gitignore` von Cursor - lokal behalten)

Diff-Umfang ca. **+112 / -13** Zeilen in den 9 tracked Dateien.

---

## 10. Kurz: Datei -> Kategorie

| Datei | Kategorie |
|-------|-----------|
| `mdnshdiscovery.cpp`, `lanlinkprovider.cpp`, Wake-Teil `serviceregister_mac.mm` | **Reconnect-Fix** |
| TAL in `Info.plist` + `disableAutomaticTermination` in `serviceregister_mac.mm` | Lifecycle / TAL |
| `dbushelper.cpp`, QMessageBox-Entfernung `main.cpp` | D-Bus Start |
| `notification.cpp`, `desktop_daemon.cpp`, `telephonyplugin.cpp` | ImageIO Crash-Workaround |
| `scripts/macos-debug/*` | Lokale Debug-Toolchain |
