# Quaderno Manager (macOS)

A native macOS SwiftUI app (zero third-party dependencies) to connect to the **Fujitsu Quaderno A4 (Gen 1)** (`FMV-DPP03` / `FMV-DPP01`, Sony DPT-RP1 protocol) over USB or Wi-Fi and manage PDF books.

## Features
- **Discovery & Pairing**: Bonjour (`_dp_fujitsu._tcp` / `_digitalpaper._tcp`) + USB mDNS (`digitalpaper.local`, `Android.local`) discovery, 6-step cryptographic PIN pairing (DH-2048 + PBKDF2 + AES-128-CBC + RSA-2048), macOS Keychain storage, and `dpt-rp1-py` credential import (`deviceid.dat` + `privatekey.dat`).
- **Book & Folder Management**: 3-column macOS browser (List & Grid views), recursive `Document/` folder tree, instant search & sorting, drag-and-drop PDF upload onto folders or browser, download/export with Quaderno handwritten annotations, create/delete folders, rename/move/duplicate/delete books, and remote "Open on Quaderno".
- **PDF Preview & Transfer Queue**: Embedded `PDFKit` preview + Quick Look for downloaded books, non-blocking upload/download transfer queue with progress & cancellation.
- **Device Status & Utilities**: Battery & storage indicators, clock synchronization, and e-ink screen capture.

## Build & Run

```bash
# Run unit & mocked integration tests
swift test

# Run directly via SwiftPM (Info.plist is embedded in the binary)
swift run

# Or build a standalone macOS .app bundle
./scripts/bundle-app.sh release
open "build/Quaderno Manager.app"
```

You can also open `Package.swift` directly in Xcode and run the `QuadernoManager` scheme.
