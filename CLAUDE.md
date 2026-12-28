# CLAUDE.md

Guidance for working in this repo. The README is the user-facing account; this is the
working one.

## What this is

A Flutter app (Flutter 3.50, Dart 3.14, Android API 24+) that runs on the Sonoff NSPanel Pro
86 - 480x480, PX30 with a Mali-G31, Android 8.1 - and renders the `custom:nspanel-*` cards
from the user's Lovelace dashboard natively, read from Home Assistant over the websocket.
The cards themselves, their options and their documentation live in the sibling repo
[NSPanel-cards](https://github.com/mennovanhout/NSPanel-cards); this app is the second
renderer of the same configs. A card option that exists in one renderer exists in the other,
or the README of the one that lacks it says so.

Beyond the cards: a screensaver (photo, wandering clock, proximity wake), a hand-rolled MQTT
client plus HA discovery so each panel is a device in HA (sensors, screensaver switch, page,
brightness, volume, a notify entity that speaks or plays sounds, an update entity), built-in
sounds, TTS through HA, self-update from GitHub Releases, start on boot.

## Rules that are not obvious from the code

- **The GPU budget is the reason this app exists.** Animation is opacity and transform,
  one-off, never continuous; no BackdropFilter except the screensaver's frosted clock. A
  laggy swipe is measured (`FrameWatch` logs every frame over 33 ms with build and raster
  time; `adb logcat -s flutter`), not felt. The first-swipe warm-up in `lib/ui/warmup.dart`
  exists because Skia compiles shaders on first paint - read its comment before touching it;
  four variants were measured and three do not work.
- **Never drive the user's real dashboard with blind adb taps or swipes.** The panel in this
  house runs the user's actual home; a stray tap has fired their Goodmorning script before.
  Safe touch targets: the bottom 26 px strip (page dots, no cards) at y=470, and the setup
  screen. Open setup with `adb shell am start -n nl.mennovanhout.nspanel/nl.mennovanhout.nspanel_app.MainActivity --ez setup true`.
- **Secrets never enter this repo or the transcript.** The HA token and the MQTT password
  live in the user's `setup.json`, which the user pushes; docs use placeholders. Never type
  either into a file, a command, or a log.
- **The signing key is fixed.** Android only installs an update over the same key, and the
  panels update themselves from GitHub Releases, so every APK that lands on a panel must be
  signed with the project keystore: `android/key.properties` (gitignored) on a dev machine,
  the `KEYSTORE_*` secrets on CI. A debug-signed build still installs, but the next release
  will not install over it. Changing the key means uninstall + reprovision on every panel.
- **The screensaver's `sleep` is adb over localhost too.** `lib/util/display.dart` injects
  the SLEEP key; the wake is a wake lock (`wakeScreen`) with the WAKEUP key as fallback.
  Measured on the panel: sleep -> backlight power 0, proximity still flowing, app still in
  focus on wake, no keyguard (`lockscreen.disabled=1`). Brightness 0 is NOT off: the driver
  floors at 10/255.
- **Self-update is adb over localhost.** The NSPanel Pro ships with `ro.adb.secure=0` and adbd
  on 127.0.0.1:5555; `lib/update/adb.dart` speaks just enough of the protocol to run
  `pm install -r` on the APK in the app's own files dir (which the shell user can read).
  `BootReceiver` restarts the app on `MY_PACKAGE_REPLACED`. On a device that wants auth this
  fails clearly; it does not fall back to anything.
- **Screensaver precedence is: HA override > dashboard card > setup.json.** The overrides
  (`Settings.overrides`: after, sleep, sleep_after, proximity_delta) come from the config
  entities on the device page and are applied in `_saver` through `withOverrides`; the
  entities always show the effective value, and `settings_reset` clears them. Auto
  brightness (`Settings.brightness`) is panel-only, never in the dashboard: it is hardware.
- **A card that fetches only does so while it is on screen.** `PageScope` (`lib/ui/page_scope.dart`)
  wraps every page with its index, the shown page and whether the dashboard is visible; the
  camera card polls stills only while `active` (or, with native-only `live: true`, holds an
  HLS player only while `active`). The warm-up's hidden copies are index -1 and never
  active. Default: one scaled JPEG per `interval`, the next asked for after the last arrived.
- **HA's own `weather-forecast` card is drawn as ours** (`weatherConfigFromHa` in
  `lib/util/weather.dart`, wired in the registry). Its options that mean the same thing map
  across; keep that mapping when the weather card gains options.
- **Any `*swipe-card` is the page list** (`pagesFromLovelace`), and its `dots` /
  `show_pagination` / `start` are the pager's (`pagerOptionsFromLovelace`). Both spellings
  stay supported: simple-swipe-card dashboards must keep working unchanged.
- **Card options are the cards repo's.** When adding an option here, add it to the cards repo
  (default literal, README row, editor schema) or document it as native-only in both READMEs.
  Native-only today: `sounds` and `haptics` on the alarm card; `live` and `muted` on the
  camera card; the whole `nspanel-markdown-card` (no web card yet - HA's own `markdown` card
  is the one that works in both).
- **Card conditions are applied by the list, not the card.** `visibility` and the
  `conditional` card's `conditions` (`lib/config/visibility.dart`) are read by `VisibleCards`
  (`lib/cards/visible.dart`) around every page and stack: hidden cards are left out, so gaps
  and rows close up, and each built card is keyed by its configured index so it keeps its
  state. It listens to just the entities the conditions name; a list without conditions adds
  nothing. Nothing to do in the cards repo: the browser applies these itself.
- **A gray card on the panel is an exception in that card's build or layout.** Release builds
  draw a throwing widget as a plain gray box and log nothing visible. Reproduce it in a widget
  test inside a `Column`, as a page is, and assert `tester.takeException()` is null (see
  `status_widget_test.dart`: an unstretched `TileGrid` row once forced an infinite height).
- **Text size is a `PanelTextScaler` above the navigator** (`text_size`, 80-140%, panel-only
  like auto brightness). It tapers, so big numbers do not grow, and it sits inside
  `DisplayOverlay` so the screensaver keeps its own `clock_size`. New fixed-height layouts belong
  in the "largest text size" group of `test/issue_fixes_test.dart`.
- **Every word on screen comes from `lib/l10n/strings.dart`** (en/nl/de/cs side by side), read
  with `L.of(context)` inside a build so a language change rebuilds it; without an `L` above
  (most widget tests) it is English. `L` sits above the navigator and the screensaver overlay,
  fed by `DisplaySession.strings`. The language is the panel's `language` setting (MQTT
  select, setup.json), else HA's (`followHaLanguage`: profile, then system), else English.
  New card text goes in the table, and the cards repo's `I18N` table uses the same words.
- **Tests run against fakes, not the house.** `test/connection_test.dart` has `FakeHa` (the
  websocket, including a refused alarm code), `test/mqtt_client_test.dart` a fake broker,
  `test/adb_test.dart` a fake adbd. A widget test of a flow (see `alarm_widget_test.dart`)
  must use bounded pumps and must not `await conn.dispose()` under fake async.
- **Voice: the microphone either listens for the wake word or streams, never both.**
  `VoiceEngine.kt` runs one AudioRecord thread (16 kHz mono, 40 ms chunks); while Dart has
  `stream` on, chunks go to HA and the detector sees nothing, so a wake word mid-sentence
  does not restart the run. Wake detection is off while the answer plays (`wake false`,
  then `quiet()` after), or the panel wakes itself through its own speaker. Barge-in is out
  of scope. Dart owns the conversation (`lib/voice/assistant.dart`, one `assist_pipeline/run`
  from stt to tts over the existing socket, audio as binary frames with the handler byte).
- **A wake-word run is invisible until HA accepts it.** It carries `wake_word_phrase` (the
  model's `wake_word`, verbatim: HA's duplicate check compares the literal string across
  devices, 2 s cooldown), and the state, chime and sammy_status wait for `stt-start`; a
  `duplicate_wake_up_detected` error ends it silently. The mic does stream between
  `run-start` and the verdict, since HA sends run-start first. Button and follow-up runs send
  no phrase and show at once.
- **The voice overlay is the one continuous animation** (`lib/ui/voice_overlay.dart`), and
  only while a conversation runs: the orb, the thinking sparks and the listening ring are
  each a cached layer (RepaintBoundary) that is only scaled, turned or faded, never
  repainted per frame, and no blur. Its background is opaque, and once it has faded in,
  `DisplaySession.voiceCovering` puts everything under it `Offstage`, so the dashboard is
  not painted under the orb. It sits above the navigator (no Material there: it brings its
  own). Measure it with FrameWatch when changing it.
- **The wake word's feature extractor is not tunable.** `android/app/src/main/cpp` is
  TensorFlow's micro_frontend with microWakeWord's exact settings; models only work on
  features bit-identical to what they were trained on. `tool/voice_frontend/check.sh`
  compares it with pymicro-features; run it after touching the C. Tuning is the `cutoff`.
- **RECORD_AUDIO is a runtime permission.** The first `start` asks on screen and starts the
  mic after the grant; on a panel nobody taps, grant it with `adb shell pm grant`.
- Sounds are synthesised by `tool/sounds.py`, which also writes `lib/audio/sounds.dart`;
  edit the script, never the outputs. A test holds the folder and the list equal.

## Panel facts (the one in this house)

adb at 10.234.50.233:5555; HA at 10.234.50.2:8123; Mosquitto at 10.234.50.2:1883. Proximity
sensor is graded (~53-58 at rest, ~10 Hz). No vibration motor, so touch feedback is the
SoundPool click. Home app is package `l.l`. WRITE_SETTINGS granted via appops. The Flutter
engine falls back from Impeller to Skia on this GPU on its own.

## Layout

```
lib/ha/        websocket client, entity state with a notifier per entity
lib/mqtt/      MQTT 3.1.1 client and the HA-discovery bridge (PanelBridge)
lib/update/    GitHub release check, adb client, self-install
lib/audio/     Announcer (TTS via HA, URLs, media-source, built-in sounds), sounds list
lib/config/    settings (+ setup.json), Lovelace -> pages, screensaver config
lib/ui/        pager, warm-up, screensaver, sheets, keypad, setup screen, theme
lib/cards/     one file per card, registry, PanelEnv
lib/util/      colour clamp, icons, formatting, proximity, Device (MethodChannel), FrameWatch
lib/voice/     Assist conversation, wake word model loader, the voice MethodChannel
android/       MainActivity (sensors, brightness, volume, vibrate, tick, voice), BootReceiver;
               voice/ (mic loop, LiteRT wake word) and cpp/ (micro_frontend over JNI)
tool/          sounds.py (generator), adb_probe.dart (adb client against a real device),
               voice_frontend/ (check.sh: the C frontend against pymicro-features)
test/          everything above against fakes
```

## Releasing

Bump `version` in `pubspec.yaml` and `appVersion` in `lib/app.dart` together. Tag `vX.Y.Z`
and push the tag; the Release workflow signs with the secrets and attaches the arm64 APK.
The panels see it within six hours, or at once after a restart.
