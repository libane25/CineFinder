# CineFinder

Catalogue-first movies, series and live TV app for Android, Android TV and iOS (Flutter, Material 3, glass navigation).

## Features
- Home sections (trending, popular, top rated, genres), search, detail + episodes
- User-added Stremio add-on providers, stream cards
- Player: hybrid — native Media3/ExoPlayer primary on Android/TV for smoothness, libmpv fallback for MKV/ASS/errors (iOS: libmpv); gestures, aspect modes, speed, subtitles incl. ASS, quality switch, autoplay next episode, preferred audio/subtitle language, seek duration
- Downloads with pause / resume (Range) / cancel, speed + ETA; downloads pause automatically when app backgrounds
- Live TV via your own M3U playlist
- Library, My List, Continue Watching, backup export/import, phone-to-TV transfer (QR)
- Android TV mode with D-pad focus, cinematic hero backdrop that follows focus, smooth detail transition (v1.4.18)

## Screenshots
<!-- TODO: add screenshots -->

## Build
```bash
flutter pub get
python3 tools/make_icon.py
dart run flutter_launcher_icons
flutter analyze && flutter test
flutter build apk --release          # Android
flutter build ios --release --no-codesign --build-name=1.0.0 --build-number=1  # iOS unsigned IPA packaging in CI
```
Android release signing uses `KEYSTORE_PATH`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD` env / GitHub secrets `CINEFINDER_*`.

## License
GPL-3.0 (see LICENSE).


## Credits

TV layout patterns (full-bleed backdrop meta preview, horizontal
source cards, poster-row focus) are inspired by the open-source
[Stremio](https://github.com/Stremio/stremio-web) project
(© Smart Code OOD, GPL-2.0). No Stremio code is included; the
patterns were reimplemented in Flutter for CineFinder (GPL-3.0).
Catalogue metadata by Cinemeta.
