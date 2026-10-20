# Borracha

[Português](README.md) · **English**

A smart cleaner and organizer for macOS. It looks at what your files actually are (not just how big they are), organizes screenshots and downloads, finds files from a plain-language question, and keeps track of the disk and memory that dev tools and AI use (worktrees, Docker, Xcode, simulators). The reasoning comes from the AI you already have.

- **Local-first.** No account, no telemetry, no network calls except `127.0.0.1` for local AI. Details in [PRIVACY.md](PRIVACY.md).
- **Works without AI.** Scanning, memory, search and suggestions don't need one. The Assistant can use Apple Intelligence, Ollama, LM Studio (all on your Mac), or the Claude Code you installed.
- **The AI proposes, you apply.** Everything goes to the Trash and has Undo.
- **Learns, visibly.** The Memory screen shows what it learned and lets you pause, export or erase it.

## Run

```bash
scripts/install.sh
```

Builds, signs with your Apple Development certificate and installs `/Applications/Borracha.app` (the same path and signature each time keep Full Disk Access valid). Without a certificate: `BORRACHA_SIGN_ID=- scripts/bundle.sh` builds `build/Borracha.app` ad-hoc signed.

The menu bar icon opens a popover; **⌥⌘B** opens the command bar anywhere (type to search files and commands, Tab to ask the Assistant). Turn on **Full Disk Access** for Borracha in System Settings › Privacy & Security to see all files.

```bash
swift test
```

## Screens

Overview · Search (natural-language file finder) · Suggestions (learned from your habits, with optional automatic rules) · Mac (disk, memory, CPU, battery, iCloud in absolute values) · Assistant · Files (idle, duplicates, leftover installers, by content) · Screenshots · Dev · Space · Memory · History.

## Project

[CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) · [CHANGELOG.md](CHANGELOG.md) · [Releasing](docs/RELEASING.md). Design notes (Portuguese): [docs/PLANO.md](docs/PLANO.md), [docs/VISION.md](docs/VISION.md).

The UI is available in Brazilian Portuguese and English (it follows the system language). Translations live in `Resources/Localizable.xcstrings`.

## License

[Apache-2.0](LICENSE). Third-party code and licenses: [docs/THIRD-PARTY.md](docs/THIRD-PARTY.md).
