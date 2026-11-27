# OpenList Media

Multi-platform native high-bitrate media player with an embedded headless OpenList backend and end-to-end encrypted Cloudflare cloud sync across iOS, iPadOS, macOS, and Android.

## Architecture

- **`sync-worker/`** — Cloudflare Worker + D1 REST backend (`openlist-sync`) storing PBKDF2 + AES-256-GCM encrypted storage configs, settings, and multi-device playback progress.
- **`ipad-app/`** — Universal iOS & iPadOS SwiftUI app featuring native Apple Liquid Glass (`TabView` with `.sidebarAdaptable`, `.tabBarMinimizeBehavior(.onScrollDown)`, `Tab(..., role: .search)`, and `.glassEffect`) on iOS/iPadOS 26+, paired with hardware-accelerated `libmpv` playback and normalized ASS subtitle rendering.
- **`mac-app/`** — Native macOS SwiftUI app (`TabView` `.sidebarAdaptable`) managing the embedded `openlist` core, launching IINA for uncompressed playback, and tracking IPC playback progress.
- **`android-app/`** — Jetpack Compose Material 3 Expressive edge-to-edge Android app with floating translucent capsule bottom navigation, dynamic color theming, native library/search/storage UI, and `libmpv` playback.

## Excluded Local Artifacts & Credentials

For repository size limits and security, the following binaries, fonts, and local seed credentials are ignored via `.gitignore` and must be provided locally before building:

- Embedded OpenList binaries/libraries: `ipad-app/OpenListiPad/Vendor/OpenList/libopenlist.a`, `android-app/app/src/main/jniLibs/arm64-v8a/libopenlist.so`, and `mac-app/OpenList.app/Contents/Resources/openlist` (`ipad-app/OpenListiPad/Vendor/OpenList/libopenlist.h` is kept in git).
- Large Chinese subtitle fallback font: `STHEITI.ttf` under `ipad-app/OpenListiPad/Fonts/` and `android-app/app/src/main/assets/fonts/`.
- Local seed sessions, passwords, and SQLite databases: `ipad-app/OpenListiPad/SeedData/`, `android-app/app/src/main/assets/seed/`, `sync_session.json`, `admin_password.txt`, and `*.db`.
