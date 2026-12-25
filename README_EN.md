<div align="center">

# OpenList Media

[简体中文](./README.md) | **English**

Multi-platform native high-bitrate personal cinema player with an embedded headless OpenList core, QR login for Quark & 115 Cloud, TMDB + Workers AI poster wall, 4K Remux concurrent prefetch proxy, native-quality LAN casting, and end-to-end encrypted cloud sync.

</div>

---

## Core Features

- **Cookie-Free QR Login for Cloud Drives**
  - **Quark Pan**: Built-in web QR code sign-in that automatically captures, adds, and updates cookies with zero manual inspection.
  - **115 Cloud**: Anti-kick `tv` channel QR login with manual Cookie fallback, `/p/` anti-`403` proxy routing, and gentle 2-way chunk prefetching.
  - Storage changes made on any device propagate across all clients via end-to-end encrypted cloud sync.

- **Smooth 80GB+ 4K UHD Remux Playback**
  - Loopback concurrent chunk prefetch proxy (`4 MB × 8` LRU cache) paired with high-bitrate `libmpv` demuxer cache tuning across clients to minimize startup delay and rebuffering.

- **TMDB + Workers AI Poster Wall (`v5` Scraping Engine)**
  - Automatic poster, backdrop, synopsis, genre, and cast metadata scraping backed by Cloudflare D1 caching.
  - Supports movie collection grouping tabs (e.g., `DVD-REMUX` / `Blu-ray REMUX`), TV quality-version switchers (`4K` / `1080P`), natural episode sorting, multi-library path labels, and cross-device synced manual rematch overrides.

- **Native-Quality LAN Casting & Multi-Encoding Subtitle Sync**
  - Supports the custom Android TV receiver (`OpenList TV` with instant port `5249` discovery) as well as DLNA / AirPlay casting.
  - Includes a local HTTP Range relay, an Apple TV-inspired casting remote UI, and synced external/embedded subtitle track selection across encodings.

- **End-to-End Encrypted Cloud Sync**
  - `PBKDF2 + AES-256-GCM` encrypted synchronization for storage configs, favorite library folders, TMDB rematch overrides, and multi-device Watch History / Continue Watching progress.

- **Refined Native iOS Playback Experience**
  - Enters directly in landscape via a root full-screen fade overlay (no modal card multi-rotation) and exits cleanly behind a black transition curtain with non-blocking async `mpv` teardown to prevent flashing.
  - Fixes MoltenVK swapchain/viewport dimension synchronization on orientation changes so video stays centered and unclipped.
  - Remembers per-media **Fit / Fill** preference and applies it from the very first decoded frame on subsequent plays.
  - Protects ASS, SRT, and bitmap PGS subtitles from clipping when filling the screen, with built-in vertical subtitle position fine-tuning.
  - Supports long-press `2×` speed boost, landscape vertical drag gestures (left: brightness, right: volume), fully transparent top/bottom bars, and smooth fade-in/fade-out transitions.
  - Streamlined top-right controls featuring standalone speed selection, a sleek dark low-transparency Playback Info overlay (no scrollbar), and a folded icon+label action menu, plus Search integrated directly into the Library tab.

- **Desktop Obsidian Cinema Redesign**
  - Unified dark Obsidian Cinema interface with inline instant search across Windows and macOS.
  - Portable mode support on Windows (data, cache, and WebView2 profile stored alongside `OpenList.exe`).

---

## Supported Platforms & Architecture

| Directory | Platform / Component | Stack & Highlights |
| --- | --- | --- |
| [`ipad-app/`](./ipad-app) | iOS & iPadOS | SwiftUI + iOS 26 Liquid Glass + `libmpv` (MoltenVK / VideoToolbox HDR) + casting remote + Library-integrated search |
| [`mac-app/`](./mac-app) | macOS | SwiftUI + dark `WKWebView` Obsidian Cinema UI (`MacDesktopBridgeServer`) + embedded `openlist` core + IINA/mpv IPC + casting & subtitle sync |
| [`windows-app/`](./windows-app) | Windows | WPF + WebView2 Obsidian Cinema UI + `libmpv` + portable mode + LAN casting + cloud sync |
| [`tvos-app/`](./tvos-app) | Apple TV (tvOS) | Native `OpenListTV` + runtime hardware auto-tuning + layered App Icon & Top Shelf brand assets |
| [`android-app/`](./android-app) | Android | Jetpack Compose Material 3 Expressive + floating capsule bottom bar + `libmpv` + QR login |
| [`android-tv-receiver/`](./android-tv-receiver) | Android TV Receiver | Native `OpenList TV` casting receiver (port `5249` discovery, native-quality streaming, multi-encoding subtitle sync & remote track picker) |
| [`sync-worker/`](./sync-worker) | Cloudflare Backend | Cloudflare Worker + D1 REST service (`openlist-sync`) for encrypted config/settings sync, scraping cache, and playback progress |

---

## Excluded Local Artifacts & Credentials

For repository size limits and security, the following binaries, fonts, and local seed credentials are ignored via [`.gitignore`](./.gitignore) and must be provided locally before building:

- **Embedded OpenList Binaries & Build Outputs**:
  - `ipad-app/OpenListiPad/Vendor/OpenList/libopenlist.a` (`libopenlist.h` is kept in git)
  - `tvos-app/OpenListTV/Vendor/OpenList/libopenlist.a`
  - `android-app/app/src/main/jniLibs/arm64-v8a/libopenlist.so`
  - `mac-app/OpenList.app/` (including `Contents/Resources/openlist`)
  - `windows-app/runtime/`, `windows-app/bin/`, `windows-app/obj/`, and `windows-app/publish/`
- **Bundled Large CJK Fallback Fonts**:
  - `ipad-app/OpenListiPad/Fonts/*.ttf`, `tvos-app/OpenListTV/Fonts/*.ttf`, and `android-app/app/src/main/assets/fonts/*.ttf` (e.g., `STHEITI.ttf`)
- **Local Seed Data & Sensitive Credentials**:
  - `ipad-app/OpenListiPad/SeedData/`, `tvos-app/OpenListTV/SeedData/`, and `android-app/app/src/main/assets/seed/`
  - `.env`, `.env.*`, `.dev.vars`, `sync_session.json`, `admin_password.txt`, `*.db`, and `*.dpapi`
