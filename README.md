# Lamawacht

Native macOS-Menüleisten-App, die zeigt, was ein [Ollama](https://ollama.com)-Server gerade macht. SwiftUI, Swift 6, keine externen Abhängigkeiten.

Lamawacht ist ein privates Projekt und steht in keiner Verbindung zu Ollama.

## Funktionen

| Symbol | Bedeutung |
|---|---|
| grau | Ollama nicht erreichbar |
| grün | erreichbar, kein Modell geladen |
| orange | Modell geladen |
| rot, pulsierend | generiert gerade |

Popover und Fenster zeigen:

- Ollama-Version und geladene Modelle mit Größe, GPU-Anteil, Kontextlänge und Restzeit, samt „Entladen“ mit Rückfrage
- GPU-Auslastung und Arbeitsspeicher; mit [macmon](https://github.com/vladkens/macmon) zusätzlich die Leistung in Watt
- Aktive Client-Verbindungen mit frei vergebbaren Namen je IP
- Letzte Anfragen aus dem Ollama-Log (Zeit, Pfad, Status, Dauer, IP)
- Installierte Modelle, auf Knopfdruck mit Update-Prüfung und Aktualisierung

Beim ersten Start prüft die App, welche Hilfsmittel vorhanden sind. Sie installiert nichts selbst.

## Voraussetzungen

- macOS 27 auf Apple Silicon
- Xcode 27.3 oder neuer zum Bauen
- Für alle Anzeigen: Ollama als Brew-Dienst auf demselben Mac (Log unter `/opt/homebrew/var/log/ollama.log`)
- Optional: `brew install macmon`

## Bauen und starten

```bash
./scripts/build-app.sh
```

```bash
open build/Lamawacht.app
```

Das Skript signiert ad hoc. Eine andere Signatur wählt `CODESIGN_IDENTITY="Apple Development: …" ./scripts/build-app.sh`.

Für „Bei der Anmeldung starten“ die App vorher nach `/Applications` kopieren. Auf einem anderen Mac am besten selbst bauen: Ad hoc signierte Apps blockiert macOS nach einem Download.

## Entfernten Server überwachen

In den Einstellungen die Adresse eintragen, zum Beispiel `http://192.0.2.10:11434`. Der Server muss dafür im Netz lauschen (`OLLAMA_HOST`). Verbindungen, Anfragen und Hardware fehlen dann, weil sie nur auf dem Server selbst sichtbar sind.

**„Generiert gerade“ ist aus der Ferne nur eingeschränkt erkennbar.** Ollama meldet das nicht über die API. Lokal liest Lamawacht die Start- und Stopp-Marker im Log. Entfernt erkennt sie nur die erste Anfrage nach dem Laden eines Modells und Anfragen, die länger dauern als die Haltezeit. Sonst bleibt das Symbol orange, und die App zeigt „Zuletzt aktiv vor …“.

## Datenschutz

- Prompts und Antworten werden nie angezeigt, gespeichert oder protokolliert. Aus dem Log wertet die App nur Zugriffszeilen und Slot-Marker aus; Query-Teile von Pfaden schneidet sie ab.
- Verbindungen gehen nur zum eingestellten Ollama-Server. Einzige Ausnahme: „Auf Updates prüfen“ fragt `registry.ollama.ai` ab und überträgt dabei die Modellnamen, auch die selbst erstellter Modelle.
- Beim Aktualisieren lädt Ollama das Modell herunter, nicht die App.
- Keine Telemetrie, kein root. Die App läuft ohne Sandbox, weil sie `lsof`, `macmon` und das Log braucht.

## Gut zu wissen

- Jede API-Abfrage erzeugt eine Zeile im Ollama-Log. Ist nichts geöffnet, fragt die App deshalb nur alle 5 s ab, sonst alle 1,5 s. Das sind im Hintergrund rund 17.000 Zeilen (etwa 1,5 MB) pro Tag.
- Die Anfrageliste blendet Statusabfragen (`/api/ps`, `/api/tags`, `/api/version`) aus; umschaltbar in den Einstellungen.
- „Nicht prüfbar“ heißt, dass es das Modell in der Ollama-Registry nicht gibt, etwa weil es selbst erstellt ist.

## Tests

```bash
swift test
```

Zusätzlich gegen einen echten Server, nur lesend:

```bash
OLLAMA_TEST_HOST=http://127.0.0.1:11434 swift test
```
