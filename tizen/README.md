# AnimeWitcher for Samsung Tizen TV (WGT)

Tiny HTML/CSS/JS client for Samsung TVs on **Tizen 5.5** (Flutter cannot run
there). Reuses the AnimeWitcher native catalog (Firestore REST, public reads)
and Samsung **AVPlay** for playback. No frameworks, no bundled fonts/media,
posters are remote and lazy-loaded.

## Size

Whole `tizen/` folder ≈ **25 KB** (app.js ~18.5 KB, css ~3.1 KB, html ~1.8 KB,
config ~1 KB, icon 327 B). Packaged `.wgt` will be well under 1 MB — safe for
a TV with ~200 MB free. Nothing is cached to disk by the app itself.

## What works (v0.1 skeleton)

- Home rows: «آخر الحلقات» (official Algolia `recent` index, newest
  first, app id/key read live from Firestore `Settings/constants`
  `search_settings` like the Flutter app; cards show episode name, OK
  jumps straight to that episode's servers), «الأعلى تقييمًا» and
  «أفلام» (Firestore `anime_list`, movies filtered `type=فيلم`, both
  ordered by `details.mal_rank`), D-pad navigation (RTL-aware) with
  visible focus. A failed row is dropped, never blocks the others.
- Details: title/story/poster from `anime_list/{id}`, episode list from
  `anime_list/{id}/episodes` (fallback `episodes_summery/summery`).
- Servers: `episodes/{id}/servers2/all_servers`, fallback `servers`
  collection query (visible only) — same paths as the Dart provider.
- Stream resolution: direct media URLs, PixelDrain (`api/file/{id}`),
  MediaFire page scrape, Streamtape `get_video` scrape.
- AVPlay playback: play/pause (OK + media keys), ±10 s seek (◀ ▶ / FF / RW),
  progress bar + time, Back returns to details.

## Stubbed / missing

- **GoFile** servers: rejected with a message. Needs the account-token +
  content-API flow from `witanime_playback.dart`. Pick an MF/PD/ST server.
- Search UI, library, account sync, continue-watching, subtitles,
  quality switching, next-episode. (Algolia key fetch from
  `Settings/constants` is ported for the latest row; search can reuse it.)
- Official home sections (`Settings/home_sections2`) beyond latest /
  top-rated / movies are not ported yet.
- Episode grid renders at most 400 episodes, no paging yet.

## Data layer notes (from the Flutter app)

- Catalog/details/episodes/servers: Firestore REST on project
  `animewitcher-1c66d`, **no auth/API key needed for catalog reads** (the
  Firebase API key is only for account sync). Endpoints:
  `POST …/documents:runQuery`, `GET …/documents/anime_list/{id}`,
  `GET …/anime_list/{id}/episodes?pageSize=1000`,
  `GET …/episodes/{id}/servers2/all_servers`.
- CORS: packaged Tizen web apps bypass browser CORS via
  `<access origin="*">` in `config.xml`, so Firestore/Algolia/file-host
  fetches work directly from the TV.
- anime3rb is behind Cloudflare with a WebView solver in the app — not
  viable on Tizen. WitAnime needs its crypto/playback port. The native
  Firestore source is the simplest and most reliable for v1.

## Package, sign, install (user steps)

1. On the TV: open **Apps**, press `1 2 3 4 5` on the remote (or Settings →
   General → System Manager → Developer Mode on some models), enable
   **Developer Mode**, enter the PC's IP, restart the TV. Note the TV's IP
   (Settings → General → Network → Network Status).
2. Install **Tizen Studio** (with TV extension) on a PC on the same network.
3. Create a Samsung certificate in Tizen Studio Certificate Manager
   (Samsung account required); it needs the TV's **DUID**
   (shown in Developer Mode screen / via `sdb devices` after connecting).
4. Connect: `sdb connect <TV_IP>:26101`
5. Package: `tizen package -t wgt -s <certificate-profile> -- tizen/`
   (run from repo root; produces `AnimeWitcher.wgt`).
6. Install: `tizen install -n AnimeWitcher.wgt -t <device-name>`
   (device name from `sdb devices`).

First real test priorities: (a) catalog loads on the TV, (b) an MF/PD episode
actually plays in AVPlay (codec/container support is the big unknown),
(c) remote keys behave.

## Validate locally

`node --check tizen/js/app.js` (syntax only; AVPlay/Tizen APIs need the TV).
Opening `index.html` in a desktop browser shows the UI and live catalog;
playback will report AVPlay unavailable.
