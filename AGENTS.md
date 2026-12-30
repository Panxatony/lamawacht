# Hinweise für Coding-Agenten

Lamawacht ist eine macOS-Menüleisten-App zur Überwachung eines Ollama-Servers. Funktionsumfang und Bedienung: `README.md`.

## Befehle

- Testen: `swift test`
- Lesend gegen echten Server testen: `OLLAMA_TEST_HOST=http://127.0.0.1:11434 swift test`
- App bauen: `./scripts/build-app.sh` → `build/Lamawacht.app`
- Icon neu zeichnen: `swift scripts/make-icon.swift Resources/AppIcon.icns`

`swift run` genügt nicht zum Ausprobieren: Ohne Bundle fehlen `Info.plist` und Anmeldeobjekt.

## Aufbau

- `Sources/LamawachtCore`: Logik ohne UI (API-Client, Log, lsof, macmon, Messwerte, Updates). Neue Logik gehört hierher, mit Test.
- `Sources/Lamawacht`: SwiftUI. `MonitorStore` hält den Zustand und steuert alle Abfragen.
- `Tests/LamawachtCoreTests`: Swift Testing.

## Feste Regeln

- **Datenschutz:** Niemals Prompt- oder Antwortinhalte lesen, anzeigen, speichern oder loggen. `LogParser` wertet nur GIN-Zugriffszeilen, Slot-Marker, Fortschritt und Token-Zahlen aus und verwirft alles andere sofort.
- **Netzwerk:** Nur der eingestellte Ollama-Host (Ollama-API und Freigabe auf Port 11435). Einzige Ausnahme ist `RegistryClient` (`registry.ollama.ai`), nur auf Knopfdruck. Keine Weiterleitungen, keine Telemetrie.
- **Freigabe:** Standardmäßig aus, nur lesend, nur Metadaten. `ShareServer` wertet vom Client genau ein Byte aus (`ShareMode`); keine Befehle ergänzen. Neue Felder in `ShareSnapshot` optional halten. Bonjour-Angaben sind unbestätigt und werden geprüft (`ShareDiscovery.server`). Den Code nicht kürzen: Er schützt auch gegen Ausprobieren an mitgeschnittenen Verbindungen.
- Keine externen Abhängigkeiten, kein root, keine Sandbox.
- Das Repo ist öffentlich: keine echten IP-Adressen, Hostnamen oder Modellprotokolle einchecken. Beispiele nutzen `192.0.2.x`.
- Entladen und Aktualisieren immer mit Rückfrage.
- Oberfläche, Kommentare und Dokumentation auf Deutsch.

## Beobachtetes Verhalten von Ollama 0.40.x

Vor Änderungen gegen echte Ausgaben prüfen, nicht annehmen.

- `expires_at` hat wechselnd viele Nachkommastellen; `ISO8601DateFormatter` scheitert daran, daher `GoTime`.
- Die API meldet nicht, ob gerade generiert wird. Lokal zählen `slot launch_slot_ … processing task` und `slot release … stop processing`; entfernt schätzt `ActivityDetector` über `expires_at`.
- GIN loggt Anfragen erst nach ihrem Ende. Auch die eigenen Abfragen landen im Log, deshalb Intervalle nicht leichtfertig verkürzen.
- Token-Zahlen stehen in `print_timing` und `new prompt`, vor der GIN-Zeile und ohne Bezug zu ihr. `prompt eval` zählt Cache-Token nicht mit, `task.n_tokens` schon. Unklare Zuordnung ergibt `nil`, keine Schätzung.
- Fortschritt: `prompt processing … progress` etwa jede Sekunde, `n_gen` ab rund 100 Token alle 3 s. `init sampler` markiert das Ende der Prompt-Phase.
- Der Digest in `/api/tags` ist der SHA-256 des Registry-Manifests.
- `/api/pull` liefert Fehler mit HTTP 200 als `{"error": …}` im Datenstrom.

## Fallstricke der Oberfläche

- Dialoge schließen das Popover von `MenuBarExtra`, daher Rückfragen direkt in der Ansicht.
- Ob ein Fenster sichtbar ist, meldet `WindowVisibility`; davon hängen Intervalle, lsof und macmon ab.
