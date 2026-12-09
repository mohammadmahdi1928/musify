# Musify Design Direction (`DESIGN.md`)

> Reading this as: Unofficial Material Design 3 Spotify client and multi-source audio streamer for daily listeners, in a warm-editorial Material 3 tonal aesthetic, dial `ENERGY 2 / RHYTHM 3 / MOTION 2`.

## 1. Visual Identity & Core Palette
Musify pairs Spotify-rooted botanical emerald with warm alabaster (Light) and deep obsidian charcoal (Dark), anchored by a single warm amber accent for active stream provenance. Every color pairing is verified against WCAG AA (4.5:1 normal text, 3:1 large text / UI controls).

- **Light Mode:**
  - Surface: `#F7F8F5` (warm alabaster paper, prevents sterile clinical white)
  - Surface Container / High: `#ECEFE9` / `#E2E7DF`
  - Primary: `#0F7B48` with `#FFFFFF` OnPrimary (5.32:1 contrast)
  - Secondary: `#446352` with `#FFFFFF` OnSecondary
  - OnSurface / OnSurfaceVariant: `#141815` (16.82:1) / `#465249` (7.68:1)
  - Deliberate Accent (Stream Provenance): `#9A4D00` with `#FFFFFF` text (6.11:1)
- **Dark Mode:**
  - Surface: `#111312` (deep obsidian charcoal, distinct from pure `#000000` clone)
  - Surface Container / High: `#1A1E1C` / `#232926`
  - Primary: `#2FD17E` with `#042111` OnPrimary (8.57:1 contrast)
  - Secondary: `#9FC3AE` with `#0B2418` OnSecondary
  - OnSurface / OnSurfaceVariant: `#ECEEEC` (16.00:1) / `#B5BEB7` (9.78:1)
  - Deliberate Accent (Stream Provenance): `#F5B74F` with `#1B1200` text (10.39:1)

Both Light and Dark modes are first-class citizens with a persistent theme toggle in Settings (`System`, `Light`, `Dark`).

## 2. Typography & Shape Scale
- **Typography:** Material 3 type scale with tight `-0.4` letter-spacing on Display/Headline titles, clear weight contrast between track title (`titleMedium`, `w600`) and artist/source subtitle (`bodyMedium`), and `FontFeature.tabularFigures()` on all track durations and playback timers so scrubbing never shifts layout. Supports full bidirectional RTL/LTR rendering for Persian and English track titles.
- **Shape Scale (3 deliberate tiers):**
  - `8dp`: Track thumbnails and compact queue/list rows (crisp sleeve edge).
  - `16dp`: Playlist cards, Spotlight hero card, and floating Mini-Player.
  - `24dp` / Stadium: Primary Play button and filter chips only.
- **Elevation:** Flat tonal surfaces (`surfaceContainerLow` / `surfaceContainer`) for sections and lists; elevation shadow reserved strictly for the floating Mini-Player (`elevation: 4`) and modal bottom sheets (`elevation: 6`).

## 3. Liveliness Dials & Section Rhythm (`ENERGY 2 / RHYTHM 3 / MOTION 2`)
- **ENERGY 2:** Confident editorial home spotlight with clear Play CTA and honest source badges, never overloaded with neon glows or gradients.
- **RHYTHM 3 (Varied Compositions on Home):**
  1. Asymmetric **Jump Back In / Top Pick Spotlight** card (artwork + metadata + immediate Play action).
  2. **Quick Picks 2-column compact grid** (horizontal mini-tiles for instant launch).
  3. **Made For You / Daily Mixes** horizontal editorial shelf (square covers, curated artist summary).
  4. **Recently Played** vertical list rows with source badge and tabular duration.
  5. **Top Artists** circular portrait strip.
  6. **New Releases & Saved Albums** 2-line grid/carousel.
- **MOTION 2:** Smooth Material 3 shared-axis / slide transitions when opening the Now Playing sheet, animated progress scrubber, and subtle icon transitions on play/pause. Zero infinite decorative loops or pulsing dots.

## 4. Identity Motif & Anti-Slop Guardrails
- **Identity Motif:** Every playable track displays an honest **Source Provenance Chip** (`Spotify`, `YT Music`, `Radio Javan`, `SoundCloud`, `Preview`) plus match confidence when resolved via fallback search, and clicking it opens the **Audio Source Inspector** to compare or switch sources.
- **No Fake Content:** No invented metrics, fake listener counts, or placeholder reviews. When Spotify is not connected, the app clearly says so and lets users either connect their Spotify account or search & stream via YouTube Music, Radio Javan, and SoundCloud.
- **Responsive Breakpoints:**
  - `< 640dp` (Phone): Bottom `NavigationBar` + docked Mini-Player above bar + `SafeArea` bottom list padding.
  - `640dp..1023dp` (Tablet): Compact `NavigationRail` + adaptive 2-3 column grids.
  - `>= 1024dp` (Desktop/Windows): Extended `NavigationRail` + multi-column adaptive grid + persistent bottom player bar + keyboard shortcuts (`Space`, `Left`/`Right`, `Escape`).
