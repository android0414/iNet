<div align="center">

<img src="docs/design/app-icon.png" width="160" alt="iNet icon" />

# iNet

### Nativer macOS-Paketmitschnitt- und Netzwerk-Debugging-Proxy

**Nativ mit SwiftUI entwickelt, mit integriertem MCP-Server und Plugin-System**

**Kostenlos & Open Source**

> Capture / HTTPS-Entschlüsselung / Mock / Breakpoints / Bandbreitenbegrenzung in einer App. Integriertes MCP lässt Agenten wie Claude Code und Codex Capturedaten direkt lesen und schreiben und Parameter-Schalter, Case-Rotation sowie kombinierte Szenarien orchestrieren. Das Plugin-System unterstützt integrierte Swift-Plugins und externe Prozess-Plugins.

[![Platform](https://img.shields.io/badge/Platform-macOS%2014%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%205.10-F05138?logo=swift&logoColor=white)](https://swift.org)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-2F73BD)](https://developer.apple.com/swiftui/)
[![Version](https://img.shields.io/badge/Version-0.3.53-blue)](https://github.com/android0414/iNet)
[![Free & Open Source](https://img.shields.io/badge/Free%20%26%20Open%20Source-2EA44F?logo=opensourceinitiative&logoColor=white)](./LICENSE)
[![Tests](https://img.shields.io/badge/Tests-125%20passing-brightgreen)](https://github.com/android0414/iNet)

[中文](./README.md) · [English](./README.en.md) · [日本語](./README.ja.md) · [한국어](./README.ko.md) · **Deutsch** · [Français](./README.fr.md)

[Benutzerhandbuch](docs/使用说明.md) · [Spezifikation](docs/说明文档.md) · [Architektur](docs/架构文档.md) · [MCP-Anleitung](docs/mcp-mock.md) · [Plugin-SDK](docs/plugin-sdk.md)

</div>

---

## Was ist iNet

iNet ist ein **lokaler Netzwerk-Debugging-Proxy für macOS-Entwickler**. In einem nativen Fenster erfassen Sie Traffic, entschlüsseln HTTPS per Man-in-the-Middle, analysieren Requests und Responses, mappen lokal oder remote, bedienen Mocks, debuggen mit Breakpoints, wiederholen Requests und erweitern alles mit Plugins. Zudem ist ein **integrierter MCP-Server** enthalten, mit dem Agenten wie Claude Code oder Codex Capturedaten lesen sowie Mock-Daten erzeugen und umschalten können.

- 🖥 **Nativ**：SwiftUI + AppKit, kein Electron, keine Laufzeitabhängigkeiten von Drittanbietern
- 🆓 **Kostenlos & Open Source**：MIT-Lizenz – völlig kostenlos, keine In-App-Käufe, Abos oder Konten; Quellcode und Installer sind öffentlich
- 🧭 **Ziehbarer Arbeitsbereich**：Drei Spalten plus ziehbare Inspektoren, Standardverhältnis 21,6 % / 25,7 % / 52,7 %
- 🔒 **HTTPS-MITM-Entschlüsselung**：automatisch erzeugte Root-CA, dynamische Zertifikate pro Host, QR-Code in der App für die Zertifikatsinstallation auf dem Smartphone
- 📱 **Smartphone-Erfassung sofort nutzbar**：Standard-Listener `0.0.0.0:9090`, IP und Port eintragen und loslegen; HTTP benötigt kein Zertifikat
- 🧪 **Vollständige Debugging-Werkzeuge**：Map Local / Map Remote / Netzwerkbedingungen / Breakpoints / Compose & Replay / HAR-Import und -Export
- 🤖 **MCP × Mock**：integrierter Streamable-HTTP-MCP-Server; Agenten durchsuchen Captures, exportieren zwei Dateien und steuern Parameter-Schalter, Case-Rotation und Szenarien
- 🔌 **Plugin-System mit zwei Wegen**：integrierte Swift-Plugins + externe Prozess-Plugins (`plugin.json` + stdin/stdout JSON), Beispiele und Vorlagen per Ein-Klick-Installation
- 🎨 **Dunkel / Systemeinstellung**：standardmäßig dunkel; JSON-Codeansicht mit Zeilennummern, Faltung, Suche und JSONPath

---

## Vorschau

| Arbeitsbereich (dunkel) | Arbeitsbereich (hell) |
| --- | --- |
| ![Dark](docs/design/ui-mockup.png) | ![Light](docs/design/ui-mockup-light.png) |

| Request-/Response-Inspektor | JSON-Codeansicht |
| --- | --- |
| ![Detail](docs/design/detail-summary.png) | ![JSON](docs/design/json-body-editor.png) |

| Plugin-Center und MCP | MCP-Anleitung | Plugin-Erweiterungsanleitung |
| --- | --- | --- |
| ![Plugins](docs/design/mcp-plugin.png) | ![MCP Guide](docs/design/mcp-guide.png) | ![Plugin Guide](docs/design/plugin-extension-guide.png) |

Alle 36 Screenshots finden Sie in [`docs/design/`](docs/design/).

---

## Funktionen

### Proxy und Erfassung

- Lokaler HTTP/HTTPS-Proxy, standardmäßig LAN-Listener `0.0.0.0:9090`, umschaltbar auf `127.0.0.1` oder eigenen Port (Werkzeuge → Proxy-Port ändern… Live-Umschaltung)
- HTTPS-MITM：erzeugt beim ersten Start die PacketLens Root CA und stellt pro CONNECT-Host dynamisch ein Host-Zertifikat aus
- Upstream-TLS prüft gegen den System-Vertrauensspeicher (**Serverzertifikatsprüfung wird nie deaktiviert**)
- HTTP/1.1-Persistentverbindungen mit Wiederverwendung der Upstream-Verbindung
- Streaming-Weitergabe mit `Content-Length` / `Chunked` / `Connection-Close` und begrenzter Vorschau (Standard 512 KB)
- gzip-/deflate-Dekompression für Anzeige und Plugin-Eingabe
- CONNECT-Tunnel-Passthrough und SSL-Bypass-Liste (Wildcards wie `*.example.com`)
- WebSocket-Handshake-Erfassung und bidirektionale Byte-Weitergabe nach 101
- Client-App-Erkennung via `lsof`, Client-Adresse und Upstream-IP werden protokolliert
- Mehrdimensionale Filter：App, Domain/IP, Pfad, Inhaltstyp, Statuscode

### Arbeitsbereich und Inspektor

- Ziehbare Drei-Spalten-Ansicht：Seitenleiste / Flow-Liste + Auswahlübersicht / Detail-Inspektor
- Flows nach Host gruppiert, Spalten：Statuspunkt · ID · Pfad · Client · Methode · Zustand · Status · Zeit · Dauer · Request · Response
- Klick auf eine Spaltenüberschrift sortiert (standardmäßig neueste zuerst); die Pfadspalte zeigt nur den Pfad und passt die Breite an, bei enger Spalte horizontales Scrollen
- **Neuester Flow automatisch ausgewählt**：folgt immer dem neuesten Request bis zur manuellen Auswahl, rastet bei Auswahl ein und kehrt nach Leeren, Filtern oder Löschen zurück
- **Mehrfachauswahl und Stapelaktionen**：`⌘`-Klick, `Shift`-Bereich, `⌘A` alle, `⌘⌫` löschen, `Esc` beenden; Rechtsklick für Export oder Löschen
- Auswahlübersicht：Methoden-/Status-/Schema-Badges, Host:Port, URL, Schnellaktionen, Dauer-/Größen-/Client-/IP-Chips und Feldraster
- Request-Inspektor：`Header` / `Query` / `Body` / `Form` / `Raw` / `TreeView` / `Summary` / `Comment`
- Response-Inspektor standardmäßig **Body**, umschaltbar auf `Header` / `Raw` / `TreeView` / `Summary`
- Form- und Multipart-Bodies in Standard-Boundary-Darstellung; TreeView wechselt bei Formularen zur Schlüssel-Wert-Tabelle
- **JSON-Codeansicht**：Zeilennummern, Syntaxhervorhebung, standardmäßig vollständig aufgeklappt, faltbar, inkrementelles Rendern, freie Auswahl über mehrere Zeilen mit `⌘C`, Feld-/Wertsuche mit Sprung und Live-JSONPath-Leiste unten
- Schlüssel-Wert-Tabellen und TreeView：Rechtsklick kopiert Schlüssel oder Wert; Objekte/Arrays kopieren das Teilbaum-JSON
- Seitenleiste **Angeheftet** unterstützt angeheftete Hosts/IPs und URLs; angeheftete URLs erscheinen als eigene Einträge mit standardmäßig eingeklappten Unterpfaden
- Filterfeld für Domain/IP in der Seitenleiste akzeptiert Domains, IPv4/IPv6, Ports und vollständige URLs
- Compose & Replay：Methode und URL, Header/Query/Body/Form/Raw mit Zwei-Wege-Synchronisation, Vorlagenmenü, `⌘↩` zum Senden

### Mapping, Mock und Breakpoints

- **Map Local**：Datei / HTTP-Nachricht / Verzeichnis / Inline-Body; Verzeichnis-Mapping blockiert `..`, URL-kodiertes Traversal und Symlink-Ausbrüche
- **Map Remote**：Schema, Host, Port, Pfad und Query umschreiben; Host wird standardmäßig umgeschrieben, optional bleibt der ursprüngliche Host-Header erhalten
- **Netzwerkbedingungen**：100 % Paketverlust, schlechte/langsame/mittlere Netze, 2G/3G/4G/Wi-Fi-Presets sowie eigene Bandbreite, Latenz und Verlustrate
- **Breakpoints**：Request-/Response-Phasen, Wildcard-Matching, Request oder Response bearbeitbar, `Continue ⌘.` / `Abort ⌘\` / `Execute ⌘↩`
- **HAR-Import und -Export**：Export aller, ausgewählter oder pfadbezogener Flows; integrierter HAR-1.2-Parser kompatibel mit iNet und gängigen Formaten wie Chrome / Safari / Charles; registriert den Dokumenttyp `.har`, sodass Finder Dateien direkt mit iNet öffnet

### MCP (Model Context Protocol)

Das integrierte `MCP Server`-Plugin stellt Streamable-HTTP-MCP unter `http://127.0.0.1:9100/mcp` bereit:

| Kategorie | Werkzeuge |
| --- | --- |
| Capturedaten (4) | `capture_search`, `capture_stats`, `capture_get`, `capture_export` |
| Mock-Konfiguration (17) | `mock_status`, `mock_get_config`, `mock_set_enabled`, `mock_import_config`, `mock_upsert_endpoint`, `mock_delete_endpoint`, `mock_set_endpoint_enabled`, `mock_set_selection`, `mock_upsert_case`, `mock_delete_case`, `mock_upsert_parameter_route`, `mock_delete_parameter_route`, `mock_upsert_scenario`, `mock_activate_scenario`, `mock_delete_scenario`, `mock_reset_cycle`, `mock_preview_match` |

- Agenten können nach Regeln suchen, vollständige Request-/Response-Details lesen, `request.txt` + `response.txt` als `<Sequenz>_<Datum>/<Endpunktpfad>` exportieren und als MCP-Ressourcen zurücklesen
- Drei typische Mock-Muster：**Parameter-Schalter zwischen alten und neuen Daten**, **Case-Auswahl fest/Zyklus/zufällig/bedingt**, **kombinierte Szenarien** (mehrere Endpunkte gemeinsam mocken)
- Bindet nur an `127.0.0.1`, gekoppelt an den Plugin-Lebenszyklus; Port über `PACKETLENS_MCP_PORT` überschreibbar

Agent verbinden:

```bash
# Claude Code
claude mcp add --transport http inet http://127.0.0.1:9100/mcp
```

```json
{
  "mcpServers": {
    "inet": { "type": "http", "url": "http://127.0.0.1:9100/mcp" }
  }
}
```

### Plugin-System

| Typ | Integration | Geeignet für |
| --- | --- | --- |
| Integriertes Swift-Plugin | `PacketLensPlugin` implementieren, in `BuiltinPluginCatalog` registrieren | Hohe Leistung, Zugriff auf Kernfunktionen |
| Externes Prozess-Plugin | `Plugins/<name>/plugin.json` + ausführbarer Einstiegspunkt, stdin/stdout JSON | Schnelle Iteration ohne Neukompilieren |

- Integrierte Plugins：MCP Server, Leistungs- und Zustandsprüfung, Erkennung sensibler Daten, Prüfung von Sicherheits-Headern
- Externes Protokoll：`flow.completed`-Event → `annotations`-JSON auf stdout; Timeout 5 s, Ausgabelimit 1 MB
- Plugin-Center „Plugin hinzufügen“ unterstützt Installation aus Ordner, Beispiel `json-audit`, Vorlage `my-plugin` und Öffnen des Plugin-Ordners
- Zwei eigene Anleitungfenster im Plugin-Center — „MCP-Nutzung und Beispiele“ sowie „Plugins erweitern: integriert und extern“ — mit Ein-Klick-Kopieren

---

## Installation

### DMG herunterladen (empfohlen)

1. `iNet-0.3.53.dmg` aus [`releases/0.3.53/`](releases/0.3.53/) herunterladen (oder denselben Installer im Repository-Stamm verwenden)
2. Öffnen und **iNet.app** in **Applications** ziehen
3. Falls Gatekeeper den ersten Start blockiert：**Systemeinstellungen → Datenschutz & Sicherheit → Trotzdem öffnen**

### Aus dem Quellcode bauen

Erfordert macOS 14+ und Xcode Command Line Tools (Swift 5.10+).

```bash
git clone https://github.com/android0414/iNet.git
cd iNet

make build          # Debug-Build
make test           # alle Tests (125)
make app            # dist/iNet.app erzeugen
make dmg            # dist/iNet-<version>.dmg erzeugen
```

---

## Schnellstart

1. **Start**：iNet öffnet im dunklen Design, lauscht auf `0.0.0.0:9090` und startet die Erfassung automatisch
2. **Mac-Traffic erfassen**：Netzwerksymbol in der Symbolleiste aktiviert den System-Proxy (oder Client-Proxy auf `127.0.0.1:9090` setzen)
3. **HTTPS erfassen**：Schild in der Symbolleiste → „Root-Zertifikat installieren und vertrauen“
4. **Smartphone erfassen**：gleiches WLAN, Wi-Fi-Proxy auf das in der Status-Pille angezeigte `IP:9090` setzen; für HTTPS `http://<IP>:9090/ssl` am Smartphone öffnen und Zertifikat laden
5. **Mocks konfigurieren**：Werkzeuge → Plugin-Center → Mock-Antworten aktivieren oder per MCP vom Agenten konfigurieren lassen
6. **Plugins erweitern**：Plugin-Center → Plugin hinzufügen → aus Ordner installieren / Vorlage erstellen / Beispiel installieren

---

## Dokumentation

| Dokument | Inhalt |
| --- | --- |
| [Benutzerhandbuch](docs/使用说明.md) | Handbuch：Installation, Capture, Mehrfachauswahl, HAR, Mapping, Breakpoints, Smartphone, MCP, Plugins |
| [Spezifikation](docs/说明文档.md) | Positionierung, Funktionsumfang, Sicherheitsgrenzen, bekannte Einschränkungen |
| [Architektur](docs/架构文档.md) | Schichtung, Modulverantwortung, Nebenläufigkeit, Datenflüsse, Erweiterungspunkte, Release-Prozess |
| [Design-Notizen](docs/design.md) | Umsetzungsstand je Version und Änderungshistorie |
| [MCP-Anleitung](docs/mcp-mock.md) | Werkzeugliste, Filterregeln und vollständige Mock-Beispiele |
| [Plugin-SDK](docs/plugin-sdk.md) | Externes Plugin-Protokoll API v1, Entwicklung integrierter Plugins und Beispiele |
| [Smartphone-Erfassung](docs/mobile-capture.md) | LAN-Erfassung, Zertifikatseinrichtung für iOS/Android und Fehlerbehebung |
| [Netzwerkbedingungen](docs/network-conditions.md) | Drosselungs-Presets und eigene Parameter |
| [Breakpoints](docs/breakpoints.md) | Regeln, Fenster und Aktionen |
| [UI-Screenshots](docs/design/) | 36 offscreen gerenderte Screenshots |

> Die ausführlichen Dokumente sind überwiegend auf Chinesisch verfasst; diese Seite und die Repository-Metadaten sind mehrsprachig.

---

## Technologie-Stack

| Bereich | Technologie |
| --- | --- |
| Sprache | Swift 5.10 (Swift Package Manager) |
| UI | SwiftUI + AppKit (`NSTextView`, `NSSplitView`, `NSWindow`) |
| Netzwerk | POSIX-Sockets, SecureTransport, eigener HTTP/1.1-Parser |
| Nebenläufigkeit | GCD, Swift Concurrency, Combine, Actors |
| MCP | Eigener Streamable-HTTP- und JSON-RPC-2.0-Server (ohne Fremdbibliotheken) |
| Tests | Swift Testing (125 Tests / 20 Suites) |

Repository-Struktur:

```text
Sources/
├── PacketLensCore/              # Kernbibliothek (Proxy, TLS, Mapping, Mock, MCP, Export, Modelle)
├── PacketLensBuiltinPlugins/    # Integrierte Plugins
└── PacketLensApp/               # SwiftUI-/AppKit-Oberfläche und AppModel
Tests/PacketLensCoreTests/       # Unit- und Integrationstests
plugin-examples/json-audit/      # Beispiel für ein externes Plugin
scripts/                         # Packaging, Tests, Screenshot-Erzeugung
docs/                            # Dokumente und Screenshots
```

---

## Aktuelle Grenzen

- Nur macOS 14+ (arm64)
- Smartphone-LAN-Erfassung nur IPv4; einige Android-7+-Apps vertrauen Benutzer-CAs nicht
- Nicht entschlüsselte CONNECT-Tunnel erfassen nur Ziel und Byteanzahl
- WebSocket erfasst nur den Handshake; Frames werden noch nicht strukturell geparst
- HTTP/2-Frame-Parsing und skriptbasierte Response-Umwandlung sind nicht umgesetzt
- Externe Plugins laufen mit Benutzerrechten ohne Sandbox — nur vertrauenswürdige Plugins installieren

---

## Mitwirken

Issues und Pull Requests sind willkommen!

1. Repository forken und Feature-Branch anlegen
2. Vor dem Einreichen `make test` ausführen (alle 125 Tests müssen bestehen)
3. Bei UI-Änderungen `./scripts/generate-design-shots.sh` ausführen
4. PR mit Motivation und Verifikation beschreiben

---

## Autor

| Feld | Angabe |
| --- | --- |
| Name | 王文旭 (Wang Wenxu) |
| Staatsangehörigkeit | China |
| E-Mail | [wwx2mail@163.com](mailto:wwx2mail@163.com) |
| Repository | [android0414/iNet](https://github.com/android0414/iNet) |

---

## Lizenz

Dieses Projekt ist **kostenlos und Open Source** unter der [MIT License](./LICENSE):

- Copyright (c) 2026 王文旭 (Wang Wenxu)
- Nutzung, Änderung, Weitergabe und kommerzielle Nutzung sind erlaubt, solange Namensnennung und Lizenzhinweis erhalten bleiben

---

## Danksagung

- Icon und Branding：iNet
- Danke an alle Mitwirkenden und Nutzer
