import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'audio/announcer.dart';
import 'cards/env.dart';
import 'cards/registry.dart';
import 'cards/visible.dart';
import 'mqtt/bridge.dart';
import 'mqtt/client.dart';
import 'l10n/ha_language.dart';
import 'l10n/strings.dart';
import 'util/auto_brightness.dart';
import 'util/device.dart';
import 'util/display_session.dart';
import 'util/text_scale.dart';
import 'util/frames.dart';
import 'util/return_to_front.dart';
import 'config/dashboard.dart';
import 'config/screensaver.dart';
import 'config/settings.dart';
import 'ha/connection.dart';
import 'ha/states.dart';
import 'ha/transport.dart';
import 'ui/motion.dart';
import 'ui/page_scope.dart';
import 'ui/pager.dart';
import 'ui/display_overlay.dart';
import 'ui/saver_weather.dart';
import 'ui/setup_screen.dart';
import 'ui/sheet.dart';
import 'ui/theme.dart';
import 'ui/voice_overlay.dart';
import 'ui/warmup.dart';
import 'update/updater.dart';
import 'util/proximity.dart';
import 'voice/assistant.dart';
import 'voice/catalog.dart';
import 'voice/model.dart';
import 'voice/voice_channel.dart';

/// Reported to Home Assistant as the device's sw_version. Keep in step with
/// pubspec.yaml.
const appVersion = '0.12.1';

class NsPanelApp extends StatefulWidget {
  const NsPanelApp({super.key});
  @override
  State<NsPanelApp> createState() => _NsPanelAppState();
}

class _NsPanelAppState extends State<NsPanelApp> {
  late final DisplaySession _display = DisplaySession();
  @override
  void dispose() {
    _display.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'NSPanel',
    debugShowCheckedModeBanner: false,
    theme: Ns.theme(),
    home: Shell(display: _display),
    // the language outermost: the overlay's screensaver clock reads it too
    builder: (context, child) => L(
      strings: _display.strings,
      child: Stack(
        children: [
          // not painted while the voice overlay covers it: no use drawing a
          // dashboard nobody can see, every frame of the orb's animation
          ValueListenableBuilder<bool>(
            valueListenable: _display.voiceCovering,
            builder: (context, covered, child) =>
                Offstage(offstage: covered, child: child),
            child: DisplayOverlay(
      controller: _display.controller,
      weather: _display.saverWeather,
      // Inside the overlay, so the screensaver keeps its own `clock_size`. The
      // MediaQuery is always there: taking it out would rebuild the navigator.
      child: ValueListenableBuilder<double>(
        valueListenable: _display.textScale,
        child: child,
        builder: (context, scale, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              textScaler: scale == 1
                  ? media.textScaler
                  : PanelTextScaler(scale),
            ),
            child: child!,
          );
        },
      ),
      ),
          ),
          ValueListenableBuilder<Widget?>(
            valueListenable: _display.voice,
            builder: (context, overlay, _) => overlay ?? const SizedBox.shrink(),
          ),
        ],
      ),
    ),
  );
}

/// Setup screen until there is a token; the dashboard after.
class Shell extends StatefulWidget {
  const Shell({super.key, required this.display});
  final DisplaySession display;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Settings? _settings;
  bool _loaded = false;
  bool _showSetup = false;
  String? _setupMessage;
  Updater? _updater;

  @override
  void initState() {
    super.initState();
    // A pushed setup.json wins over whatever is stored, then is gone. An
    // `--ez setup true` launch extra opens the setup screen, for adb.
    Settings.consumeSetupFile()
        .then((_) => Settings.load())
        .then(
          (s) async => (
            s,
            await Device.wantsSetup(),
            await getExternalStorageDirectory(),
          ),
        )
        .then(
          (r) => setState(() {
            _settings = r.$1;
            if (r.$1 != null) {
              widget.display.strings.value = Strings.of(r.$1!.lang);
            }
            _showSetup = r.$2;
            _loaded = true;
            // the app's own files dir: where setup.json goes, and where the
            // update APK lands (the panel's shell user can read it there)
            _updater = Updater(
              installed: appVersion,
              dir: r.$3 ?? Directory.systemTemp,
            );
          }),
        );
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (!_loaded) {
      child = const Scaffold(key: ValueKey('blank'), body: SizedBox());
    } else if (_settings == null || _showSetup) {
      child = SetupScreen(
        key: const ValueKey('setup'),
        initial: _settings,
        message: _setupMessage,
        updater: _updater,
        onSaved: (s) => setState(() {
          _settings = s;
          _showSetup = false;
          _setupMessage = null;
        }),
      );
    } else {
      child = Dashboard(
        key: ValueKey(
          'dash|${_settings!.url}|${_settings!.token.hashCode}|${_settings!.dashboard}'
          '|${jsonEncode(_settings!.mqtt).hashCode}',
        ),
        settings: _settings!,
        updater: _updater!,
        display: widget.display,
        onReconfigure: (msg) => setState(() {
          widget.display.configure(null, active: false);
          _showSetup = true;
          _setupMessage = msg;
        }),
      );
    }
    // setup <-> dashboard, and the blank first frame -> whichever comes: a crossfade
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      child: child,
    );
  }
}

class Dashboard extends StatefulWidget {
  const Dashboard({
    super.key,
    required this.settings,
    required this.updater,
    required this.onReconfigure,
    required this.display,
  });
  final Settings settings;
  final DisplaySession display;
  final Updater updater;
  final ValueChanged<String?> onReconfigure;

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  final _frames = FrameWatch();
  int _shown = 0; // the page on screen; only it animates its cards in
  // the same, and whether the dashboard is visible at all, for cards that
  // only work while they are on screen (the camera)
  final _shownPage = ValueNotifier<int>(0);
  final _awake = ValueNotifier<bool>(true);
  bool _warm = false;
  Timer? _warmTimer;
  late final HaStates _states = HaStates();
  late final HaConnection _conn;
  late final PanelEnv _env;
  List<PanelPage> _pages = const [];
  PagerOptions _pager = const PagerOptions();
  /// Worded at draw time, so a language change re-words it too.
  String Function(Strings t)? _error;
  Future<void> Function()? _unsubLovelace;
  int _lovelaceGen = -1;

  // screensaver: the dashboard card wins, then setup.json, then none
  ScreensaverConfig? _saverFromDashboard;
  bool get _saving => widget.display.controller.saving;

  void _configureDisplay() {
    widget.display.textScale.value = widget.settings.textSize / 100;
    final s = _saver;
    // The overlay sits above the navigator, where there is no connection to
    // HA; the dashboard hands it the finished widget.
    widget.display.saverWeather.value = s?.weather == null
        ? null
        : SaverWeather(
            key: ValueKey('${s!.weather}|${s.weatherForecast}|${s.clockSize}'),
            entity: s.weather!,
            env: _env,
            forecast: s.weatherForecast,
            size: s.clockSize,
          );
    widget.display.configure(s, active: true);
  }

  late final _returner = ReturnToFront(bringToFront: () {
    debugPrint('display: another app had the screen, coming back');
    return Device.bringToFront();
  })..seconds = widget.settings.returnAfter;

  int _lastTouchSerial = 0;
  void _displayChanged() {
    final serial = widget.display.controller.touchSerial;
    if (serial != _lastTouchSerial) {
      _lastTouchSerial = serial;
      _bridge?.touched();
    }
    _awake.value = !_saving && widget.display.controller.interactive;
    _returner.foreground = widget.display.controller.foreground;
    _bridge?.screensaver(_saving);
  }

  ScreensaverConfig? get _saver {
    final base =
        _saverFromDashboard ??
        (widget.settings.screensaver == null
            ? null
            : ScreensaverConfig.fromMap(widget.settings.screensaver!));
    return base?.withOverrides(widget.settings.overrides);
  }

  @override
  void initState() {
    super.initState();
    _frames.start();
    Device.hasVibrator().then((v) {
      _hasVibrator = v;
      debugPrint(
        'touch: vibrator ${v ? 'present' : 'absent'}, sound ${widget.settings.touchSound ? 'on' : 'off'}',
      );
    });
    _conn = HaConnection(
      transportFactory: () => WebSocketTransport.connect(widget.settings.wsUri),
      token: widget.settings.token,
      states: _states,
    );
    _env = PanelEnv(
      states: _states,
      conn: _conn,
      settings: widget.settings,
      play: (ref) => _announcer.play(ref),
    );

    // Draw the last known dashboard immediately; HA's answer replaces it.
    final cached = widget.settings.cachedConfig;
    if (cached != null) {
      try {
        final cfg = (jsonDecode(cached) as Map).cast<String, dynamic>();
        _pages = pagesFromLovelace(cfg);
        _pager = pagerOptionsFromLovelace(cfg);
        _scheduleWarmup();
        _saverFromDashboard = ScreensaverConfig.findInLovelace(cfg);
      } catch (_) {
        // stale or unparsable cache; the fetch will fix it
      }
    }

    _conn.onReady = () {
      _loadConfig();
      _followHaLanguage();
      _startVoice();
      _voice.report();
    };
    _conn.status.addListener(_onStatus);
    _conn.start();
    widget.display.controller.addListener(_displayChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        // after the frame: it notifies [L], an ancestor of this build
        _applyLanguage();
        _applyPopupTimeout();
        _configureDisplay();
        _displayChanged();
      }
    });
    _announcer = Announcer(settings: widget.settings, conn: _conn);
    _voice = VoiceAssistant(
      conn: _conn,
      states: _states,
      settings: widget.settings,
      io: ChannelVoiceIo(),
      play: (ref) => _announcer.play(ref, kind: SoundKind.assistant),
      playAndWait: _announcer.playAndWait,
      stopPlaying: _announcer.stop,
    )..state.addListener(_voiceChanged);
    // host and user only - the password never goes anywhere near a log
    debugPrint(
      widget.settings.hasMqtt
          ? 'mqtt: configured for ${widget.settings.mqttHost}:${widget.settings.mqttPort} '
                'as ${widget.settings.mqttUser ?? '(no user)'}'
          : 'mqtt: not configured (no mqtt block in settings)',
    );
    if (widget.settings.hasMqtt) _startBridge();
  }

  // ---- the panel as a Home Assistant device, over MQTT ---------------------

  late final Announcer _announcer;
  late final VoiceAssistant _voice;
  PanelBridge? _bridge;
  MqttClient? _mqtt;
  final _pageJump = PageJump();
  StreamSubscription<double>? _proxAlways, _lightSub;
  Timer? _diag;
  Timer? _updateCheck;

  Future<void> _startBridge() async {
    final s = widget.settings;
    final id = await Device.androidId();
    if (!mounted) return;
    final base = 'nspanel/$id';
    _mqtt = MqttClient(
      transportFactory: () =>
          SocketMqttTransport.connect(s.mqttHost, s.mqttPort),
      clientId: 'nspanel-$id',
      username: s.mqttUser,
      password: s.mqttPass,
      willTopic: '$base/availability',
      willMessage: 'offline',
    );
    final b = PanelBridge(
      mqtt: _mqtt!,
      deviceId: id,
      name: s.name,
      version: appVersion,
      presenceDelta: _saver?.proximityDelta ?? 12,
      onBrightness: (v) async {
        // a hand on the slider means "not automatic", like a phone
        if (widget.settings.autoBrightness) {
          widget.settings.brightness = {
            ...?widget.settings.brightness,
            'auto': false,
          };
          await widget.settings.save();
          _follower.reset();
          _publishSettings();
        }
        if (await Device.setBrightness(v)) _bridge?.brightness(v);
      },
      onVolume: (v) async {
        if (await Device.setVolume(v)) _bridge?.volume(v);
      },
      onScreensaver: (on) =>
          on ? widget.display.controller.sleep(force: true) : _wake(),
      onPage: _pageJump.go,
      onSay: _announcer.say,
      onPlay: _announcer.play,
      onStop: _announcer.stop,
      onWake: _wake,
      onInstall: () => widget.updater.install(),
      onSetting: _onSetting,
      onVoiceStart: _voice.start,
      wakeWords: () => wakeWordOptions(widget.settings),
    );
    _bridge = b;
    // the update entity follows the updater; the first check is half a
    // minute after start so it never competes with the dashboard loading
    for (final n in [
      widget.updater.latest,
      widget.updater.progress,
      widget.updater.status,
    ]) {
      n.addListener(_publishUpdate);
    }
    _updateCheck?.cancel();
    _updateCheck = Timer(const Duration(seconds: 30), () {
      widget.updater.check();
      _updateCheck = Timer.periodic(
        const Duration(hours: 6),
        (_) => widget.updater.check(),
      );
    });
    _mqtt!.connected.addListener(() {
      debugPrint(
        'mqtt: ${_mqtt!.connected.value ? 'connected, device announced' : 'disconnected'}',
      );
    });
    b.start();

    // sensors, continuously, rate-limited in the bridge
    _proxAlways = Proximity.stream.listen(b.proximity, onError: (_) {});
    _lightSub = Device.light.listen((lux) {
      b.illuminance(lux);
      _followLight(lux);
    }, onError: (_) {});
    b.screensaver(_saving);
    b.voice(_voice.state.value.name);
    b.page(0);
    _publishSettings();
    _publishDiagnostics();
    _diag = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _publishDiagnostics(),
    );
  }

  /// A second after the pages appear - the cards have risen into place by
  /// then - every page is painted once, hidden, so the first swipe does not
  /// pay for shader compilation. See [Warmup].
  void _scheduleWarmup() {
    _warmTimer?.cancel();
    if (_pages.length < 2) return;
    _warmTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _warm = true);
    });
  }

  /// `index` is the page's place in the pager, or -1 for the warm-up's
  /// hidden copy, which must never count as on screen.
  Widget _page(
    PanelPage p, {
    required bool animate,
    required int index,
  }) => PageScope(
    index: index,
    shown: _shownPage,
    awake: _awake,
    // a card whose `visibility` (or conditional card's `conditions`) does
    // not hold is left out, and the page closes up around it
    child: VisibleCards(
      cards: p.cards,
      env: _env,
      builder: (_, shown) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var k = 0; k < shown.length; k++) ...[
            if (k > 0) const SizedBox(height: Ns.gap),
            // cards rise into place, staggered, when a page first shows
            Enter(
              key: ValueKey(shown[k]),
              index: k,
              animate: animate,
              child: buildCard(p.cards[shown[k]], _env),
            ),
          ],
        ],
      ),
    ),
  );

  void _publishUpdate() {
    final u = widget.updater;
    final l = u.latest.value;
    _bridge?.updateState(
      installed: u.installed,
      latest: l?.version,
      url: l?.url,
      notes: l?.notes,
      inProgress: u.progress.value != null,
      percent: u.progress.value,
    );
    if (u.status.value.isNotEmpty) debugPrint('update: ${u.status.value}');
  }

  // ---- the panel's settings, from HA's device page -----------------------

  final _follower = BrightnessFollower();

  /// What HA should show for each setting: the effective value, which is the
  /// dashboard card's unless it was overridden here.
  void _publishSettings() {
    final b = _bridge;
    final s = _saver;
    final st = widget.settings;
    if (b == null) return;
    if (s != null) {
      b.setting('idle_timeout', s.afterSeconds.toString());
      b.setting('sleep', s.sleep ? 'ON' : 'OFF');
      b.setting('sleep_after', s.sleepAfterSeconds.toString());
      b.setting('proximity_delta', s.proximityDelta.round().toString());
    }
    b.setting('auto_brightness', st.autoBrightness ? 'ON' : 'OFF');
    b.setting('brightness_min', st.brightnessMin.toString());
    b.setting('brightness_max', st.brightnessMax.toString());
    b.setting('brightness_daylight', st.brightnessDaylight.round().toString());
    b.setting('text_size', st.textSize.toString());
    b.setting('language', PanelBridge.languageOption(st.language));
    b.setting('return_after', st.returnAfter.toString());
    b.setting('popup_timeout', st.popupTimeout.toString());
    b.setting('voice_enabled', st.voiceEnabled ? 'ON' : 'OFF');
    b.setting('wake_word', wakeWordLabel(st));
    b.setting('notification_volume', st.notificationVolume.toString());
    b.setting('speech_volume', st.speechVolume.toString());
    b.setting('assistant_volume', st.assistantVolume.toString());
  }

  // ---- voice -----------------------------------------------------------------

  bool _voiceStarting = false;

  /// The microphone and the wake word, once HA is there (the model comes
  /// from HA's /local). Nothing happens without a voice block in setup.json
  /// or the switch on the device page.
  Future<void> _startVoice() async {
    final st = widget.settings;
    if (!st.voiceEnabled || _voice.enabled || _voiceStarting) return;
    _voiceStarting = true;
    try {
      WakeWordModel? model;
      if (st.voiceWakeWord.isNotEmpty) {
        final dir = await getApplicationSupportDirectory();
        model = await loadWakeWord(
          st.resolve(st.voiceWakeWord),
          dir: Directory(
            '${dir.path}/wakewords/${wakeWordCacheName(st.voiceWakeWord)}',
          ),
          cutoff: st.voiceCutoff,
        );
        if (model == null) {
          debugPrint('voice: no wake word model, only the button works');
        }
      }
      if (!mounted || !st.voiceEnabled) return;
      await _voice.enable(model: model);
      widget.display.voice.value = VoiceOverlay(
        state: _voice.state,
        heard: _voice.heard,
        reply: _voice.reply,
        failed: _voice.failed,
        onClose: _voice.cancel,
        covering: widget.display.voiceCovering,
        name: st.voiceName,
      );
    } catch (e) {
      debugPrint('voice: could not start: $e');
    } finally {
      _voiceStarting = false;
    }
  }

  /// Another wake word: the mic restarts with the new model.
  Future<void> _restartVoice() async {
    widget.display.voice.value = null;
    await _voice.disable();
    await _startVoice();
  }

  void _voiceChanged() {
    final v = _voice.state.value;
    _bridge?.voice(v.name);
    // a question asked of a sleeping panel lights it up
    if (v == VoiceState.listening && _saving) _wake();
  }

  // ---- language --------------------------------------------------------------

  Future<void> Function()? _unsubLanguage;
  int _languageGen = -1;

  /// A long-press page untouched this long closes itself; 0 never does.
  void _applyPopupTimeout() {
    final s = widget.settings.popupTimeout;
    Sheets.autoClose = s > 0 ? Duration(seconds: s) : null;
  }

  /// The panel setting, else HA's, else English - drawn at once.
  void _applyLanguage() {
    widget.display.strings.value = Strings.of(widget.settings.lang);
  }

  /// HA's language, asked on every connect (subscriptions die with the
  /// socket) and followed live, so changing it in HA changes the panel. Kept
  /// in the settings, so the next start draws in it before HA answers.
  Future<void> _followHaLanguage() async {
    if (_languageGen == _conn.generation) return;
    _languageGen = _conn.generation;
    final unsub = await followHaLanguage(_conn, (code) {
      if (code == widget.settings.haLanguage) return;
      widget.settings.haLanguage = code;
      widget.settings.save();
      debugPrint('language: Home Assistant speaks $code');
      if (mounted) _applyLanguage();
    });
    await _unsubLanguage?.call();
    _unsubLanguage = unsub;
  }

  Future<void> _onSetting(String object, String value) async {
    final st = widget.settings;
    final n = num.tryParse(value);
    final on = value.toUpperCase() == 'ON';
    switch (object) {
      case 'settings_reset':
        st.overrides = null;
      case 'idle_timeout' when n != null:
        st.overrides = {...?st.overrides, 'after': n.round()};
      case 'sleep':
        st.overrides = {...?st.overrides, 'sleep': on};
      case 'sleep_after' when n != null:
        st.overrides = {...?st.overrides, 'sleep_after': n.round()};
      case 'proximity_delta' when n != null:
        st.overrides = {...?st.overrides, 'proximity_delta': n.toDouble()};
      case 'text_size' when n != null:
        st.textSize = n.round();
      case 'popup_timeout' when n != null:
        st.popupTimeout = n.round();
        _applyPopupTimeout();
      case 'return_after' when n != null:
        st.returnAfter = n.round();
        _returner.seconds = st.returnAfter;
      case 'voice_enabled':
        st.voice = {...?st.voice, 'enabled': on};
        if (on) {
          unawaited(_startVoice());
        } else {
          widget.display.voice.value = null;
          unawaited(_voice.disable());
        }
      case 'notification_volume' when n != null:
        st.volumes = {...?st.volumes, 'notifications': n.round()};
      case 'speech_volume' when n != null:
        st.volumes = {...?st.volumes, 'speech': n.round()};
      case 'assistant_volume' when n != null:
        st.volumes = {...?st.volumes, 'assistant': n.round()};
      case 'wake_word':
        final voice = voiceWithWakeWord(st, value);
        if (voice == null) return;
        st.voice = voice;
        if (st.voiceEnabled) unawaited(_restartVoice());
      case 'language':
        final code = PanelBridge.languageCode(value);
        if (code == null) return;
        st.language = code;
        _applyLanguage();
      case 'auto_brightness':
        st.brightness = {...?st.brightness, 'auto': on};
        _follower.reset();
      case 'brightness_min' when n != null:
        st.brightness = {...?st.brightness, 'min': n.round()};
        _follower.reset();
      case 'brightness_max' when n != null:
        st.brightness = {...?st.brightness, 'max': n.round()};
        _follower.reset();
      case 'brightness_daylight' when n != null:
        st.brightness = {...?st.brightness, 'daylight_lux': n.toDouble()};
        _follower.reset();
      default:
        return;
    }
    await st.save();
    debugPrint('settings: $object = $value');
    _publishSettings();
    _configureDisplay();
  }

  void _followLight(double lux) {
    final st = widget.settings;
    if (!st.autoBrightness || !widget.display.controller.interactive) return;
    final level = _follower.feed(
      lux,
      min: st.brightnessMin,
      max: st.brightnessMax,
      daylightLux: st.brightnessDaylight,
    );
    if (level == null) return;
    Device.setBrightness(level).then((ok) {
      if (ok) _bridge?.brightness(level);
    });
  }

  Future<void> _publishDiagnostics() async {
    final b = _bridge;
    if (b == null) return;
    b.slowFrames(_frames.slow.value);
    _publishUpdate();
    final rssi = await Device.wifiRssi();
    if (rssi != null) b.rssi(rssi);
    final t = await Device.socTemperature();
    if (t != null) b.temperature(t);
    final br = await Device.brightness();
    if (br != null && br >= 0) b.brightness(br);
    final vol = await Device.volume();
    if (vol != null) b.volume(vol);
  }

  @override
  void dispose() {
    _hold?.cancel();
    _diag?.cancel();
    _warmTimer?.cancel();
    _updateCheck?.cancel();
    for (final n in [
      widget.updater.latest,
      widget.updater.progress,
      widget.updater.status,
    ]) {
      n.removeListener(_publishUpdate);
    }
    _proxAlways?.cancel();
    _lightSub?.cancel();
    _mqtt?.dispose();
    _voice.state.removeListener(_voiceChanged);
    // after the frame: the app root listens, and the tree is locked now
    final display = widget.display;
    scheduleMicrotask(() {
      display.voice.value = null;
      display.voiceCovering.value = false;
    });
    _voice.dispose();
    _announcer.dispose();
    _pageJump.dispose();
    _returner.dispose();
    widget.display.controller.removeListener(_displayChanged);
    _conn.status.removeListener(_onStatus);
    _unsubLovelace?.call();
    _unsubLanguage?.call();
    _conn.dispose();
    super.dispose();
  }

  void _onStatus() {
    if (_conn.status.value == HaStatus.authFailed) {
      widget.onReconfigure(widget.display.strings.value.tokenRejected);
    }
  }

  Future<void> _loadConfig() async {
    final path = widget.settings.dashboardPath;
    try {
      final cfg = await _conn.fetchLovelace(path);
      final pages = pagesFromLovelace(cfg);
      if (!mounted) return;
      setState(() {
        _pages = pages;
        _pager = pagerOptionsFromLovelace(cfg);
        _scheduleWarmup();
        _saverFromDashboard = ScreensaverConfig.findInLovelace(cfg);
        // a fresh panel has no cached config, so this is the first moment
        // there is a screensaver to arm; a touch would arm it too, but a
        // panel nobody touches should still go to sleep
        _configureDisplay();
        _error = pages.isEmpty
            ? (t) => t.noCards(path.isEmpty ? t.defaultDashboardShort : path)
            : null;
      });
      await widget.settings.cacheConfig(jsonEncode(cfg));
      // Edit the dashboard in HA and the panel follows. Subscriptions die
      // with the socket, so this is per connection, not once: a panel that
      // had lost HA for a minute used to stop following edits for good.
      if (_lovelaceGen != _conn.generation) {
        _lovelaceGen = _conn.generation;
        _unsubLovelace = await _conn.subscribe({
          'type': 'subscribe_events',
          'event_type': 'lovelace_updated',
        }, (_) => _loadConfig());
      }
    } catch (e) {
      final msg = await _explain(path, e);
      if (!mounted) return;
      setState(() => _error = msg);
    }
  }

  /// "Not found" from lovelace/config means one of two different things, and
  /// the person standing at the panel cannot tell which. Ask HA which
  /// dashboards exist and say so.
  Future<String Function(Strings)> _explain(String path, Object e) async {
    String name(Strings t) => path.isEmpty ? t.theDefaultDashboard : '"$path"';
    List<Map<String, dynamic>> list = const [];
    try {
      final r = await _conn.send({'type': 'lovelace/dashboards/list'});
      list = (r as List)
          .whereType<Map>()
          .map((m) => m.cast<String, dynamic>())
          .toList();
    } catch (_) {
      return (Strings t) => t.couldNotLoad(name(t), e);
    }
    final paths = list
        .map((d) => d['url_path']?.toString())
        .whereType<String>()
        .toList();
    if (path.isNotEmpty && paths.contains(path)) {
      return (Strings t) => t.notTakenOver(path);
    }
    return (Strings t) {
      final known = [t.emptyForDefault, ...paths];
      return '${t.couldNotLoad(name(t), e)}\n\n${t.dashboardsHere}\n'
          '${known.map((p) => '  • $p').join('\n')}\n\n'
          '${t.howToChange}';
    };
  }

  /// Two fingers held still for a moment opens the setup screen.
  ///
  /// It used to be a triple-tap in a corner, and the corner is always on top
  /// of somebody's first card - three taps on a "Goodmorning" button with
  /// confirm on is one armed and one fired. A gesture the cards never use
  /// cannot be mistaken for one they do.
  final _fingers = <int, Offset>{};
  Timer? _hold;

  void _pointerDown(PointerDownEvent e) {
    _fingers[e.pointer] = e.position;
    if (_fingers.length == 2) {
      _hold?.cancel();
      _hold = Timer(const Duration(milliseconds: 1200), () {
        if (_fingers.length == 2 && mounted) widget.onReconfigure(null);
      });
    } else {
      _hold?.cancel();
    }
  }

  void _pointerMove(PointerMoveEvent e) {
    final start = _fingers[e.pointer];
    if (start != null && (e.position - start).distance > 24) _hold?.cancel();
  }

  void _pointerUp(int pointer) {
    _fingers.remove(pointer);
    _hold?.cancel();
  }

  // ---- idle / screensaver -------------------------------------------------

  void _wake() => widget.display.controller.wake();

  /// Every touch-down clicks and, when the panel has a motor, buzzes -
  /// fired here, at the touch, not when a card decides what it meant, so
  /// the feedback is within the same frame as the finger.
  void _feedback() {
    final s = widget.settings;
    if (s.touchSound) {
      Device.tick(s.touchVolume).then((ok) {
        if (_tickLogged < 2) {
          _tickLogged++;
          debugPrint('touch: click sound ${ok ? 'playing' : 'not loaded yet'}');
        }
      });
    }
    if (s.touchVibrate && _hasVibrator) Device.vibrate(12);
  }

  int _tickLogged = 0;

  bool _hasVibrator = false;

  @override
  Widget build(BuildContext context) {
    final t = L.of(context);
    final error = _error?.call(t);
    return Scaffold(
      body: Listener(
        onPointerDown: (e) {
          _feedback();
          _pointerDown(e);
        },
        onPointerMove: (e) {
          _pointerMove(e);
        },
        onPointerUp: (e) {
          _pointerUp(e.pointer);
        },
        onPointerCancel: (e) => _pointerUp(e.pointer),
        child: Stack(
          children: [
            if (_pages.isNotEmpty)
              PanelPager(
                key: ValueKey('pager|${_pager.dots}|${_pager.start}'),
                showDots: _pager.dots,
                initialPage: _pager.start,
                jump: _pageJump,
                onPage: (i) {
                  _shown = i;
                  _shownPage.value = i;
                  _bridge?.page(i);
                },
                pages: [
                  for (var i = 0; i < _pages.length; i++)
                    _page(_pages[i], animate: i == _shown, index: i),
                ],
              )
            else
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    error ?? t.connecting,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: error == null ? Ns.muted : Ns.danger,
                      fontSize: 15,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            if (_warm)
              Warmup(
                onDone: () => setState(() => _warm = false),
                children: [
                  for (final p in _pages) _page(p, animate: false, index: -1),
                ],
              ),
            if (error != null && _pages.isNotEmpty)
              Positioned(
                left: 12,
                right: 12,
                bottom: 30,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Ns.surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    error,
                    style: const TextStyle(color: Ns.danger, fontSize: 12),
                  ),
                ),
              ),
            Positioned(
              top: 6,
              right: 8,
              child: ValueListenableBuilder<HaStatus>(
                valueListenable: _conn.status,
                builder: (_, st, _) => AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: st == HaStatus.online ? 0 : 1,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: st == HaStatus.connecting ? Ns.gold : Ns.danger,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
