# Musify

**100% Serverless, Open-Source Material 3 Spotify Client for Free Accounts.**

🌐 **Language:** **English** | [راهنمای فارسی (Persian README)](./README.fa.md)

[![Latest Release](https://img.shields.io/github/v/release/mohammadmahdi1928/musify?color=2FD17E&label=Download%20APK)](https://github.com/mohammadmahdi1928/musify/releases/latest)
[![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20Windows%20%7C%20Linux-1a1e1c?logo=flutter&logoColor=2FD17E)](https://github.com/mohammadmahdi1928/musify)

Musify lets you browse your real Spotify library, playlists, liked songs, artists, and search catalog with a **Free Spotify account** — no Premium subscription, no Spotify Developer Client ID, and no backend server required. Full-length audio streams are resolved directly on-device from multiple public audio providers.

---

## Features

- **100% Serverless:** Runs entirely on your device. No proxy servers, no telemetry, no middleman backend.
- **Works with Free Spotify Accounts:** Sign in via the built-in Spotify Web login (supports creating a new Free Spotify account inside the app) or optionally paste an `sp_dc` cookie / OAuth PKCE client ID.
- **Full-Track Multi-Source Audio Resolution:** Never falls back to 30-second previews. Automatically routes:
  - **Persian / Iranian tracks** → Radio Javan first, then fallback providers.
  - **International tracks** → YouTube Music, SoundCloud, Dailymotion, JioSaavn, Audius, Hearthis, and Archive.org with strict title/artist/duration scoring and remix/slowed/instrumental filtering.
- **Instant Next-Track Prefetch & Data Saver:** Prefetches the next track in the background for gapless transitions, with a **Data Saver** toggle in Settings to reduce mobile data usage.
- **Synced Lyrics (RTL & LTR):** Fetches Spotify Color Lyrics first with automatic fallback to LRCLIB, featuring smooth scroll animations and per-line Persian (RTL) / English (LTR) alignment.
- **Real Spotify Library & Playlist Sync:** View Liked Songs, Saved Playlists, Artists, create new playlists, and add/remove tracks synced with your Spotify account.
- **Background Playback & Media Notification:** Full Android `audio_service` foreground playback with lock-screen and notification bar controls.
- **Serverless Link Sharing:** Share tracks, playlists, albums, or artists as Musify App Links (`https://mohammadmahdi1928.github.io/musify/...`) or Spotify links, and open shared links directly in Musify (or paste any link into the Search bar).
- **Bilingual UI (English & Persian):** Full Material 3 dark theme with native Persian typography (**Estedad** font) and instant language switching.

---

## User Guide (How to Use Musify)

> [!NOTE]
> **Regional Notice (Iran & restricted regions):** Because Spotify and several audio providers are geo-restricted or filtered in Iran, users in Iran need an active **VPN** to sign in to Spotify and stream tracks reliably.

### 1. Download & Install (Android)
1. Go to the [Latest Release](https://github.com/mohammadmahdi1928/musify/releases/latest) page.
2. Download the `.apk` file (package ID: `ir.mmdmti.musify`).
3. Open the downloaded file on your Android phone. If prompted, allow **Install unknown apps** for your browser or file manager.

### 2. Connect Your Spotify Account (Free or Premium)
1. Open Musify. On the **Home** screen, you can switch the app language (English / فارسی) right away.
2. Tap **Sign in with Spotify** (or **Create Free Account** if you do not have one yet).
3. Log in inside the built-in browser screen. Once Spotify loads, Musify automatically saves your session and loads your Home feed, Liked Songs, Playlists, and Artists.
4. *(Optional)* In **Settings → Spotify Account**, you can also connect manually using an `sp_dc` cookie or a Spotify Developer Client ID (OAuth PKCE).

### 3. Optional: Sign In to YouTube Music (Better Foreign Track Accuracy)
Some foreign tracks on YouTube Music require a logged-in session to bypass YouTube's bot checks.
1. Go to **Settings → YouTube Music (Optional)**.
2. Tap **Sign in to YouTube Music** and log in with a Google account.
3. Musify stores the session cookies locally on your device only and uses them to improve YouTube Music match availability.

### 4. Playing Music, Switching Sources & Lyrics
- **Switch Audio Source:** On the **Now Playing** screen, tap **Switch source** to inspect every candidate found across providers (with match score percentage) and pick a different stream at any time.
- **Synced Lyrics:** Tap **Lyrics** on the Now Playing screen to view time-synced lyrics. Tap any line to seek to that moment.
- **Playlists:** Open the **Library** tab and tap **`+`** to create a new playlist synced to Spotify, or tap the **Add to playlist** icon on any track.
- **Data Saver:** Enable **Data Saver** in **Settings** to delay background prefetching until the last 20 seconds of a track and conserve internet data.

### 5. Sharing & Opening Links
- Tap the **Share** button on any track, playlist, album, or artist and choose between a **Musify Link** (opens directly in Musify or shows a download page if the receiver doesn't have it) or a **Spotify Link**.
- You can also paste any `https://open.spotify.com/...`, `spotify:...`, `musify://...`, or `https://mohammadmahdi1928.github.io/musify/...` link directly into Musify's **Search** bar to open or play it immediately.

---

## Architecture Overview

```mermaid
flowchart LR
  UI["Material 3 UI (Home / Search / Library / Now Playing)"] --> Prov["Riverpod Providers (app_providers.dart)"]
  Prov --> Spot["SpotifyWebSessionService & SpotifyApiService"]
  Prov --> Lyrics["LyricsService (Spotify Color Lyrics -> LRCLIB)"]
  Prov --> Links["MusifyLinkService (App Links & Share)"]
  Prov --> Player["AudioPlayerController & MusifyAudioHandler"]
  Player --> Resolver["StreamResolverService + TrackMatchScorer"]
  Resolver -->|"Persian / Iranian"| RJ["RadioJavanProvider"]
  Resolver -->|"International"| Foreign["YouTubeMusic / SoundCloud / Dailymotion / JioSaavn / Audius / Hearthis / Archive.org"]
```

### Repository Structure

```text
musify/
├── android/
│   ├── app/build.gradle.kts                     # Application ID: ir.mmdmti.musify + optional release signing
│   └── app/src/main/
│       ├── AndroidManifest.xml                  # AudioService + App Links intent filters
│       └── kotlin/ir/mmdmti/musify/MainActivity.kt
├── docs/
│   ├── index.html                               # GitHub Pages link-sharing landing page
│   └── .well-known/assetlinks.json              # Android App Links verification
├── lib/
│   ├── main.dart                                # App entrypoint & bootstrap
│   ├── core/                                    # Theme (Estedad font), l10n (EN/FA), string/artist utils
│   ├── models/                                  # Music models & stream source descriptors
│   ├── providers/app_providers.dart             # Riverpod state & service wiring
│   ├── services/
│   │   ├── audio/                               # AudioPlayerController & MusifyAudioHandler
│   │   ├── lyrics/                              # Spotify Color Lyrics + LRCLIB
│   │   ├── share/                               # Serverless link parser & share helper
│   │   ├── spotify/                             # Web session (TOTP), Pathfinder/spclient API, Home aggregator
│   │   ├── storage/                             # SharedPreferences storage, RAM playlist cache, taste profile
│   │   └── stream/                              # Multi-provider resolver, scorer & 8 stream providers
│   └── ui/
│       ├── screens/                             # AppShell, Home, Search, Library, Artist, Playlist, NowPlaying, Settings
│       └── widgets/                             # MiniPlayerBar, LyricsSheet, SourceInspectorSheet, TrackTile
└── test/                                        # 11 unit & widget test suites (53 tests)
```

---

## Building from Source

### Prerequisites
- **Flutter SDK** with **Dart SDK `^3.13.5`** (see [`pubspec.yaml`](./pubspec.yaml))
- Android SDK (for Android APK builds) or Windows/Linux desktop toolchain

### Commands

```bash
# 1. Install dependencies
flutter pub get

# 2. Run static analysis
flutter analyze --no-pub

# 3. Run all unit & widget tests
flutter test --no-pub

# 4. Run in debug mode
flutter run

# 5. Build Android Release APK
flutter build apk --release
```

### Optional: Custom Release Signing
By default, `android/app/build.gradle.kts` falls back to debug signing when `android/key.properties` is absent so anyone can build from source immediately. To sign with your own release keystore, create `android/key.properties` (already ignored by `android/.gitignore`):

```properties
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=musify
storeFile=/absolute/path/to/your-release.jks
```

---

## Troubleshooting

- **Spotify login page does not load or shows a regional restriction:** Ensure you have a working internet connection (or VPN if Spotify is restricted in your region) when signing in.
- **A track plays the wrong version or fails to start:** Open **Now Playing → Switch source** to pick another verified candidate, or sign in to **YouTube Music (Optional)** in Settings.
- **Shared links open in the browser instead of Musify:** On Android 12+, go to *App Info → Musify → Open by default* and verify that `mohammadmahdi1928.github.io` is enabled, or paste the link directly into Musify's Search bar.
- **High mobile data usage:** Turn on **Data Saver** in Settings to prevent early next-track prefetching.

---

## AI-Agent Navigation Guide

| Area | Path | Notes |
| --- | --- | --- |
| Entrypoint | [`lib/main.dart`](./lib/main.dart) | Initializes `AudioService`, `SharedPreferences`, and Riverpod scope |
| Service wiring | [`lib/providers/app_providers.dart`](./lib/providers/app_providers.dart) | Central Riverpod providers for auth, API, audio, lyrics, and links |
| Spotify API & Auth | [`lib/services/spotify/`](./lib/services/spotify/) | Web session (`sp_dc` + TOTP), Pathfinder GraphQL, `spclient` playlists |
| Stream Resolution | [`lib/services/stream/stream_resolver_service.dart`](./lib/services/stream/stream_resolver_service.dart) | Persian vs foreign routing, scoring, candidate validation |
| Playback & Prefetch | [`lib/services/audio/audio_player_controller.dart`](./lib/services/audio/audio_player_controller.dart) | Queue, prefetch, Data Saver, and `audio_service` integration |
| Localization | [`lib/core/l10n/app_strings.dart`](./lib/core/l10n/app_strings.dart) | Complete English & Persian UI strings |
| Verification | `flutter analyze --no-pub && flutter test --no-pub` | Must pass with zero issues before committing |

---

## Community & Bug Reports

- **Official Telegram Channel:** [@MusifyClient](https://t.me/MusifyClient)
- **Sponsor Channel:** [@Themmdmtichannel](https://t.me/Themmdmtichannel)
- **Report a Bug (Telegram):** [@mohammadmahdi1928](https://t.me/mohammadmahdi1928)

---

## Disclaimer

Musify is an independent, open-source project and is not affiliated with, endorsed by, or sponsored by Spotify AB, YouTube, SoundCloud, or any other streaming platform. All trademarks belong to their respective owners.
