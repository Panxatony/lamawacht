# Notes for coding agents

Lamawacht is a macOS menu bar app for monitoring an Ollama server. For features and usage see `README.md`.

## Commands

- Test: `swift test`
- Test read-only against a real server: `OLLAMA_TEST_HOST=http://127.0.0.1:11434 swift test`
- Build the app: `./scripts/build-app.sh` → `build/Lamawacht.app`
- Build the DMG: `./scripts/make-dmg.sh`
- Redraw the icon: `swift scripts/make-icon.swift Resources/AppIcon.icns`

`swift run` is not enough for trying things out: without a bundle there is no `Info.plist` and no login item.

## Structure

- `Sources/LamawachtCore`: logic without UI (API client, log, lsof, macmon, metrics, updates, sharing). New logic belongs here, with a test.
- `Sources/Lamawacht`: SwiftUI. `MonitorStore` holds the state and controls all polling.
- `Tests/LamawachtCoreTests`: Swift Testing.

## Fixed rules

- **Privacy:** Never read, display, store or log the content of prompts or responses. `LogParser` only evaluates GIN access lines, slot markers, progress and token counts and discards everything else immediately.
- **Network:** Only the configured Ollama host (Ollama API and the share on port 11435). The only exception is `RegistryClient` (`registry.ollama.ai`), and only on demand. No redirects, no telemetry.
- **Sharing:** Off by default, read-only, metadata only. `ShareServer` evaluates exactly one byte from the client (`ShareMode`); do not add commands. Keep new fields in `ShareSnapshot` optional. Bonjour records are unverified and get validated (`ShareDiscovery.server`). Do not shorten the code: it also protects against brute force on recorded connections.
- No external dependencies, no root, no sandbox.
- The repository is public: do not commit real IP addresses, host names or model logs. Examples use `192.0.2.x`.
- Unloading and updating always require confirmation.
- **Language:** Code, comments, documentation and commit messages in English. The user interface is in English and German: write the English text in the code (`String(localized:)` or a SwiftUI literal) and add the German translation to `Resources/Localizable.xcstrings`.

## Observed behaviour of Ollama 0.40.x

Verify against real output before changing anything; do not assume.

- `expires_at` has a varying number of fractional digits; `ISO8601DateFormatter` fails on it, hence `GoTime`.
- The API does not report whether a model is generating. Locally, `slot launch_slot_ … processing task` and `slot release … stop processing` count; remotely without a share, `ActivityDetector` estimates it from `expires_at`.
- GIN logs requests only after they finish. Our own polls end up in the log too, so do not shorten the intervals lightly.
- Token counts are in `print_timing` and `new prompt`, before the GIN line and without any reference to it. `prompt eval` does not include cached tokens, `task.n_tokens` does. Unclear attribution yields `nil`, never an estimate.
- Progress: `prompt processing … progress` about every second, `n_gen` from around 100 tokens every 3 s. `init sampler` marks the end of the prompt phase.
- The digest in `/api/tags` is the SHA-256 of the registry manifest.
- `/api/pull` reports errors with HTTP 200 as `{"error": …}` in the stream.

## UI pitfalls

- Follow the Apple Human Interface Guidelines: never convey status by colour alone, give icon buttons a tooltip and `.buttonStyle(.icon)` (24 pt hit target), respect Reduce Motion.
- Dialogs close the `MenuBarExtra` popover, so confirmations are shown inline.
- `WindowVisibility` reports whether a window is visible; polling intervals, lsof and macmon depend on it.
