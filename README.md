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
- Live-Fortschritt der laufenden Anfrage: verarbeiteter Prompt in Prozent, erzeugte Token und Token/s
- GPU-Auslastung und Arbeitsspeicher; mit [macmon](https://github.com/vladkens/macmon) zusätzlich die Leistung in Watt
- Aktive Client-Verbindungen mit frei vergebbaren Namen je IP
- Letzte Anfragen aus dem Ollama-Log (Zeit, Pfad, Status, Dauer, IP) mit Token-Zahlen für Ein- und Ausgabe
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

Ein DMG zum Installieren auf einem anderen Mac erstellt:

```bash
./scripts/make-dmg.sh
```

Für „Bei der Anmeldung starten“ die App vorher nach `/Applications` kopieren. Kommt das DMG per Download oder AirDrop, blockiert macOS den ersten Start, weil die App nur ad hoc signiert ist. Freigeben unter Systemeinstellungen → Datenschutz & Sicherheit → „Dennoch öffnen“.

## Entfernten Server überwachen

In den Einstellungen die Adresse eintragen, zum Beispiel `http://192.0.2.10:11434`. Der Server muss dafür im Netz lauschen (`OLLAMA_HOST`). Damit sind Status, Modelle, Entladen und Aktualisieren möglich.

### Alle Anzeigen per Freigabe

Verbindungen, Anfragen, Token, Live-Fortschritt und Hardware kennt nur der Ollama-Mac selbst. Läuft dort ebenfalls Lamawacht, kann es diese Daten weitergeben:

1. Auf dem Ollama-Mac: Einstellungen → „Messdaten dieses Macs freigeben“ einschalten und den Code kopieren.
2. Auf dem anderen Mac: Einstellungen → „Suchen“ und den Ollama-Mac auswählen, oder seine Adresse eintragen. Dann den Code unter „Freigabe des Ollama-Macs“.

Die Suche nutzt Bonjour und findet nur Macs im selben Netz, deren Freigabe eingeschaltet ist. macOS fragt dabei einmal nach dem Zugriff auf das lokale Netzwerk. Über Netzgrenzen hinweg die Adresse von Hand eintragen.

Die Freigabe ist standardmäßig aus und nutzt TCP-Port 11435. Beide Macs brauchen dieselbe Lamawacht-Version. Fragt die macOS-Firewall nach eingehenden Verbindungen, müssen sie erlaubt sein.

### Ohne Freigabe

**„Generiert gerade“ ist dann nur eingeschränkt erkennbar.** Ollama meldet das nicht über die API. Lamawacht erkennt nur die erste Anfrage nach dem Laden eines Modells und Anfragen, die länger dauern als die Haltezeit. Sonst bleibt das Symbol orange, und die App zeigt „Zuletzt aktiv vor …“.

## Datenschutz

- Prompts und Antworten werden nie angezeigt, gespeichert oder protokolliert. Aus dem Log wertet die App nur Zugriffszeilen, Slot-Marker, Fortschritt und Token-Zahlen aus; Query-Teile von Pfaden schneidet sie ab.
- Verbindungen gehen nur zum eingestellten Ollama-Mac: zu Ollama und, falls ein Code eingetragen ist, zur Freigabe von Lamawacht. Einzige Ausnahme: „Auf Updates prüfen“ fragt `registry.ollama.ai` ab und überträgt dabei die Modellnamen, auch die selbst erstellter Modelle.
- Die Freigabe überträgt nur, was die App selbst anzeigt, auch IP-Adressen und Programmnamen der Clients. Sie ist mit TLS und einem zufälligen 100-Bit-Code gesichert und nimmt keine Befehle an. Der Code liegt in den Einstellungen des Benutzers, nicht im Schlüsselbund. Wer ihn später erfährt, könnte früher mitgeschnittenen Verkehr entschlüsseln; „Neuer Code“ sperrt bisherige Macs aus.
- Solange die Freigabe läuft, kündigt sie sich per Bonjour an. Im lokalen Netz sind dann der Name des Macs und der Ollama-Port sichtbar, nicht der Code. Gesucht wird nur auf Knopfdruck.
- Beim Aktualisieren lädt Ollama das Modell herunter, nicht die App.
- Keine Telemetrie, kein root. Die App läuft ohne Sandbox, weil sie `lsof`, `macmon` und das Log braucht.

## Gut zu wissen

- Jede API-Abfrage erzeugt eine Zeile im Ollama-Log. Ist nichts geöffnet, fragt die App deshalb nur alle 5 s ab, sonst alle 1,5 s. Das sind im Hintergrund rund 17.000 Zeilen (etwa 1,5 MB) pro Tag.
- Die Anfrageliste blendet Statusabfragen (`/api/ps`, `/api/tags`, `/api/version`) aus; umschaltbar in den Einstellungen.
- Die Eingabe-Token zählen den ganzen Prompt, auch den Teil aus dem Cache; der Tooltip schlüsselt das auf. Überlappen sich Anfragen so, dass die Zuordnung unklar ist, fehlen die Zahlen.
- Ollama meldet erzeugte Token erst nach einigen Sekunden und dann etwa alle 3 s, den Prompt-Anteil nur bei längeren Prompts. Die App zeigt diese Werte unverändert und schätzt nichts dazwischen.
- „Nicht prüfbar“ heißt, dass es das Modell in der Ollama-Registry nicht gibt, etwa weil es selbst erstellt ist.

## Tests

```bash
swift test
```

Zusätzlich gegen einen echten Server, nur lesend:

```bash
OLLAMA_TEST_HOST=http://127.0.0.1:11434 swift test
```
