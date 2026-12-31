# Lamawacht

A native macOS menu bar app that shows what an [Ollama](https://ollama.com) server is doing right now. SwiftUI, Swift 6, no external dependencies.

Lamawacht (German for "llama watch") is a private project and is not affiliated with Ollama. The user interface is available in English and German and follows the system language.

## Features

| Icon | Meaning |
|---|---|
| crossed-out globe, grey | Ollama not reachable |
| chip outline, green | reachable, no model loaded |
| filled chip, orange | model loaded |
| bolt, red, pulsing | generating |

The popover and the window show:

- Ollama version and loaded models with size, GPU share, context length and time until unload, plus an unload button with confirmation
- Live progress of the running request: prompt processed in percent, generated tokens and tokens/s
- GPU usage and memory; with [macmon](https://github.com/vladkens/macmon) also power draw in watts
- Active client connections, with custom names per IP
- Recent requests from the Ollama log (time, path, status, duration, IP) with input and output token counts
- Installed models, with update check and update on demand

On first launch the app checks which tools are available. It never installs anything itself.

To use a language other than the system language, add Lamawacht under System Settings → General → Language & Region → Applications.

## Requirements

- macOS 27 on Apple silicon
- Xcode 27.3 or later to build
- For all displays: Ollama running as a Homebrew service on the same Mac (log at `/opt/homebrew/var/log/ollama.log`)
- Optional: `brew install macmon`

## Build and run

```bash
./scripts/build-app.sh
```

```bash
open build/Lamawacht.app
```

The script signs ad hoc. To use another identity, run `CODESIGN_IDENTITY="Apple Development: …" ./scripts/build-app.sh`.

To create a DMG for installing on another Mac:

```bash
./scripts/make-dmg.sh
```

For a signed and notarized DMG that opens on any Mac without a warning, you need a Developer ID certificate and a `notarytool` keychain profile:

```bash
CODESIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE="…" ./scripts/make-dmg.sh
```

Copy the app to `/Applications` before enabling "Launch at login". If a DMG you built this way arrives by download or AirDrop, macOS blocks the first launch because that app is only signed ad hoc. Allow it under System Settings → Privacy & Security → "Open Anyway".

## Monitoring a remote server

Enter the address in the settings, for example `http://192.0.2.10:11434`. The server has to listen on the network (`OLLAMA_HOST`). This gives you status, models, unloading and updating.

### All displays through sharing

Only the Ollama Mac itself knows about connections, requests, tokens, live progress and hardware. If Lamawacht runs there too, it can pass this data on:

1. On the Ollama Mac: open the settings, turn on "Share measurements of this Mac" and copy the code.
2. On the other Mac: open the settings, click "Search" and select the Ollama Mac, or enter its address. Then enter the code under "Sharing by the Ollama Mac".

The search uses Bonjour and only finds Macs on the same network that have sharing turned on. macOS asks once for access to the local network. Across network boundaries, enter the address manually.

Sharing is off by default and uses TCP port 11435. Both Macs should run the same version of Lamawacht. If the macOS firewall asks about incoming connections, they have to be allowed.

### Without sharing

**"Generating" can then only be detected to a limited extent,** because Ollama does not report it through the API. Lamawacht only recognises the first request after a model was loaded, and requests that outlast the keep-alive time. Otherwise the icon stays on "model loaded" and the app shows when the model was last active.

## Privacy

- Prompts and responses are never displayed, stored or logged. From the log, the app only evaluates access lines, slot markers, progress and token counts; it cuts off query strings.
- Connections only go to the configured Ollama Mac: to Ollama and, if a code is entered, to the Lamawacht share. The only exception is the update check, which queries `registry.ollama.ai` on demand and transmits the model names, including those of models you created yourself.
- Sharing only transmits what the app itself displays, including IP addresses and program names of clients. It is secured with TLS and a random 100-bit code and accepts no commands. The code is stored in the user's preferences, not in the keychain. Anyone who learns it later could decrypt traffic recorded earlier; "New Code" locks out all previous Macs.
- While sharing is on, it announces itself via Bonjour. The name of the Mac and the Ollama port are then visible on the local network, the code is not. The app only searches on demand.
- When updating a model, Ollama downloads it, not the app.
- No telemetry, no root. The app is not sandboxed because it needs `lsof`, `macmon` and the log.

## Good to know

- Every API call writes a line to the Ollama log. The app therefore polls only every 5 s while nothing is open, and every 1.5 s otherwise. In the background that adds up to about 17,000 lines (roughly 1.5 MB) per day.
- The request list hides status polls (`/api/ps`, `/api/tags`, `/api/version`); this can be changed in the settings.
- Input tokens count the whole prompt, including the part served from the cache; the tooltip shows the breakdown. If requests overlap in a way that makes the attribution unclear, the numbers are omitted.
- Ollama reports generated tokens only after a few seconds and then about every 3 s, and the prompt fraction only for longer prompts. The app shows these values as they are and does not interpolate.
- "Cannot be checked" means that the model does not exist in the Ollama registry, for example because you created it yourself.

## Tests

```bash
swift test
```

Additionally against a real server, read-only:

```bash
OLLAMA_TEST_HOST=http://127.0.0.1:11434 swift test
```

## License

[MIT](LICENSE)
